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
        let items = (try? await cal.window(of: home, span: DateInterval(start: now, duration: 14 * 86_400))) ?? []
        return SourceAccount(id: "cal-1", kind: .calendar, name: "Home calendar", items: items.filter { !$0.cancelled }, calendars: 1)
    }

    func testEventsReadTheirEndFromDtendOrDuration() {
        let events = ICS.events(in: report)
        XCTAssertEqual(events.first { $0.uid == "standup" }?.end, at(3, 10))
        XCTAssertEqual(events.first { $0.uid == "review" }?.end, at(3, 14, 30))
        XCTAssertEqual(ICS.duration("PT1H30M")?.seconds, 5_400)
        XCTAssertEqual(ICS.duration("P1DT2H").map { [Double($0.days), $0.seconds] }, [1, 7_200])
        XCTAssertEqual(ICS.duration("P1W")?.days, 7)
        XCTAssertNil(ICS.duration("1H"))
    }

    /// Lisbon leaves summer time on Sunday 25 October 2026: a day from Saturday 09:00 is 25 hours,
    /// and ends Sunday 09:00 on the clock, not 08:00.
    func testADurationInDaysKeepsTheClockAcrossASummerTimeChange() throws {
        let text = "BEGIN:VEVENT\nUID:fair\nSUMMARY:Book fair\nDTSTART;TZID=Europe/Lisbon:20261024T090000\nDURATION:P1D\nEND:VEVENT\n"
        let event = try XCTUnwrap(ICS.events(in: text).first)
        var lisbon = Calendar(identifier: .gregorian)
        lisbon.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon"))
        let start = try XCTUnwrap(event.start), end = try XCTUnwrap(event.end)
        XCTAssertEqual(end.timeIntervalSince(start), 25 * 3_600)
        XCTAssertEqual(lisbon.dateComponents([.day, .hour], from: end), DateComponents(day: 25, hour: 9))
    }

    func testTheDayShowsEventsBesideTimedBuds() async throws {
        let account = await account([(report, 207)])
        let events = CalendarEvent.list(in: [account], calendar: calendar)
        XCTAssertEqual(events.map(\.title), ["Writers standup", "Launch review", "Print run"])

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
            events: CalendarEvent.list(in: [account], calendar: calendar),
            calendar: calendar
        )
        let print = try XCTUnwrap(week.bars.first { $0.event == "cal-1/print" })
        // Wednesday and Thursday: DTEND is the midnight after the last day.
        XCTAssertEqual([print.from, print.to], [2, 3])
        XCTAssertNotEqual(print.id, week.bars.first { $0.event == nil }?.id)

        let month = CalendarMonth(containing: now, now: now, calendar: calendar)
        let events = CalendarEvent.list(in: [account], calendar: calendar)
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
        for accounts in [[], [down]] {
            let events = CalendarEvent.list(in: accounts, calendar: calendar)
            XCTAssertTrue(events.isEmpty)
            let day = CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), events: events, calendar: calendar)
            XCTAssertEqual(day, alone)
            XCTAssertTrue(day.blocks.contains { $0.title == "Pick a name" })
        }
        // Only calendar accounts give events.
        let mail = SourceAccount(id: "mail-1", kind: .mail, items: [SourceItem(id: "M1", title: "Hello", date: now)])
        XCTAssertTrue(CalendarEvent.list(in: [mail], calendar: calendar).isEmpty)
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

    func testAPassedDueIsLateEvenWithATimedWhen() throws {
        var tree = world()
        let name = tree.walk(under: rootID).first { $0.text == "Pick a name" }!
        tree.setWhen(name.id, at(3, 8))
        tree.setDue(name.id, at(3, 9))
        let day = CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), calendar: calendar)
        let block = try XCTUnwrap(day.blocks.first { $0.title == "Pick a name" })
        XCTAssertEqual([block.start, block.end], [8 * 60, 9 * 60])
        XCTAssertTrue(block.isLate)

        // Over days in the month: the piece holding the passed due day is late.
        tree.setWhen(name.id, at(1))
        tree.setDue(name.id, at(2))
        let grid = MonthGrid(month: CalendarMonth(containing: now, now: now, calendar: calendar), entries: entries(tree), state: CalendarState())
        XCTAssertEqual(grid.bars.filter { $0.title == "Pick a name" }.map(\.isLate), [false, true])
    }

    func testATimedEventOverDaysIsABarAndStretchesNoHours() throws {
        let late = CalendarEvent(id: "cal/late", title: "Night print", start: at(3, 22), end: at(4, 2), calendar: calendar)
        let short = CalendarEvent(id: "cal/short", title: "Proof check", start: at(3, 23, 30), end: at(4), calendar: calendar)
        let week = CalendarDays.week(containing: now, now: now, entries: [], state: CalendarState(), events: [late, short], calendar: calendar)
        let bar = try XCTUnwrap(week.bars.first { $0.event == "cal/late" })
        XCTAssertEqual([bar.from, bar.to], [1, 2])
        XCTAssertFalse(week.blocks.contains { $0.event == "cal/late" })
        // Ending at midnight, it stays one day's block and ends at 24:00.
        let block = try XCTUnwrap(week.blocks.first { $0.event == "cal/short" })
        XCTAssertEqual([block.start, block.end], [23 * 60 + 30, 24 * 60])
        XCTAssertEqual(block.time, "23:30–00:00")
    }

    func testAMonthCellListsBudsBeforeEventsAndCountsTheRest() throws {
        var tree = world()
        let address = tree.walk(under: rootID).first { $0.text == "Verify the address" }!
        tree.setDue(address.id, at(3))
        let only = entries(tree).filter { $0.id == address.id }
        let events = (0..<3).map { CalendarEvent(id: "cal/\($0)", title: "Meeting \($0)", start: at(3, 9 + $0), calendar: calendar) }
        let month = CalendarMonth(containing: now, now: now, calendar: calendar)
        let grid = MonthGrid(month: month, entries: only, state: CalendarState(), events: events)
        let cell = try XCTUnwrap(month.cell(of: at(3)))
        let roomy = grid.contents(row: cell.row, column: cell.column, fitting: 3)
        XCTAssertEqual([roomy.items.count, roomy.events.count, roomy.more], [1, 3, 0])
        let tight = grid.contents(row: cell.row, column: cell.column, fitting: 2)
        XCTAssertEqual(tight.items.map(\.title), ["Verify the address"])
        XCTAssertEqual(tight.events.map(\.title), ["Meeting 0"])
        XCTAssertEqual(tight.more, 2)
        let none = grid.contents(row: cell.row, column: cell.column, fitting: 0)
        XCTAssertEqual([none.items.count, none.events.count, none.more], [0, 0, 4])
    }

    func testTheDayColumnGrowsFromEightToEightToHoldItsBlocks() async throws {
        let account = await account([(report, 207)])
        var tree = world()
        let address = tree.walk(under: rootID).first { $0.text == "Verify the address" }!
        tree.setWhen(address.id, at(3, 7))
        tree.setLength(address.id, 90)
        let events = CalendarEvent.list(in: [account], calendar: calendar)
        let column = DayColumn(CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), events: events, calendar: calendar))
        XCTAssertEqual(column.hours.first, "07", "07:00 opens the column an hour early")
        XCTAssertEqual(column.hours.last, "20")
        XCTAssertEqual(column.entries.map(\.block.title), ["Verify the address", "Writers standup", "A walk before the first meeting", "Launch review", "Pick a name"])
        // 07:00 for an hour and a half shows whole.
        XCTAssertEqual(column.entries.first?.start, 7 * 60)
        XCTAssertEqual(column.entries.filter(\.isEvent).count, 2)
        XCTAssertEqual(column.now, 10 * 60)
        XCTAssertEqual(column.position(ofMinutes: 7 * 60), 0)
        XCTAssertEqual(column.position(ofMinutes: 20 * 60), 1)
        let plain = DayColumn(CalendarDays.day(containing: now, now: now, entries: [], state: CalendarState(), calendar: calendar))
        XCTAssertEqual([plain.firstHour, plain.lastHour], [8, 20], "A plain day keeps to eight to eight")
        XCTAssertEqual(plain.position(ofMinutes: 14 * 60), 0.5)
        tree.setWhen(address.id, at(3, 20, 30))
        tree.setLength(address.id, 60)
        let late = DayColumn(CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), events: events, calendar: calendar))
        XCTAssertEqual([late.firstHour, late.lastHour], [8, 22], "20:30 for an hour runs the column to 22")
        XCTAssertEqual(late.entries.first { $0.block.title == "Verify the address" }?.end, 21 * 60 + 30)
    }

    func testAScheduledToDoThatEndsWithOpenToDosInsideStaysOpen() throws {
        var tree = world()
        let pick = tree.walk(under: rootID).first { $0.text == "Pick a name" }!
        let review = tree.walk(under: rootID).first { $0.text == "Review the onboarding flow" }!
        var draft = NewTodoDraft(name: "Planning hour", slot: HourSlot(day: at(3), start: 8 * 60, length: 60))
        draft.picked = [pick.id, review.id]
        let hour = try XCTUnwrap(tree.plant(draft, created: now, calendar: calendar))
        tree.toggle(review.id)
        // Ten o'clock: the hour ended at nine with one to-do inside still open.
        let plan = CalendarDays.day(containing: now, now: now, entries: entries(tree), state: CalendarState(), calendar: calendar)
        let block = try XCTUnwrap(plan.blocks.first { $0.entry == hour.id })
        XCTAssertEqual([block.start, block.end], [8 * 60, 9 * 60])
        XCTAssertFalse(block.isDone)
        XCTAssertFalse(block.isLate, "A passed when is not late")
        XCTAssertEqual(tree.bud(hour.id)?.state, .open, "Nothing closes it")
        XCTAssertEqual(tree.progress(of: hour.id), ProgressRecord(done: 1, total: 2))
        XCTAssertEqual(tree.bud(pick.id)?.parent, pick.parent, "The linked to-dos stay in their areas")
    }

    func testTheInboxIsAThreadOnceItHoldsAToDoWithADay() throws {
        var tree = world()
        let roots = tree.children(of: rootID).count
        XCTAssertFalse(CalendarThread.list(in: tree).contains { $0.id == inboxID })
        let hour = try XCTUnwrap(tree.plant(NewTodoDraft(name: "Planning hour", slot: HourSlot(day: at(3), start: 8 * 60, length: 60)), calendar: calendar))
        let threads = CalendarThread.list(in: tree)
        XCTAssertEqual(threads.last, CalendarThread(id: inboxID, title: "Inbox", tone: .at(roots)), "Last, in the tone next in turn")
        let entry = try XCTUnwrap(entries(tree).first { $0.id == hour.id })
        XCTAssertEqual([entry.thread], [inboxID])
        XCTAssertEqual(entry.tone, ThreadTone.at(roots))
        var state = CalendarState()
        state.toggle(thread: inboxID)
        let plan = CalendarDays.day(containing: now, now: now, entries: entries(tree), state: state, calendar: calendar)
        XCTAssertFalse(plan.blocks.contains { $0.entry == hour.id }, "Hidden with its thread")
    }
}
