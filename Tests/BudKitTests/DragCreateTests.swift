import XCTest
@testable import BudKit

/// A press and drag across empty hours or days: the slot the ghost draws and the one a release
/// makes, the days a drag over the grid spans, and the drafts the sheets open with.
final class DragCreateTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_GB")
        c.firstWeekday = 2
        return c
    }

    /// Tuesday 3 November 2026, 10:00.
    private var now: Date { Tree.stillNow }

    private func at(_ d: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: hour, minute: minute))!
    }

    /// Two days side by side, 100 points each, 08:00 to 20:00 from 10 points down, a point a minute.
    private var hours: DragCreate.Hours {
        DragCreate.Hours(days: [at(3), at(4)], width: 200, top: 10, perMinute: 1, firstHour: 8, lastHour: 20)
    }

    /// Where `hour`:`minute` sits down the hours, `x` across.
    private func point(_ x: CGFloat, _ hour: Int, _ minute: Int) -> CGPoint {
        CGPoint(x: x, y: hours.y(ofMinutes: hour * 60 + minute))
    }

    func testADragFromSevenPastTenToTwentyTwoPastElevenMakesTenToHalfPastEleven() throws {
        let slot = try XCTUnwrap(hours.made(from: point(40, 10, 7), to: point(40, 11, 22)))
        XCTAssertEqual(slot, HourSlot(day: at(3), start: 10 * 60, length: 90))
        XCTAssertEqual(hours.drawing(from: point(40, 10, 7), to: point(40, 11, 22)), slot, "the ghost draws what the release makes")
        XCTAssertEqual(DragCreate.line(slot), "10:00–11:30")
    }

    func testDraggingUpMovesTheStartAndKeepsTheEndAtThePress() throws {
        let slot = try XCTUnwrap(hours.made(from: point(40, 11, 22), to: point(40, 10, 7)))
        XCTAssertEqual(slot.start, 10 * 60)
        XCTAssertEqual(slot.start + slot.length, 11 * 60 + 30, "the end stays where the press was")
        let higher = try XCTUnwrap(hours.made(from: point(40, 11, 22), to: point(40, 9, 0)))
        XCTAssertEqual(higher.start, 9 * 60)
        XCTAssertEqual(higher.start + higher.length, 11 * 60 + 30)
    }

    func testADragShorterThanOneStepMakesNothing() {
        XCTAssertNil(hours.made(from: point(40, 10, 0), to: point(40, 10, 14)))
        XCTAssertNil(hours.made(from: point(40, 10, 14), to: point(40, 10, 0)), "nor upward")
        XCTAssertNotNil(hours.made(from: point(40, 10, 0), to: point(40, 10, 15)))
    }

    func testTheGhostWaitsForTheThresholdAndNeverDrawsUnderOneStep() throws {
        XCTAssertNil(hours.drawing(from: point(40, 10, 0), to: point(40, 10, 3)), "under 4 points nothing draws")
        let short = try XCTUnwrap(hours.drawing(from: point(40, 10, 0), to: point(40, 10, 5)))
        XCTAssertEqual(short, HourSlot(day: at(3), start: 10 * 60, length: HourSlot.step))
    }

    func testADragStaysOnTheColumnItStartedIn() throws {
        let slot = try XCTUnwrap(hours.made(from: point(40, 10, 0), to: point(160, 12, 0)))
        XCTAssertEqual(slot.day, at(3))
        let second = try XCTUnwrap(hours.made(from: point(160, 10, 0), to: point(10, 12, 0)))
        XCTAssertEqual(second.day, at(4))
    }

    func testADragPastTheHoursKeepsToThem() throws {
        let slot = try XCTUnwrap(hours.made(from: point(40, 19, 0), to: CGPoint(x: 40, y: 5_000)))
        XCTAssertEqual(slot.start + slot.length, 20 * 60)
        let top = try XCTUnwrap(hours.made(from: point(40, 9, 0), to: CGPoint(x: 40, y: -300)))
        XCTAssertEqual(top.start, 8 * 60)
    }

    func testTheRailReadsItsHoursTheSameWay() throws {
        let plan = CalendarDays(from: at(5), days: 1, now: now, entries: [], state: CalendarState(), calendar: calendar)
        let column = DayColumn(plan)
        let rail = DragCreate.Hours(
            days: [try XCTUnwrap(column.day)], width: 120, top: 4, perMinute: 52.0 / 60, firstHour: column.firstHour, lastHour: column.lastHour
        )
        let press = CGPoint(x: 10, y: rail.y(ofMinutes: 14 * 60 + 7))
        let slot = try XCTUnwrap(rail.made(from: press, to: CGPoint(x: 10, y: rail.y(ofMinutes: 15 * 60 + 22))))
        XCTAssertEqual(slot, HourSlot(day: at(5), start: 14 * 60, length: 90))
    }

    // MARK: the grid

    func testDraggingFromTheThirdToTheFifthSpansThem() throws {
        let month = CalendarMonth(containing: now, now: now, calendar: calendar)
        let size = CGSize(width: 700, height: 600)
        func centre(of day: Date) throws -> CGPoint {
            let row = try XCTUnwrap(month.weeks.firstIndex { $0.contains { $0.date == day } })
            let column = try XCTUnwrap(month.weeks[row].firstIndex { $0.date == day })
            return CGPoint(x: CGFloat(column) * 100 + 50, y: CGFloat(row) * 100 + 50)
        }
        let press = try XCTUnwrap(month.day(under: try centre(of: at(3)), in: size))
        let over = try XCTUnwrap(month.day(under: try centre(of: at(5)), in: size))
        XCTAssertEqual(DragCreate.days(from: press, to: over, calendar: calendar), at(3)...at(5))
        XCTAssertEqual(DragCreate.days(from: over, to: press, calendar: calendar), at(3)...at(5), "whichever way it went")
        XCTAssertNil(DragCreate.days(from: press, to: at(3, 18), calendar: calendar), "a drag that stays on its day spans nothing")
    }

    func testTheYearReadsTheCellUnderThePointer() throws {
        let cell = try XCTUnwrap(DragCreate.cell(at: CGPoint(x: 75, y: 65), width: 140, columns: 7, pitch: 30, rows: 6))
        XCTAssertEqual(cell.row, 2)
        XCTAssertEqual(cell.column, 3)
        let off = try XCTUnwrap(DragCreate.cell(at: CGPoint(x: -20, y: 900), width: 140, columns: 7, pitch: 30, rows: 6))
        XCTAssertEqual(off.row, 5, "kept to the rows drawn")
        XCTAssertEqual(off.column, 0)
        XCTAssertNil(DragCreate.cell(at: .zero, width: 0, columns: 7, pitch: 30, rows: 6))
    }

    // MARK: the drafts

    private var calendars: [SourceStore.EventCalendar] {
        [SourceStore.EventCalendar(account: "a", url: URL(string: "https://cal.example.org/calendars/sam/work/")!, name: "Work")]
    }

    func testASpanOfDaysOpensTheEventSheetAllDayAcrossThem() {
        let here = DragCreate.here(at(3)...at(5))
        let draft = NewEventDraft.at(here, calendars: calendars, now: now, calendar: calendar)
        XCTAssertTrue(draft.allDay)
        XCTAssertEqual(draft.slot.day, at(3))
        XCTAssertEqual(draft.lastDay, at(5))
        XCTAssertEqual(draft.calendar, calendars[0].id)
        let event = draft.event(uid: "ev-1", calendar: calendar)
        XCTAssertEqual(event.start, at(3))
        XCTAssertEqual(event.end, at(6), "through the fifth")
    }

    func testASpanOfDaysWithNoAccountOpensTheToDoSheetOnTheFirst() {
        let draft = DragCreate.here(at(4)...at(6)).draft(now: now, calendar: calendar)
        XCTAssertEqual(draft.slot.day, at(4))
    }

    func testADrawnSlotOpensEitherSheetWithItsLength() {
        let slot = HourSlot(day: at(5), start: 10 * 60, length: 90)
        let todo = NewTodoHere(slot).draft(now: now, calendar: calendar)
        XCTAssertEqual(todo.slot, slot, "the to-do sheet takes the slot's length")
        let event = NewEventDraft.at(NewTodoHere(slot), calendars: calendars, now: now, calendar: calendar)
        XCTAssertEqual(event.slot, slot)
        XCTAssertFalse(event.allDay)
        XCTAssertEqual(NewTodoHere(day: at(5), start: 10 * 60).draft(now: now, calendar: calendar).slot.length, 60, "a spot alone takes an hour")
    }
}
