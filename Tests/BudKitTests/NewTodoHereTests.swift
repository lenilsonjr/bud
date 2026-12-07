import XCTest
@testable import BudKit

/// New to-do here on an empty spot of the calendar: the menu item, the spot read the way a drop
/// there reads it, the slot the sheet opens with, and the preview's line.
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

    func testASpotInTheHoursIsTheSlotADropThereTakes() {
        let day = at(5)
        for fraction in [0.0, 0.31, 0.5, 0.77, 1.0] {
            let drop = HourSlot.drop(on: day, atFraction: fraction, firstHour: 8, lastHour: 20, length: HourSlot.defaultLength, calendar: calendar)!
            let draft = NewTodoHere(drop).draft(now: now, calendar: calendar)
            XCTAssertEqual(draft.slot, drop, "At \(fraction)")
        }
        XCTAssertNil(HourSlot.drop(on: day, atFraction: 1.01, firstHour: 8, lastHour: 20, length: nil, calendar: calendar), "No spot below the hours")
    }

    func testTheBottomOfADayToMidnightOffersTheLastQuarter() {
        for fraction in [0.995, 0.999, 1.0] {
            let drop = HourSlot.drop(on: at(5), atFraction: fraction, firstHour: 0, lastHour: 24, length: HourSlot.defaultLength, calendar: calendar)
            XCTAssertEqual(drop.map { NewTodoHere($0).draft(now: now, calendar: calendar).slot.start }, 23 * 60 + 45, "At \(fraction)")
        }
    }

    func testTheRailReadsItsSpotThroughItsDrop() throws {
        let plan = CalendarDays(from: at(5), days: 1, now: now, entries: [], state: CalendarState(), calendar: calendar)
        let column = DayColumn(plan)
        let slot = try XCTUnwrap(column.railSlot(atFraction: 0.5, length: HourSlot.defaultLength))
        XCTAssertEqual(slot.length, 60)
        let draft = NewTodoHere(slot).draft(now: now, calendar: calendar)
        XCTAssertEqual(draft.slot, slot)
        XCTAssertEqual(draft.slot.day, at(5))
    }

    func testThePreviewNamesTheDayAndTime() {
        XCTAssertEqual(NewTodoHere(day: at(3), start: 14 * 60).line(calendar: calendar), "Tue 3 Nov 14:00")
        XCTAssertEqual(NewTodoHere(day: at(5)).line(calendar: calendar), "Thu 5 Nov")
    }

    func testATimelineDayReadsAsItsDate() throws {
        let timeline = try XCTUnwrap(Timeline(
            range: .month, containing: now, now: now, entries: [], threads: [], state: CalendarState(), calendar: calendar
        ))
        XCTAssertEqual(timeline.date(ofDay: 0), at(1))
        XCTAssertEqual(timeline.date(ofDay: 29), at(30))
    }
}
