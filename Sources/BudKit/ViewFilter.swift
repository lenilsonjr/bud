import Foundation

/// One chip of the To-dos view: a question every to-do it lists must answer. Open and Done ask
/// for a state, so on together they ask for either; every other chip narrows the list further.
/// A chip is kept as a short key, so a saved view reads the same on every device.
public enum ViewFilter: Hashable, Sendable {
    case open
    case dueToday
    case pinned
    /// A tag the to-do carries, or one nested under it, as `LensQuery` reads tags.
    case tag(String)
    /// A to-do whose link points at an item on the service.
    case linked(LinkedItem.Service)
    case done
    /// A key a newer build wrote: it matches nothing, and is kept as it was read.
    case other(String)

    /// The key the vault keeps: "open", "due-today", "pinned", "#waiting", "from:github", "done".
    public var key: String {
        switch self {
        case .open: return "open"
        case .dueToday: return "due-today"
        case .pinned: return "pinned"
        case .tag(let tag): return "#" + BudTags.key(tag)
        case .linked(let service): return "from:" + service.rawValue
        case .done: return "done"
        case .other(let key): return key
        }
    }

    public init(key: String) {
        switch key {
        case "open": self = .open
        case "due-today": self = .dueToday
        case "pinned": self = .pinned
        case "done": self = .done
        default:
            if key.hasPrefix("#"), let tag = BudTags.clean(String(key.dropFirst())) {
                self = .tag(BudTags.key(tag))
            } else if key.hasPrefix("from:"), let service = LinkedItem.Service(rawValue: String(key.dropFirst(5))) {
                self = .linked(service)
            } else {
                self = .other(key)
            }
        }
    }

    /// The chip's word: "Open to-dos", "#waiting", "From GitHub".
    public var label: String {
        switch self {
        case .open: return "Open to-dos"
        case .dueToday: return "Due today"
        case .pinned: return "Pinned"
        case .tag(let tag): return "#" + tag
        case .linked(let service): return "From " + service.name
        case .done: return "Done"
        case .other(let key): return key
        }
    }

    /// The chip as Go anywhere writes it beside a saved view's name: "#waiting", "from github".
    public var summary: String {
        switch self {
        case .open: return "open"
        case .dueToday: return "due today"
        case .pinned: return "pinned"
        case .tag(let tag): return "#" + tag
        case .linked(let service): return "from " + service.name.lowercased()
        case .done: return "done"
        case .other(let key): return key
        }
    }

    /// Where the chip sits in the row: the fixed chips first, the tags by name, then the
    /// services, Done, and what a newer build wrote.
    private var rank: (Int, String) {
        switch self {
        case .open: return (0, "")
        case .dueToday: return (1, "")
        case .pinned: return (2, "")
        case .tag(let tag): return (3, tag)
        case .linked(let service): return (4, service.rawValue)
        case .done: return (5, "")
        case .other(let key): return (6, key)
        }
    }

    /// The chips in the row's order, each once.
    public static func normalized(_ filters: [ViewFilter]) -> [ViewFilter] {
        var seen: Set<ViewFilter> = []
        return filters.filter { seen.insert($0).inserted }.sorted { $0.rank < $1.rank }
    }

    /// The chips the To-dos view opens on.
    public static let opening: [ViewFilter] = [.open]

    /// The chips the row offers for a tree: Open to-dos, Due today, Pinned, one per tag a to-do
    /// carries, From GitHub, Done, and any chip on that the tree no longer offers.
    public static func offered(in tree: Tree, on: [ViewFilter] = []) -> [ViewFilter] {
        var tags: [String] = []
        for bud in tree.walk(under: rootID) where bud.isTodo {
            for tag in bud.allTags {
                let key = BudTags.key(tag)
                if !tags.contains(key) { tags.append(key) }
            }
        }
        let fixed: [ViewFilter] = [.open, .dueToday, .pinned, .linked(.github), .done]
        return normalized(fixed + tags.map(ViewFilter.tag) + on)
    }

    /// The chips as one question, toggled: `filter` goes on, or off when it was on.
    public static func toggling(_ filter: ViewFilter, in filters: [ViewFilter]) -> [ViewFilter] {
        filters.contains(filter) ? filters.filter { $0 != filter } : normalized(filters + [filter])
    }
}

/// A list of to-dos asked with chips, told from the tree alone so it tests on any platform.
public struct ViewQuery: Hashable, Sendable {
    public var filters: [ViewFilter]

    public init(_ filters: [ViewFilter]) {
        self.filters = ViewFilter.normalized(filters)
    }

    /// Whether one to-do answers every chip. An area is never one of the view's to-dos.
    func matches(_ bud: Bud, end: Date) -> Bool {
        // A bud right under the root is an area, whatever it carries: its page is the area's.
        guard bud.isTodo, bud.parent != rootID else { return false }
        let open = filters.contains(.open), done = filters.contains(.done)
        if open != done {
            if open && bud.state != .open { return false }
            if done && bud.state != .done { return false }
        }
        for filter in filters {
            switch filter {
            case .open, .done: continue
            case .dueToday:
                guard let due = bud.due, due < end else { return false }
            case .pinned:
                if !bud.pinned { return false }
            case .tag(let wanted):
                let tag = BudTags.key(wanted), carried = bud.allTags.map(BudTags.key)
                if !carried.contains(where: { $0 == tag || $0.hasPrefix(tag + "/") }) { return false }
            case .linked(let service):
                if Self.service(of: bud) != service { return false }
            case .other:
                return false
            }
        }
        return true
    }

    /// The service the to-do's link points at, read as its row reads it: the first link in its
    /// body, else the item it was planted from.
    static func service(of bud: Bud) -> LinkedItem.Service? {
        let link = TodoText.firstURL(in: bud.body) ?? bud.from.flatMap(TodoText.firstURL)
        return link.flatMap(LinkParser.parse)?.service
    }

    /// Every to-do under the root that answers, in reading order.
    public func todos(in tree: Tree, now: Date, calendar: Calendar = .current) -> [Bud] {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return tree.walk(under: rootID).filter { matches($0, end: end) }
    }

    /// What the view lists: each area in the sidebar's order with the to-dos that answer in it,
    /// then those in no area. A to-do that sits inside another that answers is left to its row,
    /// whose count unfolds it.
    public func groups(in tree: Tree, now: Date, calendar: Calendar = .current) -> [ViewGroup] {
        Self.groups(of: todos(in: tree, now: now, calendar: calendar), in: tree)
    }

    /// The same groups from the to-dos `todos(in:)` found already, so a page that also counts
    /// them walks the tree once. `folders` is the store's `madeFolders`, as the sidebar's area
    /// rule takes it.
    public static func groups(of found: [Bud], in tree: Tree, folders: Set<UUID> = []) -> [ViewGroup] {
        let ids = Set(found.map(\.id))
        let parents = Dictionary(tree.buds.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        // The sidebar's areas; a to-do under a loose project or a loose note is in no area.
        let areas = SidebarItem.areas(in: tree, folders: folders)
        let open = Set(areas.map(\.id))
        var byArea: [UUID: [UUID]] = [:]
        var loose: [UUID] = []
        for bud in found {
            // Climb to the bud right under the root, stopping at a holder that answers too.
            var cursor = bud.parent, top: UUID?, held = false
            var seen: Set<UUID> = [bud.id]
            while cursor != rootID, let parent = parents[cursor], seen.insert(cursor).inserted {
                if ids.contains(cursor) {
                    held = true
                    break
                }
                top = cursor
                cursor = parent
            }
            if held { continue }
            if let area = cursor == rootID ? top : nil, open.contains(area) {
                byArea[area, default: []].append(bud.id)
            } else {
                loose.append(bud.id)
            }
        }
        var out: [ViewGroup] = areas.compactMap { area in
            byArea[area.id].map { ViewGroup(area: area, todos: $0) }
        }
        if !loose.isEmpty { out.append(ViewGroup(area: nil, todos: loose)) }
        return out
    }
}

/// One group of the To-dos view: an area, or none, and its to-dos in reading order.
public struct ViewGroup: Hashable, Sendable {
    public var area: AreaRow?
    public var todos: [UUID]

    /// The group's head: the area's emoji and name, or where the to-dos in no area sit.
    public var title: String { area?.shown ?? "In no area" }
}

/// A To-dos view the person named and kept: its name and its chips, and the day it was saved.
/// Each sits in the vault's `views` map under its own id, so every device offers the same.
public struct SavedView: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var filters: [ViewFilter]
    public var saved: Date

    public init(id: UUID = UUID(), name: String, filters: [ViewFilter], saved: Date) {
        self.id = id
        self.name = name
        self.filters = ViewFilter.normalized(filters)
        self.saved = saved
    }

    public var query: ViewQuery { ViewQuery(filters) }

    /// A name as it is kept: trimmed, nil when nothing is left.
    public static func clean(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The name a view shows when the vault holds none it can read.
    public static let untitled = "Untitled view"

    /// What Go anywhere writes beside the name: the chips past Open to-dos, which every view
    /// starts from, or "open" when that is all it asks.
    public var summary: String {
        let shown = filters.filter { $0 != .open }
        return shown.isEmpty ? ViewFilter.open.summary : shown.map(\.summary).joined(separator: " · ")
    }

    private struct Entry: Codable {
        var name: String
        var filters: [String]
        var saved: String?
    }

    /// The text the vault keeps for the view, as JSON with its keys sorted.
    public var text: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let entry = Entry(name: name, filters: filters.map(\.key), saved: Self.day.string(from: saved))
        return (try? encoder.encode(entry)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The views the vault's map holds, oldest first, two of one day by name. An entry whose key
    /// is not an id, or whose text is not an entry, is skipped.
    public static func read(_ stored: [String: String]) -> [SavedView] {
        let views = stored.compactMap { key, text -> SavedView? in
            guard let id = UUID(uuidString: key),
                  let entry = try? JSONDecoder().decode(Entry.self, from: Data(text.utf8)) else { return nil }
            let saved = entry.saved.flatMap(day.date(from:)) ?? Date(timeIntervalSince1970: 0)
            return SavedView(
                id: id, name: clean(entry.name) ?? untitled, filters: entry.filters.map(ViewFilter.init(key:)), saved: saved)
        }
        return sorted(views)
    }

    public static func sorted(_ views: [SavedView]) -> [SavedView] {
        views.sorted { a, b in
            if a.saved != b.saved { return a.saved < b.saved }
            let x = a.name.lowercased(), y = b.name.lowercased()
            return x != y ? x < y : a.id.uuidString < b.id.uuidString
        }
    }

    /// The day `now` falls on where the person is, as the moment the vault's day names: so a
    /// view saved late in the evening keeps that evening's day.
    public static func savedDay(of now: Date, calendar: Calendar = .current) -> Date {
        // The day read in the Gregorian calendar, where the person is: a Buddhist or Japanese
        // device calendar numbers its years apart from the day the vault keeps.
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let parts = local.dateComponents([.year, .month, .day], from: now)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        return utc.date(from: parts) ?? now
    }

    /// The day a view was saved, as the vault keeps it: "2026-11-12", in UTC so every device
    /// reads the same day back.
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

/// The head of a view's page: a small eyebrow, the name and, when there is one, a count or a
/// date under it.
public struct ViewHeadText: Equatable, Sendable {
    public let eyebrow: String
    public let title: String
    public let line: String?

    public init(eyebrow: String, title: String, line: String?) {
        self.eyebrow = eyebrow
        self.title = title
        self.line = line
    }
}

/// The words of Everything, the To-dos view and a saved view. A line under a title carries a
/// count or a date, or is absent.
public enum ViewText {
    public static let everything = ViewHeadText(eyebrow: "PLACE", title: "Everything", line: nil)

    /// "14 open to-dos" with Open to-dos alone asking for a state, "3 done" with Done alone,
    /// else "5 to-dos"; nothing for none.
    public static func todos(count: Int, filters: [ViewFilter]) -> ViewHeadText {
        ViewHeadText(eyebrow: "VIEW", title: "To-dos", line: line(count: count, filters: filters))
    }

    public static func saved(_ view: SavedView, calendar: Calendar = .current) -> ViewHeadText {
        ViewHeadText(eyebrow: "SAVED VIEW", title: view.name, line: "Saved " + savedDay(view.saved, calendar: calendar))
    }

    /// "12 Nov", the day as the vault keeps it.
    public static func savedDay(_ date: Date, calendar: Calendar = .current) -> String {
        var utc = calendar
        utc.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        return DayText.formatter(format: "d MMM", calendar: utc).string(from: date)
    }

    static func line(count: Int, filters: [ViewFilter]) -> String? {
        guard count > 0 else { return nil }
        let open = filters.contains(.open), done = filters.contains(.done)
        if open && !done { return count == 1 ? "1 open to-do" : "\(count) open to-dos" }
        if done && !open { return "\(count) done" }
        return count == 1 ? "1 to-do" : "\(count) to-dos"
    }

    /// The due chip on a saved view's row: "due 9 Dec".
    public static func due(_ date: Date, calendar: Calendar = .current) -> String {
        "due " + DayText.formatter(format: "d MMM", calendar: calendar).string(from: date)
    }

    public static let todosEmpty = "No to-dos match."
    public static let everythingEmpty = "No areas yet."
}
