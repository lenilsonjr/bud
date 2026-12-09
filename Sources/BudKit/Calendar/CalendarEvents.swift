import Foundation

/// An event from a connected calendar, as the calendar views draw it beside the buds: in its
/// calendar's colour, or a neutral tone when it has none, never a bud. Built from what the soil
/// last read, so the views add no request of their own; with no calendar connected, or none
/// reachable, there are none. It carries what a change needs: the account and calendar it came
/// from, its object and that object's etag.
public struct CalendarEvent: Hashable, Identifiable, Sendable {
    /// The account's id and the event's, so one event read by two accounts stays two.
    public let id: String
    public let title: String
    public internal(set) var start: Date
    /// The end as the calendar has it; half an hour on when it has none.
    public internal(set) var end: Date
    /// True when both ends are midnights in the calendar's zone: a day, or days, with no time.
    public let isAllDay: Bool
    /// The name of the calendar it came from, or of the account that read it when the calendar
    /// has none, with the account's after it when several accounts read calendars: "Work",
    /// "Home calendar", "Home · Fastmail".
    public var calendarName: String = ""
    /// Its link: a meeting to join, or its page.
    public var url: URL?
    /// How many people it invites who have not declined; nil for none.
    public var attendees: Int?
    /// Whether the account's own address is among them.
    public var invitesYou: Bool

    /// Its description.
    public var notes: String?
    /// The account that read it, by id.
    public var account: String
    /// The calendar of that account it came from.
    public var calendar: URL?
    /// The calendar object that holds it, and that object's etag as it was read.
    public var resource: URL?
    public var etag: String?
    /// It repeats, or is one occurrence of a repeat.
    public var repeats: Bool
    /// Its place, as text.
    public var location: String?

    /// Its uid in the calendar: the id without the account's.
    public var uid: String {
        id.hasPrefix("\(account)/") ? String(id.dropFirst(account.count + 1)) : id
    }

    /// Its calendar's colour as the server gives it, "#RRGGBBAA" or "#RRGGBB"; nil draws it in
    /// the neutral tone.
    public var color: String?

    /// The calendar it came from, as `SourceStore.EventCalendar.id` names it, which its switch in
    /// the Calendars list hides by; nil when it is not known.
    public var calendarID: String? {
        calendar.map { SourceStore.EventCalendar.id(account: account, url: $0) }
    }

    /// The events a hidden calendar's switch leaves out of the calendar views. The day page's
    /// column and the rail show every event, whatever the switches.
    public static func shown(_ events: [CalendarEvent], hiding hidden: Set<String>) -> [CalendarEvent] {
        guard !hidden.isEmpty else { return events }
        return events.filter { event in event.calendarID.map { !hidden.contains($0) } ?? true }
    }

    /// What an event with no end takes.
    public static let defaultLength: TimeInterval = 30 * 60

    public init(
        id: String, title: String, start: Date, end: Date? = nil, calendar: Calendar = .current, calendarName: String = "",
        url: URL? = nil, attendees: Int? = nil, invitesYou: Bool = false, notes: String? = nil, account: String = "",
        calendarURL: URL? = nil, resource: URL? = nil, etag: String? = nil, repeats: Bool = false, location: String? = nil,
        color: String? = nil
    ) {
        self.account = account
        self.calendar = calendarURL
        self.resource = resource
        self.etag = etag
        self.repeats = repeats
        self.location = location
        self.id = id
        self.title = title
        self.calendarName = calendarName
        self.url = url
        self.attendees = attendees
        self.invitesYou = invitesYou
        self.notes = notes
        self.color = color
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

    /// A calendar's name as the event sheet offers it: its own, or its account's when it has
    /// none, with the account's after it when more than one account reads calendars.
    static func name(of pick: String?, in account: SourceAccount, accounts: Int) -> String {
        guard let pick, !pick.isEmpty else { return account.name }
        return accounts > 1 ? "\(pick) · \(account.name)" : pick
    }

    /// The events the calendar accounts hold over the span they were read, earliest first.
    /// Cancelled ones and items with no start are left out; other kinds of account are not read.
    /// Each view keeps the ones on its own days.
    public static func list(in accounts: [SourceAccount], calendar: Calendar = .current) -> [CalendarEvent] {
        let calendars = accounts.filter { $0.kind == .calendar }
        // The accounts this device reads, as the event sheet counts them.
        let readable = calendars.filter { !$0.locked }.count
        return calendars.flatMap { account in
            (account.events ?? account.items).compactMap { item -> CalendarEvent? in
                guard !item.cancelled, let start = item.date else { return nil }
                return CalendarEvent(
                    id: "\(account.id)/\(item.id)", title: item.title, start: start, end: item.end, calendar: calendar,
                    calendarName: name(of: item.calendar, in: account, accounts: readable), url: item.link,
                    attendees: item.attendees, invitesYou: item.invitesYou ?? false, notes: item.notes, account: account.id,
                    calendarURL: item.calendarURL, resource: item.resource, etag: item.etag, repeats: item.repeats,
                    location: item.location, color: item.color)
            }
        }.sorted { ($0.start, $0.title, $0.id) < ($1.start, $1.title, $1.id) }
    }
}

/// The lines of an event's details, the popover a click on its block opens: where it comes from,
/// when it is, its place, its link, who is invited and its description.
public struct EventDetails: Hashable, Sendable {
    /// The calendar's name, "Work"; "Calendar" when it has none.
    public let source: String
    public let title: String
    /// "Monday 30 November, 16:00–17:00"; an all-day event its day, or its first and last.
    public let when: String
    public let url: URL?
    /// The link as it reads, its host and path: "meet.example.com/sync". Nil with no link.
    public var link: String? { url.map(Self.shown) }
    /// "You and 3 others" when the reader is among those invited, "4 people" when the reader
    /// cannot be told apart; nil when it invites no one but the reader.
    public let people: String?
    public let notes: String?
    /// Its place, unless the place is only its link.
    public let location: String?

    public init(_ event: CalendarEvent, calendar: Calendar = .current) {
        source = event.calendarName.isEmpty ? "Calendar" : event.calendarName
        title = event.title
        when = Self.when(event, calendar: calendar)
        url = event.url
        people = event.attendees.flatMap { Self.people($0, includingYou: event.invitesYou) }
        notes = event.notes
        location = Self.place(event)
    }

    /// The place as the details show it: none when it is empty or is the address the link opens.
    static func place(_ event: CalendarEvent) -> String? {
        guard let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines), !location.isEmpty else { return nil }
        if let url = event.url, location == url.absoluteString || ICS.webAddress(location) == url && !location.contains(" ") { return nil }
        return location
    }

    static func when(_ event: CalendarEvent, calendar: Calendar) -> String {
        let day = DayText.formatter(format: "EEEE d MMMM", calendar: calendar)
        let covered = event.days(calendar: calendar)
        if event.isAllDay {
            if covered.lowerBound == covered.upperBound { return day.string(from: event.start) }
            return "\(day.string(from: covered.lowerBound)) to \(day.string(from: covered.upperBound))"
        }
        let from = CalendarDays.time(CalendarDays.minutes(of: event.start, calendar: calendar))
        let to = CalendarDays.time(CalendarDays.minutes(of: event.end, calendar: calendar))
        if covered.lowerBound != covered.upperBound {
            return "\(day.string(from: event.start)), \(from) to \(day.string(from: event.end)), \(to)"
        }
        return "\(day.string(from: event.start)), \(from)–\(to)"
    }

    /// The host and the path, without the scheme or a closing slash.
    static func shown(_ url: URL) -> String {
        let path = url.path == "/" ? "" : url.path
        return (url.host ?? url.absoluteString) + path
    }

    static func people(_ count: Int, includingYou: Bool) -> String? {
        guard includingYou else {
            return count > 0 ? "\(count) \(count == 1 ? "person" : "people")" : nil
        }
        let others = count - 1
        guard others > 0 else { return nil }
        return "You and \(others) \(others == 1 ? "other" : "others")"
    }

    /// What Open in Calendar opens on iPhone and iPad: the system calendar at the event's
    /// start. The system takes no event by a CalDAV uid, so it opens on the moment instead.
    public static func calendarURL(for event: CalendarEvent) -> URL? {
        URL(string: "calshow:\(Int(event.start.timeIntervalSinceReferenceDate))")
    }
}
