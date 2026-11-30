import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BudKit

/// The calendar with the connected calendars' events beside the buds: events read through a
/// stubbed CalDAV server, the buds without them, and what is late.
final class CalendarTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_GB")
        c.firstWeekday = 2
        return c
    }

    /// Tuesday 3 November 2026, 10:00.
    private var now: Date { Tree.stillNow }
    private let server = URL(string: "https://cal.example.org/")!
    private let home = URL(string: "https://cal.example.org/calendars/sam/home/")!

    private func at(_ d: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: hour, minute: minute))!
    }

    /// The seed world with the name picked Tuesday 3 at 14:00 for an hour, and the sender
    /// address with no dates.
    private func world() -> Tree {
        var tree = Tree.seed(now: now)
        let name = tree.walk(under: rootID).first { $0.text == "Pick a name" }!
        tree.setWhen(name.id, at(3, 14))
        tree.setDue(name.id, nil)
        tree.setLength(name.id, 60)
        let address = tree.walk(under: rootID).first { $0.text == "Verify the address" }!
        tree.setWhen(address.id, nil)
        tree.setDue(address.id, nil)
        return tree
    }

    private func entries(_ tree: Tree) -> [CalendarEntry] { CalendarEntry.all(in: tree, calendar: calendar) }

    /// One calendar's window as a CalDAV server answers it: a standup Tuesday 09:30 to 10:00, a
    /// launch review 13:30 for an hour by DURATION, a print run across Wednesday and Thursday,
    /// and a cancelled call.
    private let report = """
    <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:propstat><d:prop><c:calendar-data>BEGIN:VCALENDAR
    BEGIN:VEVENT
    UID:standup
    SUMMARY:Writers standup
    DTSTART:20261103T093000Z
    DTEND:20261103T100000Z
    END:VEVENT
    BEGIN:VEVENT
    UID:review
    SUMMARY:Launch review
    DTSTART:20261103T133000Z
    DURATION:PT1H
    END:VEVENT
    BEGIN:VEVENT
    UID:print
    SUMMARY:Print run
    DTSTART;VALUE=DATE:20261104
    DTEND;VALUE=DATE:20261106
    END:VEVENT
    BEGIN:VEVENT
    UID:call
    SUMMARY:Sponsor call
    STATUS:CANCELLED
    DTSTART:20261103T110000Z
    END:VEVENT
    END:VCALENDAR</c:calendar-data></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>
    """

    /// The account as the soil holds it after a read of the stubbed server, cancelled items left
    /// out as the soil leaves them.
    private func account(_ replies: [(String, Int)]) async -> SourceAccount {
        let cal = CalDAV(server: server, user: "sam", password: "app-pass", http: ScriptedHTTP(replies))
        let items = (try? await cal.window(of: home, now: now)) ?? []
        return SourceAccount(id: "cal-1", kind: .calendar, name: "Home calendar", items: items.filter { !$0.cancelled }, calendars: 1)
    }

    func testEventsReadTheirEndFromDtendOrDuration() {
        let events = ICS.events(in: report)
        XCTAssertEqual(events.first { $0.uid == "standup" }?.end, at(3, 10))
        XCTAssertEqual(events.first { $0.uid == "review" }?.end, at(3, 14, 30))
        XCTAssertEqual(ICS.seconds("PT1H30M"), 5_400)
        XCTAssertEqual(ICS.seconds("P1DT2H"), 93_600)
        XCTAssertNil(ICS.seconds("1H"))
    }

    func testTheDayShowsEventsBesideTimedBuds() async throws {
        let account = await account([(report, 207)])
        let range = CalendarDays.range(from: now, days: 1, calendar: calendar)
        let events = CalendarEvent.list(in: [account], overlapping: range, calendar: calendar)
        XCTAssertEqual(events.map(\.title), ["Writers standup", "Launch review"])

        let day = CalendarDays.day(containing: now, now: now, entries: entries(world()), state: CalendarState(), events: events, calendar: calendar)
        let standup = try XCTUnwrap(day.blocks.first { $0.title == "Writers standup" })
        XCTAssertEqual(standup.event, "cal-1/standup")
        XCTAssertEqual([standup.start, standup.end], [9 * 60 + 30, 10 * 60])
        XCTAssertEqual(standup.time, "09:30–10:00")
        // The name's block runs its length, and shares the hour with the review it overlaps.
        let name = try XCTUnwrap(day.blocks.first { $0.title == "Pick a name" })
        XCTAssertNil(name.event)
        XCTAssertEqual([name.start, name.end], [14 * 60, 15 * 60])
        XCTAssertEqual(name.time, "14:00–15:00")
        let review = try XCTUnwrap(day.blocks.first { $0.title == "Launch review" })
        XCTAssertEqual([review.lanes, name.lanes], [2, 2])
        XCTAssertNotEqual(review.lane, name.lane)
        XCTAssertFalse(day.blocks.contains { $0.title == "Sponsor call" })
    }

    func testTheWeekAndMonthShowAllDayEventsAcrossTheirDays() async throws {
        let account = await account([(report, 207)])
        let week = CalendarDays.week(
            containing: now, now: now, entries: entries(world()), state: CalendarState(),
            events: CalendarEvent.list(in: [account], overlapping: CalendarDays.range(from: at(2), days: 7, calendar: calendar), calendar: calendar),
            calendar: calendar
        )
        let print = try XCTUnwrap(week.bars.first { $0.event == "cal-1/print" })
        // Wednesday and Thursday: DTEND is the midnight after the last day.
        XCTAssertEqual([print.from, print.to], [2, 3])
        XCTAssertNotEqual(print.id, week.bars.first { $0.event == nil }?.id)

        let month = CalendarMonth(containing: now, now: now, calendar: calendar)
        let events = CalendarEvent.list(in: [account], overlapping: month.gridStart..<month.gridEnd, calendar: calendar)
        let grid = MonthGrid(month: month, entries: entries(world()), state: CalendarState(), events: events)
        let tuesday = try XCTUnwrap(month.cell(of: at(3)))
        XCTAssertEqual(grid.events(row: tuesday.row, column: tuesday.column).map(\.time), ["09:30", "13:30"])
        let wednesday = try XCTUnwrap(month.cell(of: at(4)))
        let thursday = try XCTUnwrap(month.cell(of: at(5)))
        XCTAssertEqual(grid.events(row: wednesday.row, column: wednesday.column).map(\.title), ["Print run"])
        XCTAssertEqual(grid.events(row: thursday.row, column: thursday.column).map(\.title), ["Print run"])
        XCTAssertNil(grid.events(row: thursday.row, column: thursday.column).first?.time)
    }

    func testWithNoCalendarOrAnUnreachableOneTheBudsStillShow() async {
        let tree = world()
        let alone = CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), calendar: calendar)
        // Unreachable: the stub answers 500, the read throws, and the account holds nothing.
        let down = await account([("", 500)])
        XCTAssertTrue(down.items.isEmpty)
        let range = CalendarDays.range(from: now, days: 1, calendar: calendar)
        for accounts in [[], [down]] {
            let events = CalendarEvent.list(in: accounts, overlapping: range, calendar: calendar)
            XCTAssertTrue(events.isEmpty)
            let day = CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), events: events, calendar: calendar)
            XCTAssertEqual(day, alone)
            XCTAssertTrue(day.blocks.contains { $0.title == "Pick a name" })
        }
        // Only calendar accounts give events.
        let mail = SourceAccount(id: "mail-1", kind: .mail, items: [SourceItem(id: "M1", title: "Hello", date: now)])
        XCTAssertTrue(CalendarEvent.list(in: [mail], overlapping: range, calendar: calendar).isEmpty)
    }

    func testOnlyAPassedDueIsLateNeverAPassedWhen() throws {
        var tree = world()
        let address = tree.walk(under: rootID).first { $0.text == "Verify the address" }!
        let name = tree.walk(under: rootID).first { $0.text == "Pick a name" }!
        // Scheduled this morning at 08:00, an hour before now: passed, and not late.
        tree.setWhen(name.id, at(3, 8))
        // Due at 09:00 today, an hour before now: late.
        tree.setDue(address.id, at(3, 9))
        let day = CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), calendar: calendar)
        XCTAssertFalse(try XCTUnwrap(day.blocks.first { $0.title == "Pick a name" }).isLate)
        XCTAssertTrue(try XCTUnwrap(day.blocks.first { $0.title == "Verify the address" }).isLate)

        // A due day before today is late in the all-day row and the month; a scheduled one is not.
        tree.setDue(address.id, at(2))
        tree.setWhen(name.id, at(2))
        tree.setLength(name.id, nil)
        let week = CalendarDays.week(containing: now, now: now, entries: entries(tree), state: CalendarState(), calendar: calendar)
        XCTAssertTrue(try XCTUnwrap(week.bars.first { $0.title == "Verify the address" }).isLate)
        XCTAssertFalse(try XCTUnwrap(week.bars.first { $0.title == "Pick a name" }).isLate)
        let month = CalendarMonth(containing: now, now: now, calendar: calendar)
        let grid = MonthGrid(month: month, entries: entries(tree), state: CalendarState())
        XCTAssertTrue(try XCTUnwrap(grid.items.first { $0.title == "Verify the address" }).isLate)
        XCTAssertFalse(try XCTUnwrap(grid.items.first { $0.title == "Pick a name" }).isLate)

        // Done, it is not late.
        tree.toggle(address.id)
        let done = try XCTUnwrap(entries(tree).first { $0.id == address.id })
        XCTAssertTrue(done.isDone)
        XCTAssertFalse(done.isLate(now: now, calendar: calendar))
    }

    func testTheDayColumnKeepsToEightToEight() async throws {
        let account = await account([(report, 207)])
        var tree = world()
        let address = tree.walk(under: rootID).first { $0.text == "Verify the address" }!
        tree.setWhen(address.id, at(3, 7))
        tree.setLength(address.id, 90)
        let events = CalendarEvent.list(in: [account], overlapping: CalendarDays.range(from: now, days: 1, calendar: calendar), calendar: calendar)
        let column = DayColumn(CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), events: events, calendar: calendar))
        XCTAssertEqual(DayColumn.hours.first, "08")
        XCTAssertEqual(DayColumn.hours.last, "20")
        XCTAssertEqual(column.entries.map(\.block.title), ["Verify the address", "Writers standup", "A walk before the first meeting", "Launch review", "Pick a name"])
        // 07:00 for an hour and a half shows from 08:00.
        XCTAssertEqual(column.entries.first?.start, 8 * 60)
        XCTAssertEqual(column.entries.filter(\.isEvent).count, 2)
        XCTAssertEqual(column.now, 10 * 60)
        XCTAssertEqual(DayColumn.position(ofMinutes: 14 * 60), 0.5)
    }
}
