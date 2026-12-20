import XCTest
@testable import BudKit

/// The Calendar page on a phone: the head's title and layout switch, the week strip's days, what a swipe steps,
/// how a narrow month cell draws its buds and how many small months a row of the year holds.
final class CalendarPhoneTests: XCTestCase {
    // MARK: The head

    func testTheLayoutSwitchTurnsToTheOtherLayout() {
        let fromCalendar = CalendarPhone.layoutSwitch(from: .calendar)
        XCTAssertEqual(fromCalendar.to, .timeline)
        XCTAssertEqual(fromCalendar.symbol, "calendar.day.timeline.left")
        XCTAssertEqual(fromCalendar.label, "Switch to the timeline")
        let fromTimeline = CalendarPhone.layoutSwitch(from: .timeline)
        XCTAssertEqual(fromTimeline.to, .calendar)
        XCTAssertEqual(fromTimeline.symbol, "calendar")
        XCTAssertEqual(fromTimeline.label, "Switch to the calendar")
    }

    func testThePhonesDayTitleIsWrittenShortAndTheOthersAsTheMacs() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        calendar.firstWeekday = 2
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3))!
        XCTAssertEqual(CalendarPhone.title(for: .day, date: date, calendar: calendar), "Tue, 3 Nov 2026")
        for range in CalendarRange.allCases where range != .day {
            XCTAssertEqual(CalendarPhone.title(for: range, date: date, calendar: calendar), range.title(for: date, calendar: calendar))
        }
    }

    // MARK: The swipe

    func testASwipeOnThePhonesWeekStepsADay() {
        XCTAssertEqual(CalendarPhone.swipeStep(for: .week, compact: true), .day)
        XCTAssertEqual(CalendarPhone.swipeStep(for: .week, compact: false), .week)
    }

    func testEveryOtherRangeStepsByItself() {
        for range in CalendarRange.allCases where range != .week {
            XCTAssertEqual(CalendarPhone.swipeStep(for: range, compact: true), range)
            XCTAssertEqual(CalendarPhone.swipeStep(for: range, compact: false), range)
        }
    }

    // MARK: The month's cells

    func testAColumnWithRoomForACaptionTitleKeepsItsLines() {
        XCTAssertEqual(MonthCellForm.form(columnWidth: 85, things: 5), .lines)
        XCTAssertEqual(MonthCellForm.form(columnWidth: 171, things: 2), .lines)
        XCTAssertEqual(MonthCellForm.form(columnWidth: 834.0 / 7, things: 1), .lines)
    }

    func testAPhonesColumnDrawsADotEachUpToThree() {
        XCTAssertEqual(MonthCellForm.form(columnWidth: 393.0 / 7, things: 1), .dots(1))
        XCTAssertEqual(MonthCellForm.form(columnWidth: 84.9, things: 2), .dots(2))
        XCTAssertEqual(MonthCellForm.form(columnWidth: 320.0 / 7, things: 3), .dots(3))
    }

    func testANarrowColumnCountsPastThree() {
        XCTAssertEqual(MonthCellForm.form(columnWidth: 393.0 / 7, things: 4), .count(4))
        XCTAssertEqual(MonthCellForm.form(columnWidth: 40, things: 12), .count(12))
    }

    func testAnEmptyNarrowCellDrawsNoDots() {
        XCTAssertEqual(MonthCellForm.form(columnWidth: 393.0 / 7, things: 0), .lines)
    }

    // MARK: The week strip

    func testTheStripsDaysAreTheWeeksSevenWithTodayMarked() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        calendar.firstWeekday = 2
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 5))!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 10))!
        let days = CalendarDays.weekDays(containing: day, now: now, calendar: calendar)
        XCTAssertEqual(days.map(\.number), [2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(days.map(\.weekday), ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"])
        XCTAssertEqual(days.filter(\.isToday).map(\.number), [3])
        let placed = CalendarDays.week(containing: day, now: now, entries: [], state: CalendarState(), calendar: calendar)
        XCTAssertEqual(days, placed.days)
    }

    // MARK: The year

    func testAPhoneHoldsTwoMonthsARowAndANarrowWindowOne() {
        XCTAssertEqual(CalendarPhone.yearColumns(fitting: 393), 2)
        XCTAssertEqual(CalendarPhone.yearColumns(fitting: 375), 2)
        XCTAssertEqual(CalendarPhone.yearColumns(fitting: 320), 1)
    }

    func testTheYearsMonthsFallIntoRowsOfAnyWidth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let grid = YearGrid(year: 2026, entries: [], state: CalendarState(), now: Tree.stillNow, calendar: calendar)
        XCTAssertEqual(grid.rows.map(\.count), [4, 4, 4])
        XCTAssertEqual(grid.rows(columns: 2).map(\.count), [2, 2, 2, 2, 2, 2])
        XCTAssertEqual(grid.rows(columns: 5).map(\.count), [5, 5, 2])
        XCTAssertEqual(grid.rows(columns: 0).count, 12)
        XCTAssertEqual(grid.rows(columns: 2).first?.map(\.month), [YearMonth(year: 2026, month: 1), YearMonth(year: 2026, month: 2)])
    }
}
