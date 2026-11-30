import Foundation

/// What the new to-do sheet holds: a name, a slot in the hours, and the open to-dos picked to
/// link inside it. Creating it plants one to-do in the Inbox, scheduled for the slot, holding a
/// link to each picked to-do; the picked ones stay in their areas. Pure, so a test reads it on
/// any platform.
public struct NewTodoDraft: Equatable, Sendable {
    public var name: String
    public var slot: HourSlot
    /// The search over the open to-dos, `#tag` and plain words.
    public var query: String
    /// The to-dos to link inside, in the order picked.
    public var picked: [UUID]

    public init(name: String = "", slot: HourSlot, query: String = "", picked: [UUID] = []) {
        self.name = name
        self.slot = slot
        self.query = query
        self.picked = picked
    }

    /// A fresh draft on `day`: at the next quarter hour after `now` when the day is today, at
    /// 09:00 on another day, for an hour.
    public static func on(_ day: Date, now: Date, calendar: Calendar) -> NewTodoDraft {
        let midnight = calendar.startOfDay(for: day)
        var start = 9 * 60
        if midnight == calendar.startOfDay(for: now) {
            let parts = calendar.dateComponents([.hour, .minute], from: now)
            let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            start = min(24 * 60 - HourSlot.step, (minutes + HourSlot.step - 1) / HourSlot.step * HourSlot.step)
        }
        return NewTodoDraft(slot: HourSlot(day: midnight, start: start, length: HourSlot.defaultLength))
    }

    /// The name as it is planted.
    public var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Whether Create does anything: a draft needs a name.
    public var canCreate: Bool { !title.isEmpty }

    /// Picks a to-do, or puts it back when it is picked.
    public mutating func toggle(_ id: UUID) {
        if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else { picked.append(id) }
    }

    /// The line beside Create: what it makes.
    public var summary: String {
        switch picked.count {
        case 0: return "One to-do in the Inbox."
        case 1: return "One to-do with 1 linked inside. It stays in its own area."
        default: return "One to-do with \(picked.count) linked inside. Each stays in its own area."
        }
    }

    /// The slot as the sheet's head reads it: "Today 14:00 · 1h", "Wed 2 Dec 09:30 · 45m".
    public func slotLine(now: Date, calendar: Calendar) -> String {
        let day = calendar.isDate(slot.day, inSameDayAs: now) ? "Today" : DayText.short(slot.day, calendar: calendar)
        return "\(day) \(CalendarDays.time(slot.start)) · \(Self.length(slot.length))"
    }

    /// "1h", "45m", "1h 30m".
    public static func length(_ minutes: Int) -> String {
        let (h, m) = (minutes / 60, minutes % 60)
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}

/// The search over every open to-do: `#tag` keeps the to-dos that carry the tag, plain words
/// keep the ones whose title holds them, in any case. Every part must match.
public struct TodoSearch: Equatable, Sendable {
    /// The tags asked for, by their keys.
    public let tags: [String]
    /// The words asked for, folded.
    public let words: [String]

    public init(_ query: String) {
        var tags: [String] = []
        var words: [String] = []
        for part in query.split(whereSeparator: \.isWhitespace) {
            if part.hasPrefix("#") {
                if part.count > 1 { tags.append(BudTags.key(String(part.dropFirst()))) }
            } else {
                words.append(Self.fold(String(part)))
            }
        }
        self.tags = tags
        self.words = words
    }

    public var isEmpty: Bool { tags.isEmpty && words.isEmpty }

    /// Whether an open to-do matches; a note or a closed to-do never does.
    public func matches(_ bud: Bud) -> Bool {
        guard bud.state == .open else { return false }
        let carried = Set(bud.allTags.map(BudTags.key))
        let title = Self.fold(bud.text)
        return tags.allSatisfy(carried.contains) && words.allSatisfy(title.contains)
    }

    /// The open to-dos that match, in the areas and then the Inbox, in tree order. `excluding`
    /// keeps a to-do out, the one being made.
    public func results(in tree: Tree, excluding: Set<UUID> = []) -> [Bud] {
        (tree.walk(under: rootID) + tree.walk(under: inboxID)).filter { !excluding.contains($0.id) && matches($0) }
    }

    /// "6 open, in 4 areas", the count beside the search.
    public static func countLine(_ results: [Bud], in lookup: TodoLookup) -> String {
        let areas = Set(results.compactMap { lookup.area(of: $0.id)?.id }).count
        let open = "\(results.count) open"
        return areas == 0 ? open : "\(open), in \(areas) \(areas == 1 ? "area" : "areas")"
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

extension Tree {
    /// Plants a draft: an open to-do at the end of the Inbox, its `when` at the slot's start and
    /// its length the slot's, holding a link to each picked to-do. The picked to-dos are not
    /// moved or changed. Nil for a draft with no name.
    @discardableResult
    public mutating func plant(_ draft: NewTodoDraft, id: UUID = UUID(), created: Date = Date(), calendar: Calendar) -> Bud? {
        guard draft.canCreate else { return nil }
        let bud = add(draft.title, todo: true, under: inboxID, id: id, created: created)
        setWhen(id, draft.slot.when(calendar: calendar))
        setLength(id, draft.slot.length)
        for target in draft.picked { linkTodo(id, to: target) }
        return self.bud(id) ?? bud
    }
}
