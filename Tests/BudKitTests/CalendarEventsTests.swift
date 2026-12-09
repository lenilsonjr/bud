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

    // MARK: calendar colours

    /// Two events on 30 November, one from a calendar coloured `#FF5733FF`, one from a calendar
    /// with no colour, and an all-day one from the coloured calendar.
    private func colouredAccount() -> SourceAccount {
        let readers = URL(string: "https://cal.example.org/calendars/sam/readers/")!
        let desk = URL(string: "https://cal.example.org/calendars/sam/desk/")!
        let items = [
            SourceItem(id: "review", title: "Issue review", date: date(30, 10), end: date(30, 11), calendarURL: readers, calendar: "Readers", color: "#FF5733FF"),
            SourceItem(id: "proof", title: "Proof the issue", date: date(30, 14), end: date(30, 15), calendarURL: desk, calendar: "Desk"),
            SourceItem(id: "launch", title: "Launch week", date: date(30), end: date(2, month: 12), calendarURL: readers, calendar: "Readers", color: "#FF5733FF"),
        ]
        return SourceAccount(id: "work", kind: .calendar, name: "Work", items: items)
    }

    func testAnEventCarriesItsCalendarsColourAndWhichCalendarItIs() throws {
        let events = CalendarEvent.list(in: [colouredAccount()], calendar: utc)
        let review = try XCTUnwrap(events.first { $0.title == "Issue review" })
        XCTAssertEqual(review.color, "#FF5733FF")
        XCTAssertEqual(review.calendarID, "work#https://cal.example.org/calendars/sam/readers/")
        XCTAssertEqual(review.calendarName, "Readers", "the calendar's name, as the event sheet offers it")
        let proof = try XCTUnwrap(events.first { $0.title == "Proof the issue" })
        XCTAssertNil(proof.color, "a calendar with no colour draws as before")
        XCTAssertNil(CalendarTint.of(proof.color))

        let day = CalendarDays.day(containing: date(30), now: date(30, 8), entries: [], state: CalendarState(), events: events, calendar: utc)
        XCTAssertEqual(day.blocks.first { $0.title == "Issue review" }?.color, "#FF5733FF")
        XCTAssertNil(try XCTUnwrap(day.blocks.first { $0.title == "Proof the issue" }).color)
        XCTAssertEqual(day.bars.first { $0.title == "Launch week" }?.color, "#FF5733FF")
        let month = MonthGrid(month: CalendarMonth(containing: date(30), now: date(30, 8), calendar: utc), entries: [], state: CalendarState(), events: events)
        let cell = try XCTUnwrap(month.month.cell(of: date(30)))
        XCTAssertEqual(month.events(row: cell.row, column: cell.column).map(\.color), ["#FF5733FF", "#FF5733FF", nil])
    }

    func testATintIsASoftFillAnInkThatReadsOnItAndTheColourItself() throws {
        let tint = try XCTUnwrap(CalendarTint(hex: "#FF5733FF"))
        let solid = try XCTUnwrap(Swatch(hex: "#FF5733"))
        XCTAssertEqual(CalendarTint.of("#FF5733FF"), tint, "worked out once, the same after")
        XCTAssertLessThan(tint.fill.light.alpha, 0.2, "the fill is soft, as a thread's is")
        XCTAssertLessThan(tint.fill.dark.alpha, 0.2)
        XCTAssertEqual(tint.fill.light.red, solid.red)
        for (ink, fill, surface) in [(tint.ink.light, tint.fill.light, Palette.surface.light), (tint.ink.dark, tint.fill.dark, Palette.surface.dark)] {
            XCTAssertGreaterThanOrEqual(ink.contrast(against: fill.over(surface)), 4.5, "the ink reads on its fill")
            XCTAssertEqual(ink.alpha, 1)
        }
        XCTAssertGreaterThan(tint.ink.dark.luminance, tint.ink.light.luminance, "darker in light, lighter in dark")
        // A colour that reads already is its own ink.
        let navy = try XCTUnwrap(CalendarTint(hex: "#1B2A6B"))
        XCTAssertEqual(navy.ink.light, Swatch(hex: "#1B2A6B"))
        // A navy calendar's dot is lightened on the dark sidebar, a pale one darkened on the light.
        XCTAssertGreaterThanOrEqual(navy.ink.dark.contrast(against: Palette.sidebar.dark), 3)
        let pale = try XCTUnwrap(CalendarTint(hex: "#F4F1C9"))
        XCTAssertGreaterThanOrEqual(pale.ink.light.contrast(against: Palette.sidebar.light), 3)
        for bad in [nil, "", "FF5733", "#FF57", "red"] {
            XCTAssertNil(CalendarTint(hex: bad), bad ?? "nil")
        }
    }

    func testAHiddenCalendarLeavesTheCalendarViewsButNotTheDayPage() throws {
        let events = CalendarEvent.list(in: [colouredAccount()], calendar: utc)
        let readers = "work#https://cal.example.org/calendars/sam/readers/"
        var state = CalendarState()
        XCTAssertTrue(state.shows(calendar: readers))
        state.toggle(calendar: readers)
        XCTAssertFalse(state.shows(calendar: readers))
        let shown = CalendarEvent.shown(events, hiding: state.hiddenCalendars)
        XCTAssertEqual(shown.map(\.title), ["Proof the issue"])
        XCTAssertEqual(CalendarEvent.shown(events, hiding: []), events)
        let unknown = CalendarEvent(id: "work/x", title: "Unfiled", start: date(30, 9), calendar: utc)
        XCTAssertEqual(CalendarEvent.shown([unknown], hiding: [readers]).count, 1, "an event of no known calendar always shows")

        // The month, the week and the day draw what is shown.
        let month = MonthGrid(month: CalendarMonth(containing: date(30), now: date(30, 8), calendar: utc), entries: [], state: state, events: shown)
        XCTAssertFalse(month.events.contains { $0.title == "Issue review" })
        let week = CalendarDays.week(containing: date(30), now: date(30, 8), entries: [], state: state, events: shown, calendar: utc)
        XCTAssertEqual(week.blocks.map(\.title), ["Proof the issue"])
        XCTAssertTrue(week.bars.isEmpty)
        // The day page's column and the rail read every event, with the switches as they start.
        let column = CalendarDays.day(containing: date(30), now: date(30, 8), entries: [], state: CalendarState(), events: events, calendar: utc)
        XCTAssertEqual(Set(column.blocks.map(\.title)), ["Issue review", "Proof the issue"])

        state.toggle(calendar: readers)
        XCTAssertTrue(state.hiddenCalendars.isEmpty)
    }

    func testHiddenCalendarsAreKeptAndAnOlderSaveLoadsWithNone() throws {
        let older = try JSONDecoder().decode(CalendarState.self, from: Data(#"{"range":"Month","hiddenThreads":[]}"#.utf8))
        XCTAssertTrue(older.hiddenCalendars.isEmpty)
        var state = CalendarState()
        state.toggle(calendar: "work#https://cal.example.org/calendars/sam/readers/")
        let again = try JSONDecoder().decode(CalendarState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(again.hiddenCalendars, ["work#https://cal.example.org/calendars/sam/readers/"])
    }
}
