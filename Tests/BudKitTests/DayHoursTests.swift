import XCTest
@testable import BudKit

/// The hours the day and week grids show: the setting's order, its presets and where it is
/// kept, and the grids drawn in a range of the person's own.
final class DayHoursTests: XCTestCase {
    /// A Monday-first calendar in UTC, so every day lands where the board draws it.
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_GB")
        c.firstWeekday = 2
        return c
    }

    /// Tuesday 3 November 2026, 10:00.
    private var now: Date { Tree.stillNow }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 3) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    /// The seed world with a run at 05:30 on Tuesday 3 November.
    private func early() -> Tree {
        var tree = Tree.seedAsMade(now: now)
        let health = tree.children(of: rootID).first { $0.text == "Health reset" }!
        let run = tree.add("Early run", todo: true, under: health.id)
        tree.setWhen(run.id, at(5, 30))
        return tree
    }

    private func day(_ tree: Tree, hours: DayHours? = nil, on date: Date? = nil) -> CalendarDays {
        let entries = CalendarEntry.all(in: tree, calendar: calendar)
        guard let hours else {
            return CalendarDays.day(containing: date ?? now, now: now, entries: entries, state: CalendarState(), calendar: calendar)
        }
        return CalendarDays.day(containing: date ?? now, now: now, entries: entries, state: CalendarState(), hours: hours, calendar: calendar)
    }

    // MARK: The setting

    func testTheHoursKeepTheirOrder() {
        XCTAssertEqual(DayHours(starts: 9, ends: 17).range, 9...17)
        XCTAssertEqual(DayHours(starts: 17, ends: 9).range, 9...17, "The wrong way round swaps")
        XCTAssertEqual(DayHours(starts: 12, ends: 12).range, 12...13, "An hour stays between them")
        XCTAssertEqual(DayHours(starts: 23, ends: 23).range, 23...24)
        XCTAssertEqual(DayHours(starts: 24, ends: 24).range, 23...24, "The first hour is at most 23")
        XCTAssertEqual(DayHours(starts: -2, ends: 30).range, 0...24, "Both stay in the day")
        XCTAssertEqual(DayHours(starts: 0, ends: 0).range, 0...1, "The last hour is at least 1")
    }

    func testOneHourSetPastTheOtherMovesItAlong() {
        XCTAssertEqual(DayHours.usual.starting(at: 22).range, 22...23, "The last hour moves to an hour after the first")
        XCTAssertEqual(DayHours.usual.starting(at: 9).range, 9...21, "The last hour stays where it can")
        XCTAssertEqual(DayHours.usual.ending(at: 5).range, 4...5, "The first hour moves to an hour before the last")
        XCTAssertEqual(DayHours.usual.ending(at: 18).range, 7...18)
        XCTAssertEqual(DayHours.usual.ending(at: 30).range, 7...24, "Kept to the day")
        XCTAssertEqual(DayHours.usual.starting(at: 23).range, 23...24)
    }

    func testThePresetsAreTheUsualHoursAndTheWholeDay() {
        XCTAssertEqual(DayHours.usual.range, 7...21)
        XCTAssertEqual(DayHours.whole.range, 0...24)
        XCTAssertEqual(CalendarDays.firstHourShown...CalendarDays.lastHourShown, DayHours.usual.range, "The grids' default is the usual hours")
        XCTAssertEqual(DayHours.usual.preset, .usual)
        XCTAssertEqual(DayHours.whole.preset, .whole)
        XCTAssertNil(DayHours(starts: 6, ends: 22).preset, "Any other pair is neither")
        XCTAssertEqual(DayHours.Preset.allCases.map(\.label), ["Usual", "Whole day"])
        XCTAssertEqual(DayHours.Preset.whole.hours.range, 0...24)
    }

    func testTheHoursAreKeptAndReadBack() throws {
        let defaults = try freshDefaults()
        XCTAssertEqual(DayHours.read(from: defaults), .usual, "A fresh install has the usual hours")
        DayHours.whole.save(to: defaults)
        XCTAssertEqual(DayHours.read(from: defaults).range, 0...24)
        DayHours(starts: 5, ends: 23).save(to: defaults)
        XCTAssertEqual(DayHours.read(from: defaults).range, 5...23)
        defaults.set(30, forKey: DayHours.Key.ends)
        defaults.set(40, forKey: DayHours.Key.starts)
        XCTAssertEqual(DayHours.read(from: defaults).range, 23...24, "A value out of the day is kept to it")
    }

    func testTheWholeDayOpensAtTheUsualFirstHourOrNow() {
        XCTAssertNil(DayHours.usual.opening(nowMinutes: 10 * 60), "Hours that start in the morning open at the top")
        XCTAssertNil(DayHours(starts: 5, ends: 21).opening(nowMinutes: nil))
        XCTAssertEqual(DayHours.whole.opening(nowMinutes: nil), 7)
        XCTAssertEqual(DayHours.whole.opening(nowMinutes: 10 * 60 + 40), 10, "Today opens at the now line's hour")
        XCTAssertEqual(DayHours.whole.opening(nowMinutes: 3 * 60), 3)
        XCTAssertEqual(DayHours(starts: 0, ends: 5).opening(nowMinutes: nil), 4, "Never past the last line")
    }

    // MARK: The grids

    func testTheWholeDayDrawsMidnightToMidnightWithAnEarlyEventInside() {
        let plan = day(early(), hours: .whole)
        XCTAssertEqual(plan.firstHour, 0)
        XCTAssertEqual(plan.lastHour, 24)
        XCTAssertEqual(plan.hours.count, 24)
        XCTAssertEqual(plan.hours.first, "00:00")
        XCTAssertEqual(plan.hours.last, "23:00")
        let run = plan.blocks.first { $0.title == "Early run" }
        XCTAssertEqual(run?.start, 5 * 60 + 30)
        XCTAssertEqual(plan.position(ofMinutes: 5 * 60 + 30), 5.5 / 24, accuracy: 0.0001, "Inside the grid, not on its edge")
        XCTAssertEqual(plan.now?.minutes, 10 * 60)
        XCTAssertEqual(plan.opensAtHour, 10, "Today opens at the now line's hour")
        XCTAssertEqual(day(early(), hours: .whole, on: at(0, day: 4)).opensAtHour, 7, "Another day opens at seven")
    }

    func testTheUsualHoursStillStretchToAnEarlyEvent() {
        let tree = early()
        let plan = day(tree)
        XCTAssertEqual(plan.firstHour, 5, "05:30 stretches the grid to 05:00, as before")
        XCTAssertEqual(plan.lastHour, 21)
        XCTAssertEqual(plan.hours.first, "05:00")
        XCTAssertNil(plan.opensAtHour)
        XCTAssertEqual(day(tree, hours: .usual), plan, "The usual hours are the default")
    }

    func testACustomRangeLabelsItsHoursAndStretchesForAnEarlierBlock() {
        let plain = day(Tree.seedAsMade(now: now), hours: DayHours(starts: 9, ends: 17))
        XCTAssertEqual(plain.firstHour, 9)
        XCTAssertEqual(plain.lastHour, 17)
        XCTAssertEqual(plain.hours, (9..<17).map { CalendarDays.time($0 * 60) })
        let stretched = day(early(), hours: DayHours(starts: 9, ends: 17))
        XCTAssertEqual(stretched.firstHour, 5, "An earlier block still stretches the grid")
        XCTAssertEqual(stretched.lastHour, 17)
        XCTAssertEqual(stretched.hoursAsked.range, 9...17)
        XCTAssertEqual(day(Tree.seedAsMade(now: now), hours: DayHours(starts: 17, ends: 17)).hoursAsked.range, 17...18, "An empty range keeps an hour")
        let week = CalendarDays.week(
            containing: now, now: now, entries: CalendarEntry.all(in: early(), calendar: calendar), state: CalendarState(), hours: .whole,
            calendar: calendar
        )
        XCTAssertEqual(week.firstHour, 0)
        XCTAssertEqual(week.lastHour, 24)
        XCTAssertEqual(week.opensAtHour, 10)
    }

    func testTheDayColumnTakesTheHoursToo() {
        let column = DayColumn(day(early(), hours: .whole))
        XCTAssertEqual(column.firstHour, 0)
        XCTAssertEqual(column.lastHour, 24)
        XCTAssertEqual(column.hours.first, "00")
        XCTAssertEqual(column.hours.last, "24")
        XCTAssertEqual(column.entries.first { $0.block.title == "Early run" }?.start, 5 * 60 + 30, "Inside the hours, not cut at an edge")
        XCTAssertEqual(column.opensAtHour, 10)

        let custom = DayColumn(day(Tree.seedAsMade(now: now), hours: DayHours(starts: 9, ends: 17)))
        XCTAssertEqual(custom.hours, (9...17).map { String(format: "%02d", $0) })
        XCTAssertNil(custom.opensAtHour)
        let stretched = DayColumn(day(early(), hours: DayHours(starts: 9, ends: 17)))
        XCTAssertEqual(stretched.firstHour, 5, "An earlier block still stretches the column")
        XCTAssertEqual(stretched.lastHour, 17)

        let plain = DayColumn(day(Tree.seedAsMade(now: now)))
        XCTAssertEqual(plain.hoursAsked, .usual, "The column keeps to its plan's hours")
        XCTAssertEqual(plain.firstHour, 7)
        XCTAssertEqual(plain.lastHour, 21)
    }
}
