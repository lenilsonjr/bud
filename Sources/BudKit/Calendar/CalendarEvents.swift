import Foundation

/// An event from a connected calendar, as the calendar views draw it beside the buds: read
/// only, in a neutral tone, never a bud. Built from what the soil last read, so the views add
/// no request of their own; with no calendar connected, or none reachable, there are none.
public struct CalendarEvent: Hashable, Identifiable, Sendable {
    /// The account's id and the event's, so one event read by two accounts stays two.
    public let id: String
    public let title: String
    public let start: Date
    /// The end as the calendar has it; half an hour on when it has none.
    public let end: Date
    /// True when both ends are midnights in the calendar's zone: a day, or days, with no time.
    public let isAllDay: Bool

    /// What an event with no end takes.
    public static let defaultLength: TimeInterval = 30 * 60

    public init(id: String, title: String, start: Date, end: Date? = nil, calendar: Calendar = .current) {
        self.id = id
        self.title = title
        self.start = start
        let timed = CalendarDays.isTimed(start, calendar: calendar) || (end.map { CalendarDays.isTimed($0, calendar: calendar) } ?? false)
        isAllDay = !timed
        let fallback = timed ? start.addingTimeInterval(Self.defaultLength) : calendar.date(byAdding: .day, value: 1, to: start) ?? start
        self.end = end.flatMap { $0 > start ? $0 : nil } ?? fallback
    }

    /// The days it covers, as midnights: an all-day event's end is the midnight after its last day.
    public func days(calendar: Calendar = .current) -> ClosedRange<Date> {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end.addingTimeInterval(-1))
        return first...max(first, last)
    }

    /// True when it runs over more than one day: the all-day row draws it, as a bud that spans days.
    public func spansDays(calendar: Calendar = .current) -> Bool {
        let covered = days(calendar: calendar)
        return isAllDay || covered.lowerBound != covered.upperBound
    }

    /// The events the calendar accounts hold, earliest first. Cancelled ones and items with no
    /// start are left out; other kinds of account are not read. Each view keeps the ones on its
    /// own days.
    public static func list(in accounts: [SourceAccount], calendar: Calendar = .current) -> [CalendarEvent] {
        accounts.filter { $0.kind == .calendar }.flatMap { account in
            account.items.compactMap { item -> CalendarEvent? in
                guard !item.cancelled, let start = item.date else { return nil }
                return CalendarEvent(id: "\(account.id)/\(item.id)", title: item.title, start: start, end: item.end, calendar: calendar)
            }
        }.sorted { ($0.start, $0.title, $0.id) < ($1.start, $1.title, $1.id) }
    }
}
