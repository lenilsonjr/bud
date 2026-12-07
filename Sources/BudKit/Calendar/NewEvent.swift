import Foundation

/// What the new event sheet holds: a title, the calendar it goes to, and a slot in the hours.
/// Creating it writes one event to that calendar on its server. Pure, so a test reads it on any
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

    public init(name: String = "", calendar: String?, slot: HourSlot) {
        self.name = name
        self.calendar = calendar
        self.slot = slot
    }

    /// A fresh draft at a spot: the slot New to-do here would take there, an hour long, in the
    /// first of the calendars, the one last written to.
    public static func at(_ here: NewTodoHere, calendars: [SourceStore.EventCalendar], now: Date, calendar: Calendar) -> NewEventDraft {
        NewEventDraft(calendar: calendars.first?.id, slot: here.draft(now: now, calendar: calendar).slot)
    }

    /// The title as it is written.
    public var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Whether Create does anything: a draft needs a title and one of the calendars offered.
    public func canCreate(in calendars: [SourceStore.EventCalendar]) -> Bool {
        !title.isEmpty && calendars.contains { $0.id == calendar }
    }

    /// Keeps the calendar picked while it is still offered; otherwise picks the first.
    public mutating func keep(in calendars: [SourceStore.EventCalendar]) {
        if !calendars.contains(where: { $0.id == calendar }) { calendar = calendars.first?.id }
    }

    /// The event the draft writes: from the slot's start for its length.
    public func event(uid: String = UUID().uuidString, calendar: Calendar) -> CalDAV.Event {
        let start = slot.when(calendar: calendar)
        let end = calendar.date(byAdding: .minute, value: slot.length, to: start) ?? start.addingTimeInterval(Double(slot.length) * 60)
        return CalDAV.Event(uid: uid, title: title, start: start, end: end)
    }

    /// The toast when the server would not take it, with what the server answered.
    public static func failure(_ error: Error) -> String {
        switch error as? SourceError {
        case .status(let code): return "Couldn't create the event: the server answered \(code)"
        case .unauthorized: return "Couldn't create the event: the server refused the password"
        case .notHeld: return "This device no longer holds the account"
        default: return "Couldn't create the event: the server didn't answer"
        }
    }
}
