import Foundation

/// What Pull from offers to add to the day, read from the tree once per render: Due soon, then
/// each area with an open to-do, its next to-do and the web address saved on it.
public struct PullFrom {
    /// An area in Pull from: its emoji and name, the to-do to do next there, and the first web
    /// address in its note, when it has one.
    public struct Group: Identifiable, Hashable, Sendable {
        public let area: AreaRow
        public let next: Bud
        public let link: URL?

        public var id: UUID { area.id }
    }

    /// The open to-dos due within seven days, overdue included, soonest first.
    public let dueSoon: [Bud]
    /// Each area with an open to-do, oldest area first.
    public let groups: [Group]

    public init(_ tree: Tree, now: Date, calendar: Calendar = .current) {
        dueSoon = tree.dueSoon(on: now, calendar: calendar)
        groups = tree.areaNextSteps().map { area, next in
            Group(area: AreaRow(area), next: next, link: TodoText.firstURL(in: area.body))
        }
    }

    /// Find: every open to-do in the vault whose title holds each word of the query and that
    /// carries each `#tag` in it (or a tag nested under it), in reading order. An empty query
    /// finds nothing.
    public static func find(_ query: String, in tree: Tree) -> [Bud] {
        let parts = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let tags = parts.filter { $0.hasPrefix("#") }.compactMap(BudTags.clean).map(BudTags.key)
        let words = parts.filter { !$0.hasPrefix("#") }.map { $0.lowercased() }
        guard !tags.isEmpty || !words.isEmpty else { return [] }
        return (tree.walk(under: rootID) + tree.walk(under: inboxID)).filter { bud in
            guard bud.state == .open else { return false }
            let title = bud.text.lowercased()
            let carried = bud.allTags.map(BudTags.key)
            return words.allSatisfy(title.contains)
                && tags.allSatisfy { tag in carried.contains { $0 == tag || $0.hasPrefix(tag + "/") } }
        }
    }
}

#if canImport(SwiftUI)
extension BudStore {
    /// Pull from as the tree has it now. Pulling a to-do is `planToday`: its `when` becomes
    /// today and its file stays where it is.
    public var pullFrom: PullFrom { PullFrom(tree, now: now, calendar: calendar) }
}
#endif
