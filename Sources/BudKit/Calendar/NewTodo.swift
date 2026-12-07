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

    /// Where a day's slot starts when the clock does not set it.
    public static let firstStart = 9 * 60

    /// A fresh draft on `day`, for an hour: today at the first quarter hour strictly after
    /// `now`, or tomorrow at 09:00 when that is past 23:45; another day at 09:00.
    public static func on(_ day: Date, now: Date, calendar: Calendar) -> NewTodoDraft {
        let midnight = calendar.startOfDay(for: day)
        var slot = HourSlot(day: midnight, start: firstStart, length: HourSlot.defaultLength)
        if midnight == calendar.startOfDay(for: now) {
            let parts = calendar.dateComponents([.hour, .minute], from: now)
            let next = ((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) / HourSlot.step * HourSlot.step + HourSlot.step
            if next < 24 * 60 {
                slot.start = next
            } else {
                slot.day = calendar.date(byAdding: .day, value: 1, to: midnight) ?? midnight
            }
        }
        return NewTodoDraft(slot: slot)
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
        case 0: return "Into the Inbox"
        default: return "\(picked.count) linked inside"
        }
    }

    /// The slot as the sheet's head reads it: "Today 14:00 · 1h", "Wed 2 Dec 09:30 · 45m".
    public func slotLine(now: Date, calendar: Calendar) -> String {
        let day = calendar.isDate(slot.day, inSameDayAs: now) ? "Today" : DayText.short(slot.day, calendar: calendar)
        return "\(day) \(CalendarDays.time(slot.start)) · \(TodoText.length(slot.length))"
    }

    /// The picked to-dos the tree still has, in the order picked: the sheet's Picked section,
    /// shown whatever the search.
    public func pickedTodos(in tree: Tree) -> [Bud] {
        picked.compactMap { tree.bud($0) }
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

/// A spot on the calendar that offers "New to-do here": a day, and the minute it starts when
/// the spot sits in the hours. A spot that holds a block shows the block's own menu instead.
public struct NewTodoHere: Equatable, Sendable {
    /// The menu item's name.
    public static let title = "New to-do here"

    /// Midnight at the start of the day, in the calendar's zone.
    public let day: Date
    /// Minutes from midnight for a spot in the hours; nil for a day cell with no hours.
    public let start: Int?

    public init(day: Date, start: Int? = nil) {
        self.day = day
        self.start = start
    }

    /// The draft the sheet opens with: an hour from the spot's start, snapped and kept inside
    /// the day as a drop is; a day cell with no hours reads as New to-do does on that day.
    public func draft(now: Date, calendar: Calendar) -> NewTodoDraft {
        guard let start else { return .on(day, now: now, calendar: calendar) }
        return NewTodoDraft(slot: .drop(on: day, at: start, length: HourSlot.defaultLength, calendar: calendar))
    }

    /// One quarter hour's place down hours that run from `firstHour` to `lastHour`: the start it
    /// gives, and its top and bottom as shares of the hours drawn. Each reaches half a quarter
    /// either side of its start, so the one under the pointer is the quarter a drop there would
    /// snap to.
    public struct Cell: Hashable, Sendable {
        public let start: Int
        public let top: Double
        public let bottom: Double
    }

    /// The quarter hours from `firstHour` to `lastHour`, the last line's included where the
    /// day still has one after it.
    public static func cells(firstHour: Int, lastHour: Int) -> [Cell] {
        let low = firstHour * 60, high = lastHour * 60
        guard high > low else { return [] }
        let span = Double(high - low)
        let half = Double(HourSlot.step) / 2
        return stride(from: low, through: min(high, 24 * 60 - HourSlot.step), by: HourSlot.step).compactMap { start in
            let top = max(Double(low), Double(start) - half), bottom = min(Double(high), Double(start) + half)
            guard bottom > top else { return nil }
            return Cell(start: start, top: (top - Double(low)) / span, bottom: (bottom - Double(low)) / span)
        }
    }
}
