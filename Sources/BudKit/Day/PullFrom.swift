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
        // A `#` alone is a tag still being typed and filters nothing yet.
        let parts = query.split(whereSeparator: \.isWhitespace).map(String.init).filter { !$0.allSatisfy { $0 == "#" } }
        let marked = parts.filter { $0.hasPrefix("#") }
        let tags = marked.compactMap(BudTags.clean).map(BudTags.key)
        let words = parts.filter { !$0.hasPrefix("#") }
        // A `#` part that is not a tag, as `#1`, matches nothing.
        guard tags.count == marked.count, !parts.isEmpty else { return [] }
        return (tree.walk(under: rootID) + tree.walk(under: inboxID)).filter { bud in
            guard bud.state == .open else { return false }
            let carried = bud.allTags.map(BudTags.key)
            return words.allSatisfy(bud.text.localizedStandardContains)
                && tags.allSatisfy { tag in carried.contains { $0 == tag || $0.hasPrefix(tag + "/") } }
        }
    }
}

/// Pull from as one tree on one day has it: the groups, the lookup its rows read, and Find's
/// answers by query.
final class PullFromCache {
    let day: Date
    let pull: PullFrom
    let lookup: TodoLookup
    var found: [String: [Bud]] = [:]

    init(_ tree: Tree, now: Date, calendar: Calendar, places: VaultPlaces = VaultPlaces()) {
        day = calendar.startOfDay(for: now)
        pull = PullFrom(tree, now: now, calendar: calendar)
        lookup = TodoLookup(tree, places: places)
    }
}

#if canImport(SwiftUI)
extension BudStore {
    /// Pull from as the tree has it now, made again when the tree or the day changes. Pulling a
    /// to-do is `pull`: its `when` becomes the shown day and its file stays where it is.
    public var pullFrom: PullFrom { pullCached().pull }

    /// The lookup Pull from's rows read, made with it.
    var pullFromLookup: TodoLookup { pullCached().lookup }

    /// Find over every open to-do, each query answered once per tree.
    public func pullFromFind(_ query: String) -> [Bud] {
        let cache = pullCached()
        if let hit = cache.found[query] { return hit }
        let found = PullFrom.find(query, in: tree)
        cache.found[query] = found
        return found
    }

    /// Pulls a to-do into the day page's shown day: its `when` becomes that day, or today when
    /// the page shows a past day, which takes nothing in.
    public func pull(_ id: UUID) {
        setWhen(id, shownKind == .past ? today : shownDay)
    }

    private func pullCached() -> PullFromCache {
        if let cache = pullCache, cache.day == calendar.startOfDay(for: now) { return cache }
        let made = PullFromCache(tree, now: now, calendar: calendar, places: vaultPlaces)
        pullCache = made
        return made
    }
}
#endif
