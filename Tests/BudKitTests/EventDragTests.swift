import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BudKit

/// An event's block, row or bar dragged: the ends the move gives.
final class EventDragTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    /// "Issue 12 review", 10:00 to 11:00 on Tuesday 10 November.
    private var review: CalendarEvent {
        CalendarEvent(id: "home/review", title: "Issue 12 review", start: at(10, 10), end: at(10, 11), calendar: utc, account: "home")
    }

    private func week(_ events: [CalendarEvent]) -> CalendarDays {
        CalendarDays.week(containing: at(10, 0), now: at(9, 8), entries: [], state: CalendarState(), events: events, calendar: utc)
    }

    private func block(of event: String, in plan: CalendarDays) -> CalendarDays.Block? {
        plan.blocks.first { $0.event == event }
    }

    // MARK: The hours

    func testDraggingTheBodyDownHalfAnHourMovesBothEndsAndKeepsTheLength() throws {
        let plan = week([review])
        let block = try XCTUnwrap(block(of: review.id, in: plan))
        func moved(_ x: CGFloat, _ y: CGFloat) -> EventEnds? {
            plan.ends(moving: review, from: block, by: CGSize(width: x, height: y), columnWidth: 100, perMinute: 1)
        }
        XCTAssertEqual(moved(0, 30), EventEnds(start: at(10, 10, 30), end: at(10, 11, 30)))
        XCTAssertEqual(moved(104, 34), EventEnds(start: at(11, 10, 30), end: at(11, 11, 30)), "a column across is a day on, by the quarter")
        XCTAssertEqual(moved(-900, 0), EventEnds(start: at(8, 10), end: at(8, 11)), "kept inside the days shown, from Sunday")
        XCTAssertEqual(moved(0, 30)?.slot(calendar: utc), HourSlot(day: at(10, 0), start: 10 * 60 + 30, length: 60), "drawn there while in hand")
    }

    func testTheDayColumnMovesAnEventByTheSameMinutes() throws {
        let column = DayColumn(CalendarDays.day(containing: at(10, 0), now: at(9, 8), entries: [], state: CalendarState(), events: [review], hours: DayHours(starts: 8, ends: 20), calendar: utc))
        XCTAssertEqual(column.ends(moving: review, by: 30), EventEnds(start: at(10, 10, 30), end: at(10, 11, 30)))
        XCTAssertEqual(column.ends(moving: review, by: -600), EventEnds(start: at(10, 8), end: at(10, 9)), "kept inside the hours drawn")
        XCTAssertEqual(column.ends(moving: review, by: 6), review.ends)
    }

    func testAnEventOffTheQuarterKeepsItsMinutesAndStaysPutWhenLetGoWhereItWas() throws {
        let late = CalendarEvent(id: "home/late", title: "Sponsor call", start: at(10, 10, 7), end: at(10, 10, 52), calendar: utc)
        let plan = week([late])
        let block = try XCTUnwrap(block(of: late.id, in: plan))
        func moved(_ x: CGFloat, _ y: CGFloat) -> EventEnds? {
            plan.ends(moving: late, from: block, by: CGSize(width: x, height: y), columnWidth: 100, perMinute: 1)
        }
        XCTAssertEqual(moved(30, 5), late.ends, "a nudge under half a column and half a quarter is no move")
        XCTAssertEqual(moved(0, 60), EventEnds(start: at(10, 11, 7), end: at(10, 11, 52)))
    }

    func testPullingTheEdgeMovesTheEndOnly() {
        XCTAssertEqual(review.ends(stretching: 30, calendar: utc), EventEnds(start: at(10, 10), end: at(10, 11, 30)))
        XCTAssertEqual(review.ends(stretching: 26, calendar: utc), EventEnds(start: at(10, 10), end: at(10, 11, 30)), "snapped to the quarter")
        XCTAssertEqual(review.ends(stretching: -300, calendar: utc), EventEnds(start: at(10, 10), end: at(10, 10, 15)), "never under a quarter")
        XCTAssertEqual(review.ends(stretching: 5, calendar: utc), review.ends, "a pull under half a quarter is no change")
        XCTAssertEqual(review.ends(stretching: 24 * 60, calendar: utc), EventEnds(start: at(10, 10), end: at(10, 23, 45)), "kept within its day")
    }

    func testAnEventFromMidnightPulledToTheBottomStaysTimed() {
        let early = CalendarEvent(id: "home/early", title: "Print run", start: at(10, 0), end: at(10, 1), calendar: utc)
        XCTAssertFalse(early.isAllDay)
        let ends = early.ends(stretching: 24 * 60, calendar: utc)
        XCTAssertEqual(ends, EventEnds(start: at(10, 0), end: at(10, 23, 45)), "a quarter before the next midnight")
        let read = CalendarEvent(id: early.id, title: early.title, start: ends.start, end: ends.end, calendar: utc)
        XCTAssertFalse(read.isAllDay, "read back as timed, not all day")
        let late = CalendarEvent(id: "home/late", title: "Night edit", start: at(10, 23, 50), end: at(11, 0, 5), calendar: utc)
        XCTAssertEqual(late.ends(stretching: -30, calendar: utc).end, at(11, 0, 5), "never under a quarter after a late start")
    }

    func testAnAllDayBarStopsAtTheWeeksEdge() throws {
        let print = CalendarEvent(id: "home/print", title: "Print days", start: at(10, 0), end: at(12, 0), calendar: utc)
        let plan = week([print])
        let bar = try XCTUnwrap(plan.bars.first { $0.event == print.id })
        XCTAssertEqual(bar.from, 2, "Tuesday, from Sunday")
        XCTAssertEqual(plan.days(shifting: bar, by: 210, columnWidth: 100), 2)
        XCTAssertEqual(plan.days(shifting: bar, by: 40, columnWidth: 100), 0, "under half a column is no move")
        XCTAssertEqual(plan.days(shifting: bar, by: 2_000, columnWidth: 100), 4, "its first day lands on Saturday at the most")
        XCTAssertEqual(plan.days(shifting: bar, by: -2_000, columnWidth: 100), -2, "and on Sunday at the least")
        XCTAssertEqual(plan.days(shifting: bar, by: 300, columnWidth: 0), 0)
    }

    // MARK: The month and the all-day bars

    func testAMonthRowMovesByWholeDaysATimedOneKeepingItsTime() throws {
        let month = CalendarMonth(containing: at(10, 0), now: at(9, 8), calendar: utc)
        let allDay = CalendarEvent(id: "home/print", title: "Print day", start: at(10, 0), end: at(12, 0), calendar: utc)
        let grid = MonthGrid(month: month, entries: [], state: CalendarState(), events: [review, allDay])
        let drag = EventDrag(event: review.id, from: at(10, 0), over: at(13, 0))
        XCTAssertEqual(drag.days(calendar: utc), 3)
        XCTAssertEqual(grid.landing(drag), at(13, 0))
        let moved = grid.moving(drag)
        XCTAssertEqual(moved.events.first { $0.id == review.id }?.ends, EventEnds(start: at(13, 10), end: at(13, 11)))
        let cell = try XCTUnwrap(month.cell(of: at(13, 0)))
        XCTAssertEqual(moved.events(row: cell.row, column: cell.column).first?.time, "10:00")
        XCTAssertEqual(allDay.ends(shiftedByDays: 2, calendar: utc), EventEnds(start: at(12, 0), end: at(14, 0)), "both ends of an all-day one")
        // Picked up on its second day and let go a day on: one day on.
        let second = EventDrag(event: allDay.id, from: at(11, 0), over: at(12, 0))
        XCTAssertEqual(grid.moving(second).events.first { $0.id == allDay.id }?.ends, EventEnds(start: at(11, 0), end: at(13, 0)))
        XCTAssertEqual(grid.moving(EventDrag(event: review.id, from: at(10, 0))), grid, "off the grid nothing moves")
    }

    func testAMovedEventKeepsItsCalendarsColourWhereItWouldLand() throws {
        let month = CalendarMonth(containing: at(10, 0), now: at(9, 8), calendar: utc)
        let review = CalendarEvent(id: "home/review", title: "Issue review", start: at(10, 10), end: at(10, 11), calendar: utc, color: "#FF5733FF")
        let grid = MonthGrid(month: month, entries: [], state: CalendarState(), events: [review])
        let moved = grid.moving(EventDrag(event: review.id, from: at(10, 0), over: at(12, 0)))
        let cell = try XCTUnwrap(month.cell(of: at(12, 0)))
        XCTAssertEqual(grid.eventLanding(review.id, in: moved, row: cell.row, column: cell.column).map(\.color), ["#FF5733FF"])
    }

    func testAMovedEventLandsInEveryCellItWouldCoverEvenOnesItCoversAlready() throws {
        let month = CalendarMonth(containing: at(10, 0), now: at(9, 8), calendar: utc)
        // Two days and a bit: from late on the 10th into the small hours of the 12th.
        let press = CalendarEvent(id: "home/press", title: "Press week", start: at(10, 22), end: at(12, 2), calendar: utc)
        let others = (1...4).map { CalendarEvent(id: "home/o\($0)", title: "Other \($0)", start: at(11, 8 + $0), end: at(11, 9 + $0), calendar: utc) }
        let grid = MonthGrid(month: month, entries: [], state: CalendarState(), events: [press] + others)
        func cell(_ day: Int) throws -> (row: Int, column: Int) {
            let cell = try XCTUnwrap(month.cell(of: at(day, 0)))
            return (cell.row, cell.column)
        }
        let moved = grid.moving(EventDrag(event: press.id, from: at(11, 0), over: at(12, 0)))
        for day in [11, 12, 13] {
            let (row, column) = try cell(day)
            XCTAssertEqual(grid.eventLanding(press.id, in: moved, row: row, column: column).count, 1, "lands on the \(day)th")
        }
        let (row, column) = try cell(10)
        XCTAssertTrue(grid.eventLanding(press.id, in: moved, row: row, column: column).isEmpty, "left the 10th")
        let (busyRow, busyColumn) = try cell(11)
        XCTAssertFalse(grid.contents(row: busyRow, column: busyColumn, fitting: 0).events.contains { $0.event == press.id }, "the 11th is too full to list it")
        let still = grid.moving(EventDrag(event: press.id, from: at(11, 0), over: at(11, 0)))
        XCTAssertTrue(grid.eventLanding(press.id, in: still, row: busyRow, column: busyColumn).isEmpty, "no landing while it stands where it is")
    }

    func testDroppingWhereItWasPickedUpChangesNoEnds() {
        XCTAssertNil(review.change(to: review.ends))
        XCTAssertNil(review.change(to: review.ends(shiftedByDays: 0, calendar: utc)))
        let change = review.change(to: EventEnds(start: at(10, 10, 30), end: at(10, 11, 30)))
        XCTAssertEqual(change?.title, "Issue 12 review")
        XCTAssertEqual(change?.uid, "review")
    }

    func testTheToastSaysWhatMoved() {
        XCTAssertEqual(EventEditText.moved("Issue 12 review"), "Moved \u{201C}Issue 12 review\u{201D}")
    }

}

/// An event moved through the source store: what it writes for the move, and what it refuses
/// to move.
@MainActor
final class EventDragStoreTests: XCTestCase {
    private let server = URL(string: "https://cal.example.org/")!
    private let home = URL(string: "https://cal.example.org/calendars/sam/home/")!
    private let path = "/calendars/sam/home/standup.ics"

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func week(_ events: [CalendarEvent]) -> CalendarDays {
        CalendarDays.week(containing: at(10, 0), now: at(9, 8), entries: [], state: CalendarState(), events: events, calendar: utc)
    }

    private func block(of event: String, in plan: CalendarDays) -> CalendarDays.Block? {
        plan.blocks.first { $0.event == event }
    }

    // MARK: The store

    private func object(uid: String = "standup", extra: String = "") -> String {
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:\(uid)\r\nSUMMARY:Issue 12 review\r\nDTSTART:20261110T100000Z\r\n"
            + "DTEND:20261110T110000Z\r\nLOCATION:Studio\r\n\(extra)END:VEVENT\r\nEND:VCALENDAR\r\n"
    }

    private func connected(_ caldav: ObjectServer, tokens: TokenStore = MemoryTokens()) async throws -> (SourceStore, String) {
        let store = SourceStore(defaults: try freshDefaults(), tokens: tokens, http: caldav)
        store.clock = { Date(timeIntervalSince1970: 1_793_900_000) }
        store.calendar = utc
        let config = await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p", calendars: [CalDAV.Calendar(url: home, name: "Home")])
        return (store, config.id)
    }

    private func event(_ store: SourceStore) throws -> CalendarEvent {
        try XCTUnwrap(CalendarEvent.list(in: store.accounts, calendar: utc).first)
    }

    private func put(_ caldav: ObjectServer) throws -> String {
        try XCTUnwrap(caldav.asked.last { $0.method == "PUT" }).body
    }

    func testABodyDraggedHalfAnHourWritesBothEndsHalfAnHourOn() async throws {
        let caldav = ObjectServer()
        caldav.store(object(), at: path)
        let (store, _) = try await connected(caldav)
        let event = try event(store)
        let plan = week([event])
        let block = try XCTUnwrap(block(of: event.id, in: plan))
        let ends = try XCTUnwrap(plan.ends(moving: event, from: block, by: CGSize(width: 0, height: 30), columnWidth: 100, perMinute: 1))
        let change = try XCTUnwrap(store.moving(event, to: ends))
        XCTAssertEqual(change.start, at(10, 10, 30))
        XCTAssertEqual(change.end, at(10, 11, 30))
        XCTAssertEqual(change.title, "Issue 12 review")
        XCTAssertEqual(change.location, "Studio")
        XCTAssertFalse(change.allDay)
        try await store.updateEvent(change, of: event)
        let body = try put(caldav)
        XCTAssertTrue(body.contains("DTSTART:20261110T103000Z\r\n"), body)
        XCTAssertTrue(body.contains("DTEND:20261110T113000Z\r\n"), body)
        XCTAssertTrue(body.contains("LOCATION:Studio\r\n"))
        XCTAssertEqual(try self.event(store).ends, EventEnds(start: at(10, 10, 30), end: at(10, 11, 30)))
    }

    func testAnEdgePulledWritesTheEndAlone() async throws {
        let caldav = ObjectServer()
        caldav.store(object(), at: path)
        let (store, _) = try await connected(caldav)
        let event = try event(store)
        let change = try XCTUnwrap(store.moving(event, to: event.ends(stretching: 30, calendar: utc)))
        XCTAssertEqual(change.start, at(10, 10))
        XCTAssertEqual(change.end, at(10, 11, 30))
        try await store.updateEvent(change, of: event)
        let body = try put(caldav)
        XCTAssertTrue(body.contains("DTSTART:20261110T100000Z\r\n"), body)
        XCTAssertTrue(body.contains("DTEND:20261110T113000Z\r\n"), body)
    }

    func testARepeatOrAnEventOnACalendarThisDeviceCannotWriteDoesNotMove() async throws {
        let caldav = ObjectServer()
        caldav.store(object(), at: path)
        let tokens = MemoryTokens()
        let (store, account) = try await connected(caldav, tokens: tokens)
        let event = try event(store)
        let later = EventEnds(start: at(10, 10, 30), end: at(10, 11, 30))
        XCTAssertNotNil(store.moving(event, to: later))
        var repeating = event
        repeating.repeats = true
        XCTAssertNil(store.moving(repeating, to: later), "a repeat stays")
        let elsewhere = SourceStore(defaults: try freshDefaults(), tokens: MemoryTokens(), http: caldav)
        await elsewhere.reloadShared()
        XCTAssertNil(elsewhere.moving(event, to: later), "no account here")
        tokens.set(nil, for: account)
        await store.refresh()
        XCTAssertNil(store.moving(try self.event(store), to: later), "no password on this device")
        XCTAssertFalse(caldav.methods().contains("PUT"), "nothing is written")
    }

    func testDroppingWhereItWasPickedUpAsksNothing() async throws {
        let caldav = ObjectServer()
        caldav.store(object(), at: path)
        let (store, _) = try await connected(caldav)
        let event = try event(store)
        let asked = caldav.methods().count
        let plan = week([event])
        let block = try XCTUnwrap(block(of: event.id, in: plan))
        let back = try XCTUnwrap(plan.ends(moving: event, from: block, by: CGSize(width: 20, height: -4), columnWidth: 100, perMinute: 1))
        XCTAssertNil(store.moving(event, to: back))
        XCTAssertNil(store.moving(event, to: event.ends(stretching: 3, calendar: utc)))
        XCTAssertNil(store.moving(event, to: event.ends(shiftedByDays: 0, calendar: utc)))
        XCTAssertEqual(caldav.methods().count, asked, "no request at all")
    }
}
