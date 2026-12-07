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

    public init() {}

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
    /// read before, and `current` is the tree shown now, to say whether anything changed. The
    /// kept records move only when the read succeeds.
    public mutating func read(
        from vault: Vault, book: PathBook, trashedAt: [UUID: Date], parsed: LinkParses, current: Tree
    ) async throws -> Built {
        // The revision first: a change that lands while the buds are read is asked about again.
        let now = try await vault.revision()
        var read: [BudRecord]
        var whole = false
        if let since = revision, let paths = try await vault.changesSince(since), !Self.readsBetterWhole(paths.count, of: records.count) {
            read = paths.isEmpty ? records : try await Self.patch(records, with: paths, from: vault)
        } else {
            read = try await vault.snapshot()
            whole = true
        }
        records = read
        revision = now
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
            // A journal day is never a bud, as in a snapshot.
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
