import Foundation

/// What a reload keeps between reads of a vault: the records it read last, in the order the vault
/// gives a snapshot, and the revision of the vault's change log they were read at. A reload asks
/// what changed since then, reads only those buds and patches the rest; it reads everything
/// again only when it has no revision yet or the log no longer reaches back to it.
///
/// It is a plain value with no actor of its own, so the store runs it off the main thread and
/// takes the tree and the links it built in one step.
public struct TreeLoad: Sendable {
    /// The records as the vault holds them, the Trash's folders included.
    public private(set) var records: [BudRecord] = []
    /// The revision the records were read at; nil before the first read.
    public private(set) var revision: UInt64?

    /// Whether the caller dropped the tree built from the records instead of showing it, so the
    /// next read builds one even when nothing changed.
    private var unshown = false

    public init() {}

    /// Says the tree built by the last read was not shown: the next read builds the tree from
    /// the kept records, and the buds that changed since, even when nothing did.
    public mutating func keepUnshown() { unshown = true }

    /// What one read built.
    public struct Built: Sendable {
        public var tree: Tree
        public var links: LinkGraph
        /// The bodies read so far, for the next read of the links.
        public var parsed: LinkParses
        /// Where each bud is in the vault, as the tree was built with.
        public var book: PathBook
        /// Whether the tree differs from the one the read was asked against.
        public var changed: Bool
        /// Whether the whole snapshot was read, rather than the buds that changed.
        public var whole: Bool
    }

    /// Reads the vault and builds the tree, its lookups and its links. `book` names each path's
    /// bud, `trashedAt` says when each branch in the Trash went there, `parsed` holds the bodies
    /// read before, and `current` and `links` are the tree shown now and its links, to say
    /// whether anything changed. The kept records move only when the read succeeds. When nothing
    /// but journal days changed since the last read, nothing is read or built: the revision
    /// moves and `current`, `links`, `book` and `parsed` come back as they were, unless the last
    /// tree built was not shown (see `keepUnshown`).
    public mutating func read(
        from vault: Vault, book: PathBook, trashedAt: [UUID: Date], parsed: LinkParses, current: Tree, links: LinkGraph
    ) async throws -> Built {
        // The revision first: a change that lands while the buds are read is asked about again.
        let now = try await vault.revision()
        var read: [BudRecord]
        var whole = false
        var changed: [String]?
        if let since = revision { changed = try await vault.changesSince(since)?.filter { !Self.isJournalDay($0) } }
        if let paths = changed, paths.isEmpty, !unshown {
            revision = now
            return Built(tree: current, links: links, parsed: parsed, book: book, changed: false, whole: false)
        } else if let paths = changed, !Self.readsBetterWhole(paths.count, of: records.count) {
            read = paths.isEmpty ? records : try await Self.patch(records, with: paths, from: vault)
        } else {
            read = try await vault.snapshot()
            whole = true
        }
        records = read
        revision = now
        unshown = false
        read = BudRecord.withoutTrashFolders(read)
        var book = book
        book.keep(read)
        let named = book
        let tree = Tree(records: read, trashedAt: { trashedAt[$0] }, id: named.id(for:))
        tree.prepareLookups()
        var parsed = parsed
        let links = LinkGraph(tree, parsed: &parsed)
        return Built(tree: tree, links: links, parsed: parsed, book: book, changed: tree != current, whole: whole)
    }

    /// Whether `path` is a day of the journal, `Journal/2026-11-30.md` at the vault's root: the
    /// vault keeps it in the journal's place and never as a bud, so a reload has nothing to read
    /// for it.
    static func isJournalDay(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "Journal", parts[1].hasSuffix(".md") else { return false }
        let date = Array(parts[1].dropLast(3).utf8)
        guard date.count == 10 else { return false }
        return date.enumerated().allSatisfy { i, c in
            i == 4 || i == 7 ? c == UInt8(ascii: "-") : (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(c)
        }
    }

    /// The most buds a reload reads one at a time; past it, or past a quarter of the vault, one
    /// whole snapshot is cheaper than a read per bud, each taking the vault's lock.
    static let mostReadOneByOne = 200

    /// Whether `changed` paths out of `kept` records are better read as one whole snapshot, as
    /// after a peer's first sync, a folder copied in or an area of many notes renamed.
    static func readsBetterWhole(_ changed: Int, of kept: Int) -> Bool {
        changed > mostReadOneByOne || changed * 4 > kept
    }

    /// `records` with the buds at `paths` read again: a changed one in its place, a gone one left
    /// out, a new one added, then all of them put in the vault's order.
    static func patch(_ records: [BudRecord], with paths: [String], from vault: Vault) async throws -> [BudRecord] {
        var at: [String: Int] = [:]
        for (i, record) in records.enumerated() where at[record.path] == nil { at[record.path] = i }
        var out = records
        var gone: Set<String> = []
        var added: [BudRecord] = []
        for path in paths {
            // A journal day is never a bud, as in a snapshot; a path that names one is dropped
            // before here, and this catches any other the vault keeps in the journal's place.
            let fresh = try await vault.bud(path).flatMap { $0.place == .journal ? nil : $0 }
            switch (at[path], fresh) {
            case let (i?, record?): out[i] = record
            case (_?, nil): gone.insert(path)
            case let (nil, record?): added.append(record)
            case (nil, nil): break
            }
        }
        if !gone.isEmpty { out.removeAll { gone.contains($0.path) } }
        return try await vault.ordered(out + added)
    }
}
