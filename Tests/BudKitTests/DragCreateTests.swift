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
        let slot = try XCTUnwrap(hours.slot(from: point(40, 10, 7), to: point(40, 11, 22)))
        XCTAssertEqual(slot, HourSlot(day: at(3), start: 10 * 60, length: 90))
        XCTAssertEqual(DragCreate.line(slot), "10:00–11:30")
    }

    func testAFourteenMinuteDragThatSnapsToHalfAnHourMakesWhatItDraws() throws {
        let slot = try XCTUnwrap(hours.slot(from: point(40, 10, 7), to: point(40, 10, 21)))
        XCTAssertEqual(slot, HourSlot(day: at(3), start: 10 * 60, length: 30), "the ghost reads 10:00–10:30 and the release makes it")
    }

    func testAPressByTheLastHourLineKeepsTheSlotInsideTheHours() throws {
        let slot = try XCTUnwrap(hours.slot(from: point(40, 19, 58), to: CGPoint(x: 40, y: hours.y(ofMinutes: 19 * 60 + 58) + 5)))
        XCTAssertEqual(slot, HourSlot(day: at(3), start: 19 * 60 + 45, length: 15), "never under the last line")
        let column = DragCreate.Hours(days: [at(3)], width: 100, top: 4, perMinute: 52.0 / 60, firstHour: 8, lastHour: 20)
        let edge = try XCTUnwrap(column.slot(from: CGPoint(x: 10, y: column.y(ofMinutes: 19 * 60 + 58)), to: CGPoint(x: 10, y: 5_000)))
        XCTAssertEqual(edge.start + edge.length, 20 * 60)
        XCTAssertLessThanOrEqual(edge.start, 20 * 60 - HourSlot.step)
    }

    func testDraggingUpMovesTheStartAndKeepsTheEndAtThePress() throws {
        let slot = try XCTUnwrap(hours.slot(from: point(40, 11, 22), to: point(40, 10, 7)))
        XCTAssertEqual(slot.start, 10 * 60)
        XCTAssertEqual(slot.start + slot.length, 11 * 60 + 30, "the end stays where the press was")
        let higher = try XCTUnwrap(hours.slot(from: point(40, 11, 22), to: point(40, 9, 0)))
        XCTAssertEqual(higher.start, 9 * 60)
        XCTAssertEqual(higher.start + higher.length, 11 * 60 + 30)
    }

    func testADragThatSnapsToUnderOneStepMakesNothing() {
        XCTAssertNil(hours.slot(from: point(40, 10, 8), to: point(40, 10, 14)), "10:15 to 10:15 is no slot")
        XCTAssertNil(hours.slot(from: point(40, 10, 14), to: point(40, 10, 8)), "nor upward")
        XCTAssertNil(hours.slot(from: point(40, 10, 0), to: point(40, 10, 3)), "under 4 points nothing draws")
        XCTAssertEqual(hours.slot(from: point(40, 10, 0), to: point(40, 10, 5)), HourSlot(day: at(3), start: 10 * 60, length: HourSlot.step))
    }

    func testADragStaysOnTheColumnItStartedIn() throws {
        let slot = try XCTUnwrap(hours.slot(from: point(40, 10, 0), to: point(160, 12, 0)))
        XCTAssertEqual(slot.day, at(3))
        let second = try XCTUnwrap(hours.slot(from: point(160, 10, 0), to: point(10, 12, 0)))
        XCTAssertEqual(second.day, at(4))
    }

    func testADragPastTheHoursKeepsToThem() throws {
        let slot = try XCTUnwrap(hours.slot(from: point(40, 19, 0), to: CGPoint(x: 40, y: 5_000)))
        XCTAssertEqual(slot.start + slot.length, 20 * 60)
        let top = try XCTUnwrap(hours.slot(from: point(40, 9, 0), to: CGPoint(x: 40, y: -300)))
        XCTAssertEqual(top.start, 8 * 60)
    }

    func testTheRailReadsItsHoursTheSameWay() throws {
        let plan = CalendarDays(from: at(5), days: 1, now: now, entries: [], state: CalendarState(), calendar: calendar)
        let column = DayColumn(plan)
        let rail = DragCreate.Hours(
            days: [try XCTUnwrap(column.day)], width: 120, top: 4, perMinute: 52.0 / 60, firstHour: column.firstHour, lastHour: column.lastHour
        )
        let press = CGPoint(x: 10, y: rail.y(ofMinutes: 14 * 60 + 7))
        let slot = try XCTUnwrap(rail.slot(from: press, to: CGPoint(x: 10, y: rail.y(ofMinutes: 15 * 60 + 22))))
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
        XCTAssertEqual(DragCreate.days(from: press, to: over), at(3)...at(5))
        XCTAssertEqual(DragCreate.days(from: over, to: press), at(3)...at(5), "whichever way it went")
        XCTAssertNil(DragCreate.days(from: press, to: press), "a drag that stays on its day spans nothing")
        XCTAssertNil(month.day(under: CGPoint(x: -10, y: 900), in: size), "off the grid is no day")
        XCTAssertEqual(month.day(under: CGPoint(x: -10, y: 900), in: size, clamped: true), month.weeks[5][0].date, "a drag keeps to the edge")
    }

    func testTheYearReadsTheDayUnderThePointer() throws {
        let year = YearGrid(year: 2026, entries: [], state: CalendarState(), now: now, calendar: calendar)
        let november = try XCTUnwrap(year.months.first { $0.month.month == 11 })
        // Six rows of seven, 20 points wide and 24 tall, 6 apart.
        let size = CGSize(width: 140, height: 6 * 24 + 5 * 6)
        func centre(of number: Int) throws -> CGPoint {
            let row = try XCTUnwrap(november.weeks.firstIndex { $0.contains { $0?.number == number } })
            let column = try XCTUnwrap(november.weeks[row].firstIndex { $0?.number == number })
            return CGPoint(x: CGFloat(column) * 20 + 10, y: CGFloat(row) * 30 + 12)
        }
        XCTAssertEqual(november.day(under: try centre(of: 3), in: size, gap: 6), at(3))
        XCTAssertEqual(november.day(under: try centre(of: 17), in: size, gap: 6), at(17))
        XCTAssertNil(november.day(under: CGPoint(x: 5, y: 5), in: size, gap: 6), "the blank before the 1st is no day")
        XCTAssertEqual(november.day(under: CGPoint(x: 5, y: 5), in: size, gap: 6, clamped: true), at(1), "a drag reads it as the 1st")
        XCTAssertEqual(november.day(under: CGPoint(x: 500, y: 900), in: size, gap: 6, clamped: true), at(30), "and past the end as the 30th")
        XCTAssertNil(november.day(under: CGPoint(x: 500, y: 900), in: size, gap: 6))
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
