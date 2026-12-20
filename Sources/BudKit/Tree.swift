import Foundation

/// The one noun. A bud is text with a parent; what it *is* comes from what it carries:
/// no state → a note, a state → a to-do. Depth is unlimited and costs the same everywhere.
public let rootID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

/// The Inbox place: where a capture lands until it is given a home. Not a bud and not under the
/// root, so the canvas, the lenses and the tree never see what is in it.
public let inboxID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
/// The Library's Warehouse: templates, each a bud with what is inside it, copied into a place
/// when stamped.
public let warehouseID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
/// The Archive place: the vault's `Archive` folder at the root, where an archived area waits
/// with everything inside it until it is restored. Not a bud and not under the root, so the
/// sidebar, the lenses and the tree never see what is in it. Finished chapters are not here:
/// they stay at the top level.
public let archiveID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

/// The places that hang from nothing: Everything and the folders beside it.
public let placeIDs: Set<UUID> = [rootID, inboxID, warehouseID, archiveID]

public enum BudState: String, Codable, Sendable {
    case open, done
}

public struct Bud: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var text: String
    public var state: BudState?
    public var parent: UUID
    /// Where it stands among its siblings, as the vault keeps it beside the files. Numbered buds
    /// come first, in their numbers, and the rest by name; nil for a bud in a level sorted by name.
    public var order: Double?
    /// How a folder sorts what it holds, as the vault keeps it. Nil for one that never chose,
    /// which `FolderSort.of` reads from its children's numbers.
    public var sort: FolderSort?
    /// Whether the vault says it is a folder: `BudRecord.folder`.
    public var folder: Bool
    /// The Markdown below the title. Empty for most buds.
    public var body: String
    /// The day it is scheduled for, and the day it is due: the frontmatter keys of the same names.
    public var when: Date?
    public var due: Date?
    public var pinned: Bool
    public var created: Date
    /// Where a capture came from: "mac", "ipad", "iphone" or "tv". Nil for ordinary buds.
    public var source: String?
    /// The source item a planted bud came from, as in `mail:M1234`: its frontmatter `from`. Nil for
    /// a bud made here.
    public var from: String?
    /// How a planted bud stands with its source, as the device that keeps it live last saw it:
    /// its frontmatter `from-state`, as in `moved 2026-11-05T21:00:00Z`. Nil while nothing happened.
    public var fromState: String?
    /// The tags in the bud's own list (its frontmatter `tags`). The `#tags` in its body are read
    /// from the body: see `allTags`.
    public var tags: [String]
    /// One emoji shown before its name, as in `🚀`: its frontmatter `emoji`. Nil for most buds.
    public var emoji: String?
    /// How long it takes, in minutes: its frontmatter `length`.
    public var length: Int?
    /// The day it was closed into the Archive: its frontmatter `closed`. Nil for a bud that is not
    /// a finished chapter, or one closed before the day was kept.
    public var closed: Date?
    /// The area it left for the Archive: its frontmatter `closed-from`. Nil when it was an area of
    /// its own.
    public var closedFrom: UUID?

    public init(
        id: UUID = UUID(), text: String, state: BudState? = nil, parent: UUID = rootID, order: Double? = nil,
        body: String = "", when: Date? = nil, due: Date? = nil, pinned: Bool = false, created: Date = Date(),
        source: String? = nil, from: String? = nil, fromState: String? = nil, tags: [String] = [],
        emoji: String? = nil, length: Int? = nil, closed: Date? = nil, closedFrom: UUID? = nil, sort: FolderSort? = nil,
        folder: Bool = false
    ) {
        self.folder = folder
        self.sort = sort
        self.closed = closed
        self.closedFrom = closedFrom
        self.emoji = emoji
        self.length = length
        self.source = source
        self.from = from
        self.fromState = fromState
        self.tags = tags
        self.id = id
        self.text = text
        self.state = state
        self.parent = parent
        self.order = order
        self.body = body
        self.when = when
        self.due = due
        self.pinned = pinned
        self.created = created
    }

    /// Files saved before these properties existed still load: each one has a default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        state = try c.decodeIfPresent(BudState.self, forKey: .state)
        parent = try c.decode(UUID.self, forKey: .parent)
        order = try c.decodeIfPresent(Double.self, forKey: .order)
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        when = try c.decodeIfPresent(Date.self, forKey: .when)
        due = try c.decodeIfPresent(Date.self, forKey: .due)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        source = try c.decodeIfPresent(String.self, forKey: .source)
        from = try c.decodeIfPresent(String.self, forKey: .from)
        fromState = try c.decodeIfPresent(String.self, forKey: .fromState)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        emoji = try c.decodeIfPresent(String.self, forKey: .emoji)
        length = try c.decodeIfPresent(Int.self, forKey: .length)
        closed = try c.decodeIfPresent(Date.self, forKey: .closed)
        closedFrom = try c.decodeIfPresent(UUID.self, forKey: .closedFrom)
        sort = try? c.decodeIfPresent(FolderSort.self, forKey: .sort)
        folder = try c.decodeIfPresent(Bool.self, forKey: .folder) ?? false
    }

    public var isTodo: Bool { state != nil }
    public var isDone: Bool { state == .done }

    /// The word on the status tag: To-do, Done or Note.
    public var statusLabel: String {
        switch state {
        case .open: return "To-do"
        case .done: return "Done"
        case nil: return "Note"
        }
    }
}

/// A branch in the Trash: the buds as they were, the head first, and when it went there. It
/// keeps its ids, parents and order so a restore puts it back exactly.
public struct TrashedBranch: Codable, Equatable, Sendable, Identifiable {
    public let at: Date
    public let buds: [Bud]

    public init(at: Date, buds: [Bud]) {
        self.at = at
        self.buds = buds
    }

    /// The bud the branch hangs from: the one whose parent is not in the branch.
    public var head: Bud { buds.first { bud in !buds.contains { $0.id == bud.parent } } ?? buds[0] }
    public var id: UUID { head.id }
    public var inside: Int { buds.count - 1 }
}

/// A plain value: every operation is a small mutation, so the store can persist after each one.
public struct Tree: Codable, Equatable, Sendable {
    public var buds: [Bud] {
        // Any change to the buds, one field of one bud included, leaves the lookups to be read
        // again on the next ask.
        didSet { index = TreeIndex() }
    }
    /// What was trashed and not yet restored or deleted, oldest first.
    public var trashed: [TrashedBranch]
    /// Where each bud is and what is under it, read once per value of `buds`: what every lookup
    /// reads, so none walks the whole tree. Copies of a tree share it until one changes.
    private var index = TreeIndex()

    private enum CodingKeys: String, CodingKey {
        case buds, trashed
    }

    public init(buds: [Bud] = [], trashed: [TrashedBranch] = []) {
        self.buds = buds
        self.trashed = trashed
    }

    /// Files saved before the Trash existed still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        buds = try c.decode([Bud].self, forKey: .buds)
        trashed = try c.decodeIfPresent([TrashedBranch].self, forKey: .trashed) ?? []
    }

    /// Two trees are equal when their buds and their Trash are; the lookups are read from them.
    public static func == (a: Tree, b: Tree) -> Bool {
        a.buds == b.buds && a.trashed == b.trashed
    }

    /// Reads the lookups now, so the first ask after a reload made off the main thread does not
    /// pay for them on it.
    public func prepareLookups() {
        _ = index.lookups(of: buds)
        _ = index.titles(of: self)
    }

    /// Where a bud is in `buds`; nil when it is not there.
    func position(of id: UUID) -> Int? {
        index.lookups(of: buds).byID[id]
    }

    /// Every bud's title, as written and folded, read once per tree.
    var titles: TitleIndex { index.titles(of: self) }

    public func bud(_ id: UUID) -> Bud? {
        position(of: id).map { buds[$0] }
    }

    public func children(of id: UUID) -> [Bud] {
        index.lookups(of: buds).children[id] ?? []
    }

    /// The number the next bud added at the end of a level gets: one after the highest when
    /// every bud there has one, a level put in order by hand all through, an empty one included,
    /// so a bud added at the foot of a level made here stays at the foot; none in a level with
    /// buds that have none, and it sorts by name with them.
    func nextOrder(under parent: UUID) -> Double? {
        let kids = children(of: parent)
        guard kids.allSatisfy({ $0.order != nil }) else { return nil }
        return (kids.compactMap(\.order).max() ?? 0) + 1
    }

    /// The numbered children of a parent, in their numbers: the part of the level put in order
    /// by hand, before the ones that sort by name.
    public func numbered(under parent: UUID) -> [UUID] {
        children(of: parent).filter { $0.order != nil }.map(\.id)
    }

    /// Puts a level in the sequence of `ids`, all of the parent's children, numbering the
    /// shortest part from the top that holds it: through the position `reach` and through every
    /// bud that had a number. The rest keep no number and sort by name.
    private mutating func arrange(_ ids: [UUID], under parent: UUID, reach: Int) {
        let had = Set(numbered(under: parent))
        let last = ids.indices.filter { had.contains(ids[$0]) }.max() ?? -1
        number(Array(ids.prefix(max(reach, last) + 1)), under: parent)
    }

    /// Every bud's children in their order: what a walk reads, so it does not filter the whole
    /// tree at every step.
    func childIndex() -> [UUID: [Bud]] {
        index.lookups(of: buds).children
    }

    /// A bud beside `id`, under the same parent, whose title is `title` but for case: the name a
    /// rename to `title` would collide with, as a folder on disk would.
    public func sibling(of id: UUID, named title: String) -> Bud? {
        guard let parent = bud(id)?.parent else { return nil }
        let key = title.lowercased()
        return children(of: parent).first { $0.id != id && $0.text.lowercased() == key }
    }

    public func hasChildren(_ id: UUID) -> Bool {
        !children(of: id).isEmpty
    }

    /// nil for the root; the root for first-layer buds.
    public func parent(of id: UUID) -> UUID? {
        placeIDs.contains(id) ? nil : (bud(id)?.parent ?? rootID)
    }

    /// Nearest first, root last.
    public func ancestors(of id: UUID) -> [UUID] {
        var out: [UUID] = []
        var seen: Set<UUID> = [id]
        var cursor = parent(of: id)
        while let p = cursor, !seen.contains(p) {
            out.append(p)
            seen.insert(p)
            cursor = parent(of: p)
        }
        return out
    }

    public func title(of id: UUID) -> String {
        if id == rootID { return "Everything" }
        if id == inboxID { return "Inbox" }
        if id == warehouseID { return "Warehouse" }
        if id == archiveID { return "Archive" }
        return bud(id)?.text ?? ""
    }

    public func descendants(of id: UUID) -> [UUID] {
        let index = childIndex()
        var out: [UUID] = []
        var stack = (index[id] ?? []).map(\.id)
        var seen: Set<UUID> = [id]
        while let next = stack.popLast() {
            guard seen.insert(next).inserted else { continue }
            out.append(next)
            stack.append(contentsOf: (index[next] ?? []).map(\.id))
        }
        return out
    }

    public func openCount(under id: UUID) -> Int {
        walk(under: id).filter { $0.state == .open }.count
    }

    /// The open to-dos among a bud's own children: the count beside "n inside", so it never
    /// tops it.
    public func openChildren(of id: UUID) -> Int {
        children(of: id).filter { $0.state == .open }.count
    }

    /// Descendants in reading order: each bud before its children, siblings in their order.
    public func walk(under id: UUID) -> [Bud] {
        walk(under: id, index: childIndex())
    }

    /// The same, from a child index read once by the caller, for a walk of more than one root.
    func walk(under id: UUID, index: [UUID: [Bud]]) -> [Bud] {
        var out: [Bud] = []
        // Each bud before its children: a stack of the siblings still to read, last first.
        var stack = Array((index[id] ?? []).reversed())
        var seen: Set<UUID> = [id]
        while let bud = stack.popLast() {
            guard seen.insert(bud.id).inserted else { continue }
            out.append(bud)
            stack.append(contentsOf: (index[bud.id] ?? []).reversed())
        }
        return out
    }

    /// The one open to-do to do next under a bud: the soonest due, then the soonest scheduled,
    /// then the oldest; reading order breaks the remaining ties. Nil when nothing is open.
    public func nextStep(under id: UUID) -> Bud? {
        let open = walk(under: id).filter { $0.state == .open }
        guard var best = open.first else { return nil }
        for bud in open.dropFirst() where Tree.comesFirst(bud, before: best) { best = bud }
        return best
    }

    /// Whether `a` is the sooner step: a date beats no date, an earlier date beats a later one.
    static func comesFirst(_ a: Bud, before b: Bud) -> Bool {
        func sooner(_ x: Date?, _ y: Date?) -> Bool? {
            switch (x, y) {
            case let (x?, y?): return x == y ? nil : x < y
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return nil
            }
        }
        if let byDue = sooner(a.due, b.due) { return byDue }
        if let byWhen = sooner(a.when, b.when) { return byWhen }
        return a.created < b.created
    }

    /// One row of the outline: a bud and how deep it sits under the root.
    public struct OutlineRow: Hashable, Sendable {
        public let id: UUID
        public let depth: Int
    }

    /// The rows the sidebar's tree shows: every bud whose ancestors are all expanded, in reading
    /// order, with its depth. The root itself is not a row.
    public func outline(expanded: Set<UUID>) -> [OutlineRow] {
        var rows: [OutlineRow] = []
        func visit(_ id: UUID, depth: Int) {
            for child in children(of: id) {
                rows.append(OutlineRow(id: child.id, depth: depth))
                if expanded.contains(child.id) { visit(child.id, depth: depth + 1) }
            }
        }
        visit(rootID, depth: 0)
        return rows
    }

    /// The first paragraph of a bud's body, the lede its rows show; empty when there is none.
    public func lede(of id: UUID) -> String {
        guard let body = bud(id)?.body else { return "" }
        return body.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
    }

    /// Today: open to-dos due on or before the day (overdue first), and buds scheduled for the
    /// day or earlier. A bud that is both due and scheduled shows once, under Due.
    public func today(on day: Date = Date(), calendar: Calendar = .current) -> (due: [Bud], scheduled: [Bud]) {
        let end = calendar.startOfDay(for: day).addingTimeInterval(86_400)
        let all = walk(under: rootID)
        let due = all.filter { $0.state == .open && ($0.due.map { $0 < end } ?? false) }
            .sorted { ($0.due!, $0.text) < ($1.due!, $1.text) }
        let dueIDs = Set(due.map(\.id))
        let scheduled = all.filter { !dueIDs.contains($0.id) && !$0.isDone && ($0.when.map { $0 < end } ?? false) }
            .sorted { ($0.when!, $0.text) < ($1.when!, $1.text) }
        return (due, scheduled)
    }

    /// Every open to-do, grouped by the top-level thread it sits under, threads in their order.
    public func openTodos() -> [(thread: Bud, todos: [Bud])] {
        children(of: rootID).compactMap { thread in
            let todos = ([thread] + walk(under: thread.id)).filter { $0.state == .open }
            return todos.isEmpty ? nil : (thread, todos)
        }
    }

    /// Every pinned bud, in reading order.
    public func pinned() -> [Bud] {
        walk(under: rootID).filter(\.pinned)
    }

    /// The file a bud would be on disk, as the document bar shows it:
    /// "Everything / Launch the newsletter / pick-a-name.md".
    public func filePath(of id: UUID) -> String {
        let folders = ([rootID] + ancestors(of: id).reversed().filter { $0 != rootID }).map { title(of: $0) }
        return (folders + [Tree.fileName(for: title(of: id))]).joined(separator: " / ")
    }

    /// A title as a file name: lowercase, words joined by dashes, nothing but letters and digits.
    public static func fileName(for title: String) -> String {
        let words = title.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        return (words.isEmpty ? "untitled" : words.joined(separator: "-")) + ".md"
    }

    /// The titles above a bud, root left out: "Launch the newsletter › Pick a name".
    public func breadcrumb(of id: UUID) -> [String] {
        ancestors(of: id).reversed().filter { $0 != rootID }.map { title(of: $0) }
    }

    /// The orbit a bud belongs to: its parent and every sibling, itself included. The root's
    /// orbit is the root alone.
    public func orbit(of id: UUID) -> Set<UUID> {
        guard let parent = parent(of: id) else { return [id] }
        return Set(children(of: parent).map(\.id)).union([parent, id])
    }

    /// A peek inside a bud: the first few titles under it, in reading order.
    public func peek(into id: UUID, limit: Int = 3) -> [String] {
        children(of: id).prefix(limit).map(\.text)
    }

    /// The kind a new bud starts as: a to-do under a to-do, a note under a note or the root.
    public func suggestsTodo(under parent: UUID) -> Bool {
        bud(parent)?.isTodo ?? false
    }

    /// A new bud at the end of a level: the next number when the level has numbers, else none,
    /// and it sorts by name.
    @discardableResult
    public mutating func add(_ text: String, todo: Bool, under parent: UUID, id: UUID = UUID(), created: Date = Date()) -> Bud {
        let bud = Bud(id: id, text: text, state: todo ? .open : nil, parent: parent, order: nextOrder(under: parent), created: created)
        buds.append(bud)
        return bud
    }

    /// Trades the places of two siblings. False, and nothing changes, when they are the same bud
    /// or do not share a parent.
    @discardableResult
    public mutating func swap(_ a: UUID, _ b: UUID) -> Bool {
        guard a != b, let first = bud(a), let second = bud(b), first.parent == second.parent else { return false }
        var ids = children(of: first.parent).map(\.id)
        guard let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: b) else { return false }
        ids.swapAt(i, j)
        arrange(ids, under: first.parent, reach: max(i, j))
        return true
    }

    /// Puts a level in the sequence of `ids`, all of the parent's children, as a drop leaves it:
    /// numbered from the top through the last bud whose place changed and every bud that had a
    /// number. Nothing changes when the sequence is the one the level has.
    public mutating func put(_ ids: [UUID], under parent: UUID) {
        let now = children(of: parent).map(\.id)
        guard let reach = ids.indices.last(where: { !now.indices.contains($0) || now[$0] != ids[$0] }) else { return }
        arrange(ids, under: parent, reach: reach)
    }

    /// The sibling `offset` places away in the order: -1 the one before, 1 the one after. Nil at
    /// either end, and for the root and the Inbox.
    public func sibling(of id: UUID, offset: Int) -> UUID? {
        guard let parent = bud(id)?.parent else { return nil }
        let ids = children(of: parent).map(\.id)
        guard let i = ids.firstIndex(of: id), ids.indices.contains(i + offset) else { return nil }
        return ids[i + offset]
    }

    /// Sets the order of a parent's children to the order of `ids`; children not named keep
    /// their places after them.
    public mutating func reorder(_ ids: [UUID], under parent: UUID) {
        let named = Set(ids)
        let rest = children(of: parent).map(\.id).filter { !named.contains($0) }
        let at = index.lookups(of: buds).byID
        for (index, id) in (ids + rest).enumerated() {
            guard let i = at[id], buds[i].parent == parent else { continue }
            buds[i].order = Double(index + 1)
        }
    }

    /// Takes the numbers off a parent's children, so they sort by name. The ids whose number it
    /// took, in their order before.
    @discardableResult
    public mutating func clearOrder(under parent: UUID) -> [UUID] {
        let ids = numbered(under: parent)
        clearOrder(Set(ids), under: parent)
        return ids
    }

    /// Takes the numbers off the children of a parent that `ids` names; the rest keep theirs.
    public mutating func clearOrder(_ ids: Set<UUID>, under parent: UUID) {
        let at = index.lookups(of: buds).byID
        for id in ids {
            guard let i = at[id], buds[i].parent == parent, buds[i].order != nil else { continue }
            buds[i].order = nil
        }
    }

    /// The number each child of a parent has, none included: what `setOrders` puts back.
    public func orders(under parent: UUID) -> [UUID: Double?] {
        Dictionary(children(of: parent).map { ($0.id, $0.order) }, uniquingKeysWith: { first, _ in first })
    }

    /// Gives each bud named the number it had, none included, while it is still a child of
    /// `parent`.
    public mutating func setOrders(_ orders: [UUID: Double?], under parent: UUID) {
        let at = index.lookups(of: buds).byID
        for (id, order) in orders {
            guard let i = at[id], buds[i].parent == parent, buds[i].order != order else { continue }
            buds[i].order = order
        }
    }

    /// Numbers `ids` from 1 in their sequence, as a vault's `reorder` does; the rest of the
    /// parent's children keep what they have.
    public mutating func number(_ ids: [UUID], under parent: UUID) {
        let at = index.lookups(of: buds).byID
        var next = 0.0
        for id in ids {
            guard let i = at[id], buds[i].parent == parent else { continue }
            next += 1
            buds[i].order = next
        }
    }

    /// Puts `id` among its siblings right after `other`, or first when `other` is nil or no
    /// sibling of it. The rest keep their order. The ids of the parent's children in their new
    /// order, nil for a bud the tree does not hold.
    @discardableResult
    public mutating func place(_ id: UUID, after other: UUID?) -> [UUID]? {
        guard let parent = bud(id)?.parent else { return nil }
        var ids = children(of: parent).map(\.id).filter { $0 != id }
        let at = other.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        ids.insert(id, at: at)
        arrange(ids, under: parent, reach: at)
        return ids
    }

    /// The sibling ⌘↑ or ⌘↓ trades places with: the to-do `offset` places away in `level`, the
    /// level as a list shows it, when it shares the parent of `id`. Nil at either end and for a
    /// line that is only linked there.
    public func partner(of id: UUID, by offset: Int, in level: [UUID]) -> UUID? {
        guard let index = level.firstIndex(of: id), level.indices.contains(index + offset) else { return nil }
        let other = level[index + offset]
        guard let parent = bud(id)?.parent, bud(other)?.parent == parent else { return nil }
        return other
    }

    /// Capture: one line, no place in mind. It lands in the Inbox, a note, or an open to-do when
    /// `todo`, carrying `body` and `when`: after the last numbered one, or by its name when the
    /// Inbox has buds with no number.
    @discardableResult
    public mutating func capture(
        _ line: String, source: String, todo: Bool = false, created: Date = Date(), id: UUID = UUID(), body: String = "", when: Date? = nil
    ) -> Bud {
        var bud = Bud(
            id: id, text: line, state: todo ? .open : nil, parent: inboxID, order: nextOrder(under: inboxID), created: created, source: source
        )
        bud.body = body
        bud.when = when
        buds.append(bud)
        return bud
    }

    /// A source item planted under a parent, the Inbox included, as a bud carrying its `from`
    /// key, after the parent's last child.
    @discardableResult
    public mutating func plant(_ text: String, todo: Bool, under parent: UUID, from key: String, id: UUID = UUID(), created: Date = Date()) -> Bud {
        var bud = add(text, todo: todo, under: parent, id: id, created: created)
        bud.from = key
        buds[buds.count - 1] = bud
        return bud
    }

    /// `tpl/Weekly review/2026-11-09T09:00Z`: the template and the minute it was stamped for, in UTC.
    public static func stampKey(_ template: String, at date: Date) -> String {
        "tpl/\(template)/\(stampFormatter.string(from: date))"
    }

    /// The minute a stamp key names, read back the way `stampKey` wrote it; nil for any other key.
    public static func stampOccurrence(of key: String) -> Date? {
        guard key.hasPrefix("tpl/"), let stamp = key.split(separator: "/").last else { return nil }
        return stampFormatter.date(from: String(stamp))
    }

    /// The one formatter both directions of a stamp key share: UTC, so two devices in different
    /// zones name one occurrence alike.
    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm'Z'"
        return formatter
    }()

    /// The templates in the Warehouse, in their order.
    public func templates() -> [Bud] { children(of: warehouseID) }

    /// The bud a source item was planted as, outside the Trash.
    public func planted(from key: String) -> Bud? {
        buds.first { $0.from == key }
    }

    /// What waits in the Inbox, in reading order.
    public func inbox() -> [Bud] {
        children(of: inboxID)
    }

    /// Gives a bud and its whole branch a new parent, after the parent's last numbered child, or
    /// by its name in a level with no numbers. Refuses a
    /// move under itself or its own descendant, and an unknown bud or parent; true when it moved.
    @discardableResult
    public mutating func move(_ id: UUID, under parent: UUID) -> Bool {
        guard let i = position(of: id) else { return false }
        guard placeIDs.contains(parent) || bud(parent) != nil else { return false }
        guard parent != id, !descendants(of: id).contains(parent) else { return false }
        let next = nextOrder(under: parent)
        buds[i].parent = parent
        buds[i].order = next
        return true
    }

    public mutating func update(_ id: UUID, text: String, todo: Bool) {
        guard let i = position(of: id) else { return }
        buds[i].text = text
        if todo, buds[i].state == nil { buds[i].state = .open }
        if !todo { buds[i].state = nil }
    }

    public mutating func setBody(_ id: UUID, _ body: String) {
        guard let i = position(of: id) else { return }
        buds[i].body = body
    }

    public mutating func setWhen(_ id: UUID, _ when: Date?) {
        guard let i = position(of: id) else { return }
        buds[i].when = when
    }

    public mutating func setDue(_ id: UUID, _ due: Date?) {
        guard let i = position(of: id) else { return }
        buds[i].due = due
    }

    /// One emoji before the bud's name; nil or an empty text clears it. A text that is not one
    /// emoji changes nothing, as every vault refuses it.
    public mutating func setEmoji(_ id: UUID, _ emoji: String?) {
        let emoji = emoji.flatMap { $0.isEmpty ? nil : $0 }
        guard emoji.map(BudEmoji.isOne) ?? true, let i = position(of: id) else { return }
        buds[i].emoji = emoji
    }

    /// How long the bud takes, in minutes; nil clears it. A length outside one minute to a week
    /// changes nothing, as every vault refuses it.
    public mutating func setLength(_ id: UUID, _ minutes: Int?) {
        guard minutes.map(BudLength.isValid) ?? true, let i = position(of: id) else { return }
        buds[i].length = minutes
    }

    /// How a folder sorts what it holds; nil takes the choice off, back to `FolderSort.of`'s rule.
    public mutating func setSort(_ id: UUID, _ sort: FolderSort?) {
        guard let i = position(of: id) else { return }
        buds[i].sort = sort
    }

    /// The day a finished chapter was closed into the Archive and the area it left; nil clears each.
    public mutating func setClosed(_ id: UUID, _ closed: Date?, from area: UUID?) {
        guard let i = position(of: id) else { return }
        buds[i].closed = closed
        buds[i].closedFrom = area
    }

    public mutating func setPinned(_ id: UUID, _ pinned: Bool) {
        guard let i = position(of: id) else { return }
        buds[i].pinned = pinned
    }

    public mutating func toggle(_ id: UUID) {
        guard let i = position(of: id), let state = buds[i].state else { return }
        buds[i].state = state == .done ? .open : .done
    }

    /// Closes an open to-do; with `cascade` every open to-do under it closes too, notes and done
    /// ones untouched. Returns the ids it changed, the bud first, so they can be reopened exactly.
    /// Closing never cascades on its own: the caller asks.
    @discardableResult
    public mutating func close(_ id: UUID, cascade: Bool) -> [UUID] {
        guard let i = position(of: id), buds[i].state == .open else { return [] }
        let at = index.lookups(of: buds).byID
        let below = cascade ? descendants(of: id) : []
        buds[i].state = .done
        var changed = [id]
        guard cascade else { return changed }
        for inside in below {
            guard let j = at[inside], buds[j].state == .open else { continue }
            buds[j].state = .done
            changed.append(inside)
        }
        return changed
    }

    /// Sets closed to-dos back to open; anything else is left alone.
    public mutating func reopen(_ ids: [UUID]) {
        let at = index.lookups(of: buds).byID
        for id in ids {
            guard let i = at[id], buds[i].state == .done else { continue }
            buds[i].state = .open
        }
    }

    /// Removes a bud and its whole subtree.
    public mutating func remove(_ id: UUID) {
        let gone = Set(descendants(of: id) + [id])
        buds.removeAll { gone.contains($0.id) }
    }

    /// Trashes a bud and its whole branch: it moves to the Trash and is handed back, so it can be
    /// restored as it was: same ids, same parents, same order. Empty when the bud is unknown.
    @discardableResult
    public mutating func trash(_ id: UUID, at now: Date = Date()) -> [Bud] {
        guard bud(id) != nil else { return [] }
        let gone = Set(descendants(of: id) + [id])
        let branch = [bud(id)!] + buds.filter { gone.contains($0.id) && $0.id != id }
        buds.removeAll { gone.contains($0.id) }
        trashed.append(TrashedBranch(at: now, buds: branch))
        return branch
    }

    /// Puts a branch back and takes it out of the Trash. A bud whose id is already in the tree is
    /// skipped; a bud whose parent is gone lands under Everything, after the last thread.
    public mutating func restore(_ branch: [Bud]) {
        let present = Set(buds.map(\.id))
        let ids = Set(branch.map(\.id))
        trashed.removeAll { ids.contains($0.id) }
        var next = nextOrder(under: rootID)
        for var bud in branch where !present.contains(bud.id) {
            let parentKnown = placeIDs.contains(bud.parent) || ids.contains(bud.parent) || present.contains(bud.parent)
            if !parentKnown {
                bud.parent = rootID
                bud.order = next
                next = next.map { $0 + 1 }
            }
            buds.append(bud)
        }
    }

    /// Restores the branch in the Trash that hangs from this bud; nothing when it is not there.
    public mutating func restore(_ id: UUID) {
        guard let branch = trashed.first(where: { $0.id == id }) else { return }
        restore(branch.buds)
    }

    /// Drops a branch from the Trash for good.
    public mutating func deleteForever(_ id: UUID) {
        trashed.removeAll { $0.id == id }
    }

    public mutating func emptyTrash() {
        trashed.removeAll()
    }

    /// Finished chapters: the threads under Everything that are closed, in their order.
    public func archived() -> [Bud] {
        children(of: rootID).filter(\.isDone)
    }

    /// The archived areas: what the Archive place holds at its top, each with what is inside
    /// it, in name order.
    public func archivedAreas() -> [Bud] {
        children(of: archiveID).sorted { a, b in
            let (x, y) = (AreaRow(a).name, AreaRow(b).name)
            let order = x.localizedCaseInsensitiveCompare(y)
            return order == .orderedSame ? a.id.uuidString < b.id.uuidString : order == .orderedAscending
        }
    }

    /// How many buds are inside each of `ids`, at any depth, read over one child index: what a
    /// page of many rows counts at once.
    public func insideCounts(of ids: [UUID]) -> [UUID: Int] {
        let index = childIndex()
        var counts: [UUID: Int] = [:]
        for id in ids {
            var count = 0
            var stack = (index[id] ?? []).map(\.id)
            var seen: Set<UUID> = [id]
            while let next = stack.popLast() {
                guard seen.insert(next).inserted else { continue }
                count += 1
                stack.append(contentsOf: (index[next] ?? []).map(\.id))
            }
            counts[id] = count
        }
        return counts
    }

    /// Whether a bud sits in the Archive place, an archived area or anything inside one.
    public func isInArchive(_ id: UUID) -> Bool {
        ancestors(of: id).contains(archiveID)
    }

    /// The area a finished chapter left for the Archive, while it is still an area: open at the
    /// top level. Nil when it was an area of its own, or that area is gone or closed too.
    public func closedArea(of id: UUID) -> Bud? {
        guard let chapter = bud(id), chapter.parent == rootID, chapter.isDone, let area = chapter.closedFrom,
              let bud = bud(area), bud.parent == rootID, !bud.isDone else { return nil }
        return bud
    }

    /// The moment a still picture of the seed world is taken: a Tuesday morning, so "today",
    /// "tomorrow" and overdue read the same on every run.
    public static let stillNow = Date(timeIntervalSince1970: 1_793_700_000)

    /// A small fictional world: a newsletter being launched, with a few bodies, two due dates,
    /// one scheduled day and one pinned bud, so every lens and picture has something to show.
    /// Its days are told from `now`, and its ids and order are the same every time, so two
    /// seeds made at the same moment are equal.
    public static func seed(now: Date = Date()) -> Tree {
        var t = seedAsMade(now: now)
        // Laid out as the sidebar shows a vault: two areas holding three projects, and the
        // roadmap a project in no area. Each move puts the project last in its area.
        func top(_ title: String) -> UUID { t.children(of: rootID).first { $0.text == title }!.id }
        let routines = top("Routines"), side = top("Side project")
        t.move(top("Health reset"), under: routines)
        t.move(top("Learn a language"), under: routines)
        t.move(top("Launch the newsletter"), under: side)
        return t
    }

    /// The sample world as it was first made, every project at the top: the shape an older
    /// sample still has.
    static func seedAsMade(now: Date = Date()) -> Tree {
        var t = Tree()
        let day: TimeInterval = 86_400
        var made = 0
        // 5eed…0001, 5eed…0002 and so on: fixed ids, in the order the buds are made.
        func nextID() -> UUID {
            made += 1
            return UUID(uuidString: String(format: "5eed0000-0000-4000-8000-%012d", made))!
        }
        // Made a second apart over the minute before now, so the newest is still the last one.
        @discardableResult
        func add(_ text: String, todo: Bool, under parent: UUID) -> Bud {
            let id = nextID()
            let created = now.addingTimeInterval(Double(made) - 60)
            return t.add(text, todo: todo, under: parent, id: id, created: created)
        }
        @discardableResult
        func capture(_ line: String, source: String, created: Date) -> Bud {
            t.capture(line, source: source, created: created, id: nextID())
        }
        let newsletter = add("Launch the newsletter", todo: true, under: rootID)
        t.setBody(newsletter.id, "A monthly letter for the garden club: one story, one tip, one date.\n\nFirst issue goes out when the name and the sender are settled.")
        t.setPinned(newsletter.id, true)
        let name = add("Pick a name", todo: true, under: newsletter.id)
        t.setDue(name.id, now.addingTimeInterval(2 * day))
        add("Shortlist three candidates", todo: true, under: name.id)
        add("Ask two readers which one lands", todo: true, under: name.id)
        let short = add("Short names read better in the inbox", todo: false, under: name.id)
        t.setBody(short.id, "Most inboxes cut the sender name at about twenty characters.")
        let sender = add("Set up the sender", todo: true, under: newsletter.id)
        add("Domain records are in the shared doc", todo: false, under: sender.id)
        let verify = add("Verify the address", todo: true, under: sender.id)
        t.setDue(verify.id, now.addingTimeInterval(-1 * day))
        let design = add("Design notes", todo: false, under: newsletter.id)
        add("Warm, not corporate", todo: false, under: design.id)
        add("First issue outline", todo: false, under: newsletter.id)
        let roadmap = add("Q4 roadmap", todo: true, under: rootID)
        add("Review the onboarding flow", todo: true, under: roadmap.id)
        add("Launch notes", todo: false, under: roadmap.id)
        let language = add("Learn a language", todo: true, under: rootID)
        add("Ten minutes a day", todo: true, under: language.id)
        let health = add("Health reset", todo: true, under: rootID)
        let walk = add("A walk before the first meeting", todo: true, under: health.id)
        t.setWhen(walk.id, now)
        add("Routines", todo: false, under: rootID)
        add("Gift ideas", todo: false, under: rootID)
        add("Side project", todo: false, under: rootID)
        let printer = capture("Ask the printer about paper samples", source: "mac", created: now.addingTimeInterval(-1 * day))
        add("Three paper weights to compare", todo: false, under: printer.id)
        capture("A recipe to try for the first issue", source: "iphone", created: now)
        // The world was put in order by hand: each level keeps the order its buds were made in.
        var numbers: [UUID: Double] = [:]
        for i in t.buds.indices {
            numbers[t.buds[i].parent, default: 0] += 1
            t.buds[i].order = numbers[t.buds[i].parent]
        }
        return t
    }
}

/// Where a bud sorts among its siblings, as Obsidian's explorer has them: its number, none after
/// every number, then its name folded for case and diacritics, then its id so a tie reads the
/// same everywhere.
struct SiblingKey: Comparable {
    let order: Double
    let name: String
    let id: String

    init(_ bud: Bud) {
        order = bud.order ?? .infinity
        name = bud.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        id = bud.id.uuidString
    }

    /// Names compare as the Finder and Obsidian do, numbers by their value: "Week 9" before
    /// "Week 10".
    static func < (a: SiblingKey, b: SiblingKey) -> Bool {
        if a.order != b.order { return a.order < b.order }
        return named(a, b)
    }

    /// By name alone, numbers set aside, the id breaking a tie: a folder sorted by name.
    static func byName(_ a: Bud, _ b: Bud) -> Bool {
        named(SiblingKey(a), SiblingKey(b))
    }

    private static func named(_ a: SiblingKey, _ b: SiblingKey) -> Bool {
        switch a.name.localizedStandardCompare(b.name) {
        case .orderedAscending: return true
        case .orderedDescending: return false
        case .orderedSame: return a.id < b.id
        }
    }
}

/// A tree's lookups, read from its buds the first time one asks and kept until they change. A
/// class, so a tree's copies share what one of them read; the lock keeps two threads from
/// reading it at once.
final class TreeIndex: @unchecked Sendable {
    struct Lookups {
        /// Where each bud is in `buds`, the first one when an id is there twice.
        var byID: [UUID: Int] = [:]
        /// Each bud's children in their order.
        var children: [UUID: [Bud]] = [:]
    }

    private let lock = NSLock()
    private var read: Lookups?
    private var titleIndex: TitleIndex?

    func lookups(of buds: [Bud]) -> Lookups {
        lock.lock()
        defer { lock.unlock() }
        if let read { return read }
        var made = Lookups()
        made.byID.reserveCapacity(buds.count)
        for (i, bud) in buds.enumerated() where made.byID[bud.id] == nil { made.byID[bud.id] = i }
        // Each bud's key is read once, not at every comparison of the sort.
        let keyed = Dictionary(grouping: buds.map { (key: SiblingKey($0), bud: $0) }, by: \.bud.parent)
        made.children = keyed.mapValues { kids in kids.sorted { $0.key < $1.key }.map(\.bud) }
        read = made
        return made
    }

    func titles(of tree: Tree) -> TitleIndex {
        lock.lock()
        defer { lock.unlock() }
        if let titleIndex { return titleIndex }
        let made = TitleIndex(buds: tree.buds)
        titleIndex = made
        return made
    }
}
