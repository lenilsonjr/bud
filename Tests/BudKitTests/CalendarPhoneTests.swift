import XCTest
@testable import BudKit

/// The Calendar page on a phone: what the compact head's first row carries, what a swipe steps,
/// how a narrow month cell draws its buds and how many small months a row of the year holds.
final class CalendarPhoneTests: XCTestCase {
    // MARK: The head

    func testTheFirstRowCarriesTheTitleTheArrowsTodayAndNewTodo() {
        for range in CalendarRange.allCases where range != .custom {
            XCTAssertEqual(CalendarPhone.titleRow(for: range), [.title, .previous, .next, .today, .newTodo], "\(range)")
        }
    }

    func testACustomRangeKeepsItsLengthBesideTheTitle() {
        XCTAssertEqual(CalendarPhone.titleRow(for: .custom), [.title, .length, .previous, .next, .today, .newTodo])
    }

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

    func testAColumnWithRoomKeepsItsLines() {
        XCTAssertEqual(MonthCellForm.form(columnWidth: 48, things: 5), .lines)
        XCTAssertEqual(MonthCellForm.form(columnWidth: 171, things: 0), .lines)
    }

    func testANarrowColumnDrawsADotEachUpToThree() {
        XCTAssertEqual(MonthCellForm.form(columnWidth: 47.9, things: 0), .dots(0))
        XCTAssertEqual(MonthCellForm.form(columnWidth: 393.0 / 7, things: 1), .lines)
        XCTAssertEqual(MonthCellForm.form(columnWidth: 320.0 / 7, things: 1), .dots(1))
        XCTAssertEqual(MonthCellForm.form(columnWidth: 40, things: 3), .dots(3))
    }

    func testANarrowColumnCountsPastThree() {
        XCTAssertEqual(MonthCellForm.form(columnWidth: 40, things: 4), .count(4))
        XCTAssertEqual(MonthCellForm.form(columnWidth: 40, things: 12), .count(12))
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
