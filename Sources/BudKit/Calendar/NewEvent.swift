import Foundation

/// What the event sheet holds: a title, the calendar it goes to, a slot in the hours or a run of
/// whole days, a place and notes. Creating it writes one event to that calendar on its server;
/// opened on an event Bud read, saving writes over that event. Pure, so a test reads it on any
/// platform.
public struct NewEventDraft: Equatable, Sendable {
    /// The menu item's name.
    public static let menuTitle = "New event here"
    /// The lengths the sheet offers, in minutes.
    public static let lengths = [15, 30, 45, 60, 90, 120, 180, 240]

    public var name: String
    /// The calendar it goes to, by its id; nil when there is none to write to.
    public var calendar: String?
    public var slot: HourSlot
    /// Whole days with no time: from the slot's day through `lastDay`.
    public var allDay = false
    /// The last day of an all-day event, a midnight at or after the slot's day.
    public var lastDay: Date
    public var location = ""
    public var notes = ""

    public init(name: String = "", calendar: String?, slot: HourSlot) {
        self.name = name
        self.calendar = calendar
        self.slot = slot
        lastDay = slot.day
    }

    /// A draft that holds an event Bud read, to change it: its title, its calendar, its slot, or
    /// its days when it is all day, its place and notes. An all-day event opens on nine in the
    /// morning for an hour should it gain a time.
    public init(editing event: CalendarEvent, calendar: Calendar) {
        let day = calendar.startOfDay(for: event.start)
        let length = Int((event.end.timeIntervalSince(event.start) / 60).rounded())
        self.init(
            name: event.title,
            calendar: event.calendar.map { SourceStore.EventCalendar.id(account: event.account, url: $0) },
            slot: event.isAllDay
                ? HourSlot(day: day, start: 9 * 60, length: HourSlot.defaultLength)
                : HourSlot(day: day, start: CalendarDays.minutes(of: event.start, calendar: calendar), length: max(HourSlot.step, length)))
        allDay = event.isAllDay
        lastDay = event.days(calendar: calendar).upperBound
        location = event.location ?? ""
        notes = event.notes ?? ""
    }

    /// A fresh draft at a spot: the slot New to-do here would take there, the spot's length or
    /// an hour, in the first of the calendars, the one last written to. A spot that spans days
    /// is all day, from its day through its last.
    public static func at(_ here: NewTodoHere, calendars: [SourceStore.EventCalendar], now: Date, calendar: Calendar) -> NewEventDraft {
        var draft = NewEventDraft(calendar: calendars.first?.id, slot: here.draft(now: now, calendar: calendar).slot)
        if let last = here.lastDay {
            draft.allDay = true
            draft.setDay(here.day, calendar: calendar)
            draft.lastDay = max(draft.slot.day, calendar.startOfDay(for: last))
        }
        return draft
    }

    /// The title as it is written.
    public var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Whether Create does anything: a draft needs a title and one of the calendars offered.
    public func canCreate(in calendars: [SourceStore.EventCalendar]) -> Bool {
        !title.isEmpty && calendars.contains { $0.id == calendar }
    }

    /// Whether Save does anything on an event being changed: it needs a title.
    public var canSave: Bool { !title.isEmpty }

    /// Keeps the calendar picked while it is still offered; otherwise picks the first.
    public mutating func keep(in calendars: [SourceStore.EventCalendar]) {
        if !calendars.contains(where: { $0.id == calendar }) { calendar = calendars.first?.id }
    }

    /// Moves the first day, and the last with it when it would fall before.
    public mutating func setDay(_ day: Date, calendar: Calendar) {
        slot.day = calendar.startOfDay(for: day)
        if lastDay < slot.day { lastDay = slot.day }
    }

    /// The starts the sheet offers: every quarter hour, and the draft's own when it falls between.
    public var starts: [Int] {
        let quarters = Array(stride(from: 0, to: 24 * 60, by: HourSlot.step))
        return quarters.contains(slot.start) ? quarters : (quarters + [slot.start]).sorted()
    }

    /// The lengths the sheet offers, with the draft's own among them.
    public var offeredLengths: [Int] {
        Self.lengths.contains(slot.length) ? Self.lengths : (Self.lengths + [slot.length]).sorted()
    }

    /// The event the draft writes: from the slot's start for its length, or over its whole days
    /// to the midnight after the last; a place or notes left blank are none.
    public func event(uid: String = UUID().uuidString, calendar: Calendar) -> CalDAV.Event {
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let start: Date, end: Date
        if allDay {
            start = calendar.startOfDay(for: slot.day)
            let last = max(start, calendar.startOfDay(for: lastDay))
            end = calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400)
        } else {
            start = slot.when(calendar: calendar)
            end = calendar.date(byAdding: .minute, value: slot.length, to: start) ?? start.addingTimeInterval(Double(slot.length) * 60)
        }
        return CalDAV.Event(
            uid: uid, title: title, start: start, end: end, allDay: allDay, location: place.isEmpty ? nil : place,
            notes: text.isEmpty ? nil : text)
    }

    /// The toast when the server would not take it, with what the server answered: `verb` says
    /// what was asked, "create", "change", "delete". A change or delete refused because the event
    /// changed or went elsewhere says it was read again; what Bud refused itself says why.
    public static func failure(_ error: Error, verb: String = "create") -> String {
        switch error as? SourceError {
        case .status(let code) where [404, 410, 412].contains(code) && (verb == "change" || verb == "delete"):
            return "The event changed elsewhere and was read again"
        case .status(let code): return "Couldn't \(verb) the event: the server answered \(code)"
        case .unauthorized: return "Couldn't \(verb) the event: the server refused the password"
        case .notHeld: return "This device no longer holds the account"
        case .unreadable("repeat"): return "This event repeats and changes in Calendar for now"
        case .unreadable("resource"), .unreadable("event"): return "The event is no longer on this device's calendars"
        default: return "Couldn't \(verb) the event: the server didn't answer"
        }
    }
}

/// What the toasts say after an event changes, each with Undo.
public enum EventEditText {
    public static func changed(_ title: String) -> String { "Changed \u{201C}\(title)\u{201D}" }
    public static func deleted(_ title: String) -> String { "Deleted \u{201C}\(title)\u{201D}" }
    public static func duplicated(_ title: String) -> String { "Duplicated \u{201C}\(title)\u{201D}" }
}

extension CalDAV.Event {
    /// The event as Bud would write it again: its uid, title, ends, whether it is all day, its
    /// place and notes. A copy takes a new uid.
    public init(_ event: CalendarEvent, uid: String? = nil) {
        self.init(
            uid: uid ?? event.uid, title: event.title, start: event.start, end: event.end, allDay: event.isAllDay,
            location: event.location, notes: event.notes)
    }
}
