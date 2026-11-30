import XCTest
@testable import BudKit

final class DeadlineTextTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func day(_ d: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 11, day: d, hour: hour, minute: minute))!
    }

    func testBeforeOnAndAfterTheDate() {
        let now = day(30, 9)
        XCTAssertEqual(DeadlineText(due: day(35), now: now, calendar: utc), DeadlineText(text: "5 days left", tone: .plain))
        XCTAssertEqual(DeadlineText(due: day(31), now: now, calendar: utc), DeadlineText(text: "1 day left", tone: .plain))
        XCTAssertEqual(DeadlineText(due: day(30), now: now, calendar: utc), DeadlineText(text: "today", tone: .attention))
        XCTAssertEqual(DeadlineText(due: day(30, 23), now: now, calendar: utc).text, "today")
        XCTAssertEqual(DeadlineText(due: day(29, 23), now: now, calendar: utc), DeadlineText(text: "1 day ago", tone: .danger))
        XCTAssertEqual(DeadlineText(due: day(27), now: now, calendar: utc), DeadlineText(text: "3 days ago", tone: .danger))
    }

    func testTimeAndLength() {
        XCTAssertEqual(TodoText.time(when: day(30, 9), length: 90, calendar: utc), "09:00, 1h30")
        XCTAssertEqual(TodoText.time(when: day(30, 14), length: nil, calendar: utc), "14:00")
        XCTAssertEqual(TodoText.time(when: day(30), length: 60, calendar: utc), "1h")
        XCTAssertNil(TodoText.time(when: day(30), length: nil, calendar: utc))
        XCTAssertNil(TodoText.time(when: nil, length: nil, calendar: utc))
        XCTAssertEqual(TodoText.length(45), "45m")
        XCTAssertEqual(TodoText.length(125), "2h05")
    }

    func testTheBoardAndTheDeadlineCountDaysAlike() {
        let now = day(30, 23)
        XCTAssertEqual(DayText.days(from: now, to: day(31, 1), calendar: utc), 1)
        XCTAssertEqual(DayText.relative(day(31, 1), now: now, calendar: utc), "Tomorrow")
        XCTAssertEqual(DayText.days(from: now, to: day(29), calendar: utc), -1)
    }

    func testTheCardsDays() {
        let now = day(30, 9)
        XCTAssertEqual(TodoText.when(day(30, 14), length: 60, now: now, calendar: utc), "Today, 14:00, 1h")
        XCTAssertEqual(TodoText.when(day(31), length: nil, now: now, calendar: utc), "Tomorrow")
        XCTAssertEqual(TodoText.day(day(35), now: now, calendar: utc), "Sat 5 Dec")
        XCTAssertNil(TodoText.when(nil, length: 30, now: now, calendar: utc))
    }

    func testLinksAndCounts() {
        let url = TodoText.firstURL(in: "See (https://www.example.org/claims/42), then reply.")
        XCTAssertEqual(url?.absoluteString, "https://www.example.org/claims/42")
        XCTAssertEqual(url.flatMap(TodoText.host), "example.org")
        XCTAssertNil(TodoText.firstURL(in: "http and https alone, and ftp://x.org"))
        XCTAssertNil(TodoText.count(ProgressRecord(done: 0, total: 0)))
        XCTAssertEqual(TodoText.count(ProgressRecord(done: 2, total: 5)), "2/5")
    }
}
