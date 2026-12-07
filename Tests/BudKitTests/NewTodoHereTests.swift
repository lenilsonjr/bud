import XCTest
@testable import BudKit

/// New to-do here on an empty spot of the calendar: the menu item, the quarter hours down the
/// hours that each give a start the way a drop does, and the slot the sheet opens with.
final class NewTodoHereTests: XCTestCase {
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

    func testTheMenuItemNamesItsResult() {
        XCTAssertEqual(NewTodoHere.title, "New to-do here")
    }

    func testAnHourOpensTheSheetOnThatDayAndHourForAnHour() {
        let today = calendar.startOfDay(for: now)
        let draft = NewTodoHere(day: today, start: 14 * 60).draft(now: now, calendar: calendar)
        XCTAssertEqual(draft.slot, HourSlot(day: today, start: 14 * 60, length: 60))
        XCTAssertEqual(draft.slotLine(now: now, calendar: calendar), "Today 14:00 · 1h")
        XCTAssertEqual(draft.name, "")
        XCTAssertEqual(draft.picked, [])

        let other = NewTodoHere(day: at(5, 13, 0), start: 9 * 60 + 30).draft(now: now, calendar: calendar)
        XCTAssertEqual(other.slot, HourSlot(day: at(5), start: 9 * 60 + 30, length: 60), "The day's midnight, whatever time it carried")
    }

    func testAStartSnapsAndStaysInsideTheDayAsADropDoes() {
        let day = at(5)
        XCTAssertEqual(NewTodoHere(day: day, start: 14 * 60 + 7).draft(now: now, calendar: calendar).slot.start, 14 * 60)
        XCTAssertEqual(NewTodoHere(day: day, start: 14 * 60 + 8).draft(now: now, calendar: calendar).slot.start, 14 * 60 + 15)
        XCTAssertEqual(NewTodoHere(day: day, start: 24 * 60).draft(now: now, calendar: calendar).slot.start, 23 * 60 + 45)
    }

    func testADayCellWithNoHoursOpensAsNewToDoDoes() {
        for day in [now, at(5)] {
            XCTAssertEqual(
                NewTodoHere(day: calendar.startOfDay(for: day)).draft(now: now, calendar: calendar),
                NewTodoDraft.on(day, now: now, calendar: calendar)
            )
        }
        XCTAssertEqual(NewTodoHere(day: at(5)).draft(now: now, calendar: calendar).slot.start, 9 * 60)
    }

    func testTheHoursSplitIntoQuarterHoursAroundEachStart() {
        let cells = NewTodoHere.cells(firstHour: 8, lastHour: 20)
        XCTAssertEqual(cells.count, 12 * 4 + 1)
        XCTAssertEqual(cells.first, NewTodoHere.Cell(start: 8 * 60, top: 0, bottom: 7.5 / 720))
        XCTAssertEqual(cells.last, NewTodoHere.Cell(start: 20 * 60, top: 712.5 / 720, bottom: 1))
        XCTAssertEqual(cells[4].start, 9 * 60)
        XCTAssertEqual(cells[4].top, 52.5 / 720, accuracy: 1e-9)
        XCTAssertEqual(cells[4].bottom, 67.5 / 720, accuracy: 1e-9)
        for (a, b) in zip(cells, cells.dropFirst()) {
            XCTAssertEqual(a.bottom, b.top, accuracy: 1e-9, "The cells meet, leaving no gap")
        }
    }

    func testTheCellUnderAPointGivesTheStartADropThereWould() {
        let cells = NewTodoHere.cells(firstHour: 7, lastHour: 21)
        for step in 0...997 {
            let fraction = Double(step) / 997
            guard let cell = cells.first(where: { $0.top <= fraction && fraction < $0.bottom }) ?? (fraction == 1 ? cells.last : nil) else {
                return XCTFail("No cell at \(fraction)")
            }
            let drop = HourSlot.drop(on: at(5), atFraction: fraction, firstHour: 7, lastHour: 21, length: nil, calendar: calendar)
            XCTAssertEqual(cell.start, drop?.start, "At \(fraction)")
        }
    }

    func testAColumnToMidnightHasNoCellAtMidnight() {
        let cells = NewTodoHere.cells(firstHour: 0, lastHour: 24)
        XCTAssertEqual(cells.first?.start, 0)
        XCTAssertEqual(cells.last?.start, 23 * 60 + 45)
        XCTAssertEqual(cells.last?.bottom ?? 0, (23 * 60 + 52.5) / (24 * 60), accuracy: 1e-9)
        XCTAssertEqual(NewTodoHere.cells(firstHour: 9, lastHour: 9), [])
    }

    func testATimelineDayReadsAsItsDate() throws {
        let timeline = try XCTUnwrap(Timeline(
            range: .month, containing: now, now: now, entries: [], threads: [], state: CalendarState(), calendar: calendar
        ))
        XCTAssertEqual(timeline.date(ofDay: 0), at(1))
        XCTAssertEqual(timeline.date(ofDay: 29), at(30))
    }
}
