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
    ATTENDEE;CN=Second reader;PARTSTAT=DECLINED:mailto:second@example.net\r
    ATTENDEE;CN=Studio;CUTYPE=ROOM:mailto:studio@example.com\r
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
    LOCATION:https://call.example.org/printer Room 2\\, passcode 4410\r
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
        let sync = events[0].item(me: "Editor@example.com")
        XCTAssertEqual(sync.link, URL(string: "https://meet.example.com/newsletter-sync"))
        XCTAssertNil(sync.url, "a planted bud's own link stays the calendar's")
        XCTAssertEqual(sync.attendees, 4, "the alarm's attendee, a room and one who declined are not counted")
        XCTAssertEqual(sync.invitesYou, true)
        XCTAssertEqual(events[0].item(me: "sam").invitesYou, false, "a user name that is no address is not found")
        XCTAssertEqual(sync.notes, "Agenda: the masthead, the first issue\nand the sender.")
        let call = events[1].item
        XCTAssertEqual(call.link, URL(string: "https://call.example.org/printer"), "the room and passcode stay out of the link")
        XCTAssertNil(call.attendees)
        XCTAssertNil(call.notes)
        XCTAssertNil(events[2].item.link)
    }

    func testEscapesAreReadInOnePass() {
        XCTAssertEqual(ICS.unescape(#"C:\\new\, then\nnext"#, keepingLines: true), "C:\\new, then\nnext")
        XCTAssertEqual(ICS.unescape(#"one\Ntwo"#), "one two")
        XCTAssertNil(ICS.webAddress("Room 2"))
        XCTAssertNil(ICS.webAddress("https:// nowhere"))
    }

    func testTheEventsCarryTheirDetailsAndTheirCalendarsName() throws {
        let items = ICS.events(in: fixture).map { $0.item(me: "editor@example.com") }
        let account = SourceAccount(id: "work", kind: .calendar, name: "Work", items: items)
        let events = CalendarEvent.list(in: [account], calendar: utc)
        let sync = try XCTUnwrap(events.first { $0.title == "Newsletter sync" })
        XCTAssertEqual(sync.calendarName, "Work")
        XCTAssertEqual(sync.attendees, 4)
        XCTAssertEqual(sync.url?.host, "meet.example.com")
        XCTAssertEqual(sync.notes, "Agenda: the masthead, the first issue\nand the sender.")
    }

    func testThePopoverReadsWhereWhenTheLinkAndWhoIsInvited() throws {
        let items = ICS.events(in: fixture).map { $0.item(me: "editor@example.com") }
        let events = CalendarEvent.list(in: [SourceAccount(id: "work", kind: .calendar, name: "Work", items: items)], calendar: utc)
        let sync = EventDetails(try XCTUnwrap(events.first { $0.title == "Newsletter sync" }), calendar: utc)
        XCTAssertEqual(sync.source, "Work")
        XCTAssertEqual(sync.when, "Monday 30 November, 16:00–17:00")
        XCTAssertEqual(sync.link, "meet.example.com/newsletter-sync")
        XCTAssertEqual(sync.people, "You and 3 others")
        let call = EventDetails(try XCTUnwrap(events.first { $0.title == "Call the printer" }), calendar: utc)
        XCTAssertEqual(call.when, "Tuesday 1 December, 09:00–09:30")
        XCTAssertNil(call.people)
        XCTAssertNil(call.notes)
        let launch = EventDetails(CalendarEvent(id: "work/launch-day", title: "Launch day", start: date(3, month: 12), calendar: utc), calendar: utc)
        XCTAssertEqual(launch.when, "Thursday 3 December", "an all-day event is its day")
        XCTAssertEqual(EventDetails.people(2, includingYou: true), "You and 1 other")
        XCTAssertNil(EventDetails.people(1, includingYou: true))
        XCTAssertEqual(EventDetails.people(4, includingYou: false), "4 people", "a reader it cannot find is not assumed")
        XCTAssertEqual(EventDetails.people(1, includingYou: false), "1 person")
    }

    func testOpenInCalendarOpensTheSystemCalendarAtTheStart() {
        let event = CalendarEvent(id: "work/issue-sync", title: "Newsletter sync", start: date(30, 16), calendar: utc)
        XCTAssertEqual(
            EventDetails.calendarURL(for: event)?.absoluteString, "calshow:\(Int(date(30, 16).timeIntervalSinceReferenceDate))")
    }

    func testABlocksEndIsATimedDueOnItsDay() {
        let block = Bud(text: "Proof the issue", state: .open, order: 0, when: date(30, 10), due: date(30, 11))
        XCTAssertEqual(block.blockEnd(calendar: utc), date(30, 11))
        let deadline = Bud(text: "Send the issue", state: .open, order: 0, when: date(30, 10), due: date(4, month: 12))
        XCTAssertNil(deadline.blockEnd(calendar: utc), "a due on another day is a deadline")
        let dayDue = Bud(text: "Verify the address", state: .open, order: 0, when: date(30, 10), due: date(30))
        XCTAssertNil(dayDue.blockEnd(calendar: utc), "a due with no time ends no block")
    }

    func testTheListCarriesWhatAChangeNeedsAndTheCalendarsName() {
        let resource = URL(string: "https://cal.example.org/calendars/sam/home/proof.ics")!
        let home = URL(string: "https://cal.example.org/calendars/sam/home/")!
        let items = [
            SourceItem(
                id: "proof", title: "Proof read", date: date(10, 9), end: date(10, 10), resource: resource, etag: "\"e-1\"",
                location: "Studio", calendarURL: home, calendar: "Home"),
            SourceItem(id: "standup/1", title: "Standup", date: date(11, 9), repeats: true, calendarURL: home, calendar: ""),
        ]
        let account = SourceAccount(id: "acc", kind: .calendar, name: "Fastmail", items: items)
        let events = CalendarEvent.list(in: [account], calendar: utc)
        XCTAssertEqual(events.map(\.calendarName), ["Home", "Fastmail"], "the calendar's name, or the account's when it has none")
        XCTAssertEqual(events.map(\.account), ["acc", "acc"])
        XCTAssertEqual(events.map(\.calendar), [home, home])
        XCTAssertEqual(events.map(\.resource), [resource, nil])
        XCTAssertEqual(events.map(\.etag), ["\"e-1\"", nil])
        XCTAssertEqual(events.map(\.repeats), [false, true])
        XCTAssertEqual(events.map(\.location), ["Studio", nil])
        XCTAssertEqual(events.map(\.uid), ["proof", "standup/1"])
        XCTAssertEqual(EventDetails(events[0], calendar: utc).location, "Studio")
    }

    func testAPlaceThatIsOnlyTheLinkIsNotShownTwice() {
        let link = URL(string: "https://meet.example.com/sync")!
        let linked = CalendarEvent(id: "a/1", title: "Sync", start: date(10, 9), calendar: utc, url: link, location: "https://meet.example.com/sync")
        XCTAssertNil(EventDetails(linked, calendar: utc).location)
        let room = CalendarEvent(id: "a/2", title: "Sync", start: date(10, 9), calendar: utc, url: link, location: "https://meet.example.com/sync Room 2")
        XCTAssertEqual(EventDetails(room, calendar: utc).location, "https://meet.example.com/sync Room 2", "a room after the link is a place")
        let blank = CalendarEvent(id: "a/3", title: "Sync", start: date(10, 9), calendar: utc, location: " ")
        XCTAssertNil(EventDetails(blank, calendar: utc).location)
    }

    func testTwoAccountsCalendarsOfOneNameAreToldApartAsTheSheetOffersThem() {
        let home = URL(string: "https://cal.example.org/calendars/sam/home/")!
        func account(_ id: String, _ name: String, pick: String) -> SourceAccount {
            SourceAccount(id: id, kind: .calendar, name: name, items: [
                SourceItem(id: "e-\(id)", title: "Print run", date: date(10, 9), calendarURL: home, calendar: pick),
            ])
        }
        let one = CalendarEvent.list(in: [account("a", "Fastmail", pick: "Home")], calendar: utc)
        XCTAssertEqual(one.map(\.calendarName), ["Home"], "one account: the calendar's name alone")
        let two = CalendarEvent.list(in: [account("a", "Fastmail", pick: "Home"), account("b", "iCloud", pick: "Home")], calendar: utc)
        XCTAssertEqual(two.map(\.calendarName), ["Home · Fastmail", "Home · iCloud"])
        let unnamed = CalendarEvent.list(in: [account("a", "Fastmail", pick: ""), account("b", "iCloud", pick: "Home")], calendar: utc)
        XCTAssertEqual(unnamed.map(\.calendarName), ["Fastmail", "Home · iCloud"], "a calendar with no name takes its account's")
        var locked = account("b", "iCloud", pick: "Home")
        locked.locked = true
        let elsewhere = CalendarEvent.list(in: [account("a", "Fastmail", pick: "Home"), locked], calendar: utc)
        XCTAssertEqual(elsewhere.first?.calendarName, "Home", "an account read on another device does not count")
    }
}
