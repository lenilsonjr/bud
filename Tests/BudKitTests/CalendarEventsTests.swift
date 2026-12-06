import XCTest
@testable import BudKit

/// An event's details: what the parser keeps from the calendar, the lines the popover draws, and
/// the day Move to tomorrow gives a block.
final class CalendarEventsTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, month: Int = 11) -> Date {
        utc.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// A calendar from the newsletter's world: a sync with a link, readers and an agenda, a call
    /// with no one else on it, and an alarm whose own lines are not the event's.
    private let fixture = """
    BEGIN:VCALENDAR\r
    VERSION:2.0\r
    BEGIN:VEVENT\r
    UID:issue-sync\r
    SUMMARY:Newsletter sync\r
    DTSTART:20261130T160000Z\r
    DTEND:20261130T170000Z\r
    URL:https://meet.example.com/newsletter-sync\r
    ORGANIZER;CN=Editor:mailto:editor@example.com\r
    ATTENDEE;CN=Editor;PARTSTAT=ACCEPTED:mailto:editor@example.com\r
    ATTENDEE;CN=Designer:mailto:designer@example.com\r
    ATTENDEE;CN=Printer:mailto:printer@example.org\r
    ATTENDEE;CN=First reader:mailto:reader@example.net\r
    DESCRIPTION:Agenda: the masthead\\, the first issue\\nand the sender.\r
    BEGIN:VALARM\r
    ACTION:EMAIL\r
    ATTENDEE:mailto:editor@example.com\r
    DESCRIPTION:Reminder\r
    END:VALARM\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:printer-call\r
    SUMMARY:Call the printer\r
    DTSTART:20261201T090000Z\r
    DURATION:PT30M\r
    LOCATION:https://call.example.org/printer\r
    END:VEVENT\r
    BEGIN:VEVENT\r
    UID:launch-day\r
    SUMMARY:Launch day\r
    DTSTART;VALUE=DATE:20261203\r
    END:VEVENT\r
    END:VCALENDAR\r

    """

    func testTheParserKeepsAnEventsLinkAttendeesAndDescription() throws {
        let events = ICS.events(in: fixture)
        XCTAssertEqual(events.map(\.uid), ["issue-sync", "printer-call", "launch-day"])
        let sync = events[0].item
        XCTAssertEqual(sync.url, URL(string: "https://meet.example.com/newsletter-sync"))
        XCTAssertEqual(sync.attendees, 4, "the alarm's attendee is not the event's")
        XCTAssertEqual(sync.notes, "Agenda: the masthead, the first issue\nand the sender.")
        let call = events[1].item
        XCTAssertEqual(call.url, URL(string: "https://call.example.org/printer"), "a location that is a link is the link")
        XCTAssertNil(call.attendees)
        XCTAssertNil(call.notes)
        XCTAssertNil(events[2].item.url)
    }

    func testTheEventsCarryTheirDetailsAndTheirCalendarsName() throws {
        let items = ICS.events(in: fixture).map(\.item)
        let account = SourceAccount(id: "work", kind: .calendar, name: "Work", items: items)
        let events = CalendarEvent.list(in: [account], calendar: utc)
        let sync = try XCTUnwrap(events.first { $0.title == "Newsletter sync" })
        XCTAssertEqual(sync.calendarName, "Work")
        XCTAssertEqual(sync.attendees, 4)
        XCTAssertEqual(sync.url?.host, "meet.example.com")
        XCTAssertEqual(sync.notes, "Agenda: the masthead, the first issue\nand the sender.")
    }

    func testThePopoverReadsWhereWhenTheLinkAndWhoIsInvited() throws {
        let items = ICS.events(in: fixture).map(\.item)
        let events = CalendarEvent.list(in: [SourceAccount(id: "work", kind: .calendar, name: "Work", items: items)], calendar: utc)
        let sync = EventDetails(try XCTUnwrap(events.first { $0.title == "Newsletter sync" }), calendar: utc)
        XCTAssertEqual(sync.source, "Work · from your calendar")
        XCTAssertEqual(sync.when, "Monday 30 November, 16:00–17:00")
        XCTAssertEqual(sync.link, "meet.example.com/newsletter-sync")
        XCTAssertEqual(sync.people, "You and 3 others")
        let call = EventDetails(try XCTUnwrap(events.first { $0.title == "Call the printer" }), calendar: utc)
        XCTAssertEqual(call.when, "Tuesday 1 December, 09:00–09:30")
        XCTAssertNil(call.people)
        XCTAssertNil(call.notes)
        let launch = EventDetails(CalendarEvent(id: "work/launch-day", title: "Launch day", start: date(3, month: 12), calendar: utc), calendar: utc)
        XCTAssertEqual(launch.when, "Thursday 3 December", "an all-day event is its day")
        XCTAssertEqual(EventDetails.people(2), "You and 1 other")
        XCTAssertNil(EventDetails.people(1))
    }

    func testOpenInCalendarOpensTheSystemCalendarAtTheStart() {
        let event = CalendarEvent(id: "work/issue-sync", title: "Newsletter sync", start: date(30, 16), calendar: utc)
        XCTAssertEqual(
            EventDetails.calendarURL(for: event)?.absoluteString, "calshow:\(Int(date(30, 16).timeIntervalSinceReferenceDate))")
    }

    func testMoveToTomorrowKeepsTheTimeAndTheBlocksEnd() {
        let moved = DateKey.tomorrow(when: date(30, 10), due: date(30, 11), calendar: utc)
        XCTAssertEqual(moved.when, date(1, 10, month: 12), "the same time, a day on")
        XCTAssertEqual(moved.due, date(1, 11, month: 12), "a due that ends the block goes with it")
        let deadline = DateKey.tomorrow(when: date(30, 10, 15), due: date(4, month: 12), calendar: utc)
        XCTAssertEqual(deadline.when, date(1, 10, 15, month: 12))
        XCTAssertEqual(deadline.due, date(4, month: 12), "a deadline on another day stays")
        XCTAssertNil(DateKey.tomorrow(when: date(30, 10), due: nil, calendar: utc).due)
    }
}
