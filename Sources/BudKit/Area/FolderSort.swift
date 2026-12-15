import Foundation

/// How a folder sorts what it holds: by name, newest or oldest first, or by hand, the order its
/// buds were dragged into. A folder keeps its choice in its own frontmatter as `sort`.
public enum FolderSort: String, CaseIterable, Codable, Hashable, Sendable {
    case name, newest, oldest, manual

    /// The menu's word.
    public var label: String {
        switch self {
        case .name: return "Name"
        case .newest: return "Newest"
        case .oldest: return "Oldest"
        case .manual: return "Manual"
        }
    }

    /// What the toast says once a folder sorts so.
    public var message: String {
        switch self {
        case .name: return "Sorted by name"
        case .newest: return "Sorted by newest"
        case .oldest: return "Sorted by oldest"
        case .manual: return "Sorted by hand"
        }
    }

    /// How `folder` sorts: its own choice, else by hand when any bud in it has a number and by
    /// name when none has. The top level, the sidebar's areas, is always by hand.
    public static func of(_ folder: UUID, in tree: Tree) -> FolderSort {
        if folder == rootID { return .manual }
        if let chosen = tree.bud(folder)?.sort { return chosen }
        return tree.numbered(under: folder).isEmpty ? .name : .manual
    }

    /// `buds` as this sort shows them: by hand keeps the order they come in, the tree's; by name
    /// compares as the Finder does; newest and oldest go by the date the list's Modified column
    /// shows, the file's `modified` date or else when the bud was made, the name breaking a tie.
    public func arrange(_ buds: [Bud], modified: (UUID) -> Date? = { _ in nil }) -> [Bud] {
        switch self {
        case .manual:
            return buds
        case .name:
            return buds.sorted(by: SiblingKey.byName)
        case .newest, .oldest:
            let newest = self == .newest
            let dates = Dictionary(buds.map { ($0.id, modified($0.id) ?? $0.created) }, uniquingKeysWith: { first, _ in first })
            return buds.sorted { a, b in
                let x = dates[a.id] ?? a.created, y = dates[b.id] ?? b.created
                if x != y { return newest ? x > y : x < y }
                return SiblingKey.byName(a, b)
            }
        }
    }

    /// Files and repositories, which have no number: by name, except newest and oldest, which go
    /// by when each was last changed. One with no date goes last.
    func arrange(_ rows: [ListingRow]) -> [ListingRow] {
        func byName(_ a: ListingRow, _ b: ListingRow) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        switch self {
        case .name, .manual:
            return rows.sorted(by: byName)
        case .newest, .oldest:
            let newest = self == .newest
            return rows.sorted { a, b in
                switch (a.modified, b.modified) {
                case let (x?, y?) where x != y: return newest ? x > y : x < y
                case (nil, _?): return false
                case (_?, nil): return true
                default: return byName(a, b)
                }
            }
        }
    }
}

/// Where a dragged row lands among its section, told from the rows alone, so every list that
/// reorders by a drag reads it the one way.
public enum DragOrder {
    /// The gap a drop over the row at `index`, `y` points down a row `height` tall, lands in: the
    /// one before the row in its upper half, the one after it in its lower. Gaps count from 0,
    /// before the first row, to the section's length, after the last.
    public static func gap(over index: Int, y: Double, height: Double) -> Int {
        y < height / 2 ? index : index + 1
    }

    /// Whether moving the row at `from` to `gap` leaves the section as it is: the gaps either
    /// side of the row itself.
    public static func stays(_ from: Int, at gap: Int) -> Bool {
        gap == from || gap == from + 1
    }

    /// `section` with the row at `from` taken out and put in at `gap`, a gap of the section as it
    /// was. A `from` outside the section leaves it as it is.
    public static func moved(_ section: [UUID], from: Int, to gap: Int) -> [UUID] {
        guard section.indices.contains(from) else { return section }
        var ids = section
        let id = ids.remove(at: from)
        let at = min(max(gap > from ? gap - 1 : gap, 0), ids.count)
        ids.insert(id, at: at)
        return ids
    }

    /// The level's whole sequence after the row at `from` of `section` drops in `gap`: the
    /// section's rows keep the places they hold in `level`, filled in their new order, and the
    /// rest of the level, the other sections, stays where it is. `level` is every child of the
    /// parent in its order; a row of the section the level does not hold is left out.
    public static func sequence(moving from: Int, to gap: Int, in section: [UUID], level: [UUID]) -> [UUID] {
        guard section.indices.contains(from) else { return level }
        let inLevel = Set(level)
        let order = moved(section, from: from, to: gap).filter { inLevel.contains($0) }
        let members = Set(order)
        var refill = order.makeIterator()
        return level.map { id in members.contains(id) ? (refill.next() ?? id) : id }
    }
}

/// The bud a drop target holds while one hovers over it. Each hover counts up, so the id read
/// for a hover that has ended is dropped rather than lighting a target nothing is over.
public struct DropHold: Equatable, Sendable {
    public private(set) var hover = 0
    public private(set) var bud: UUID?

    public init() {}

    /// A bud comes over the target: a new hover, nothing read yet.
    public mutating func enter() -> Int {
        hover += 1
        bud = nil
        return hover
    }

    /// The bud read for `hover`, kept only while that hover lasts. Whether it was kept.
    public mutating func take(_ id: UUID, for hover: Int) -> Bool {
        guard hover == self.hover else { return false }
        bud = id
        return true
    }

    /// The bud left, or dropped: the hover ends.
    public mutating func leave() {
        hover += 1
        bud = nil
    }
}
