import XCTest
@testable import BudKit

/// A day dragged on the calendar: the pure moves the grid draws while an end is in hand, the
/// end of a piece each day sits at, and the cell a point lands in.
final class CalendarDragTests: XCTestCase {
    /// A Monday-first calendar in UTC, so every day lands where the board draws it.
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_GB")
        c.firstWeekday = 2
        return c
    }

    private var now: Date { Tree.stillNow }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour, minute: minute))!
    }

    private var month: CalendarMonth { CalendarMonth(containing: now, now: now, calendar: calendar) }
    /// Built once a test: the world gives the issue a fresh id each time it is made.
    private lazy var entries: [CalendarEntry] = CalendarEntry.all(in: CalendarMonthTests.world(), calendar: calendar)
    private func issue(in entries: [CalendarEntry]) throws -> CalendarEntry {
        try XCTUnwrap(entries.first { $0.title == "Send the first issue" })
    }

    func testMovingADayKeepsItsTimeOfDay() {
        let morning = date(2026, 11, 3, 9, 30)
        XCTAssertEqual(DateKey.when.moved(morning, toDay: date(2026, 11, 14), calendar: calendar), date(2026, 11, 14, 9, 30))
        XCTAssertEqual(DateKey.due.moved(morning, toDay: date(2026, 10, 30, 23, 59), calendar: calendar), date(2026, 10, 30, 9, 30), "Back in time too, and only the day of the target counts")
        XCTAssertEqual(DateKey.when.moved(morning, toDay: date(2026, 11, 3, 18), calendar: calendar), morning, "The same day moves nothing")
    }

    func testAnEntryMovedKeepsItsOtherDay() throws {
        let issue = try issue(in: entries)
        let dueMoved = issue.moved(.due, toDay: date(2026, 11, 27, 15), calendar: calendar)
        XCTAssertEqual(dueMoved.due, date(2026, 11, 27), "At midnight, as the grid holds its days")
        XCTAssertEqual(dueMoved.when, issue.when)
        let whenMoved = issue.moved(.when, toDay: date(2026, 11, 2), calendar: calendar)
        XCTAssertEqual(whenMoved.when, date(2026, 11, 2))
        XCTAssertEqual(whenMoved.due, issue.due)
        XCTAssertEqual(whenMoved.id, issue.id)
        XCTAssertEqual(whenMoved.tone, issue.tone)
    }

    func testTheDayUnderAPointIsItsCell() {
        let size = CGSize(width: 700, height: 600)
        XCTAssertEqual(month.day(under: CGPoint(x: 150, y: 250), in: size), month.weeks[2][1].date)
        XCTAssertEqual(month.day(under: CGPoint(x: 0, y: 0), in: size), month.gridStart)
        XCTAssertEqual(month.day(under: CGPoint(x: 699, y: 599), in: size), month.weeks[5][6].date)
        XCTAssertNil(month.day(under: CGPoint(x: -1, y: 10), in: size))
        XCTAssertNil(month.day(under: CGPoint(x: 10, y: 600), in: size))
        XCTAssertNil(month.day(under: CGPoint(x: 10, y: 10), in: .zero))
    }

    func testEachDaySitsAtOneEndOfOnePieceAndTheWeeksEdgesDragNothing() throws {
        let grid = MonthGrid(month: month, entries: entries, state: CalendarState())
        let pieces = grid.bars.filter { $0.title == "Send the first issue" }
        XCTAssertEqual(pieces.map(\.row), [1, 2, 3, 4], "Friday 6 to Monday 23, under the week of 26 October")
        XCTAssertEqual(pieces.map(\.whenEnd), [.leading, nil, nil, nil])
        XCTAssertEqual(pieces.map(\.dueEnd), [nil, nil, nil, .trailing])
        XCTAssertEqual(pieces[0].key(at: .leading), .when)
        XCTAssertNil(pieces[0].key(at: .trailing), "The end of the week, not a day of the bud")
        XCTAssertNil(pieces[1].key(at: .leading))
        XCTAssertNil(pieces[1].key(at: .trailing))
        XCTAssertNil(pieces[3].key(at: .leading))
        XCTAssertEqual(pieces[3].key(at: .trailing), .due)
        // Both days in one week: the arrow leads and the flag ends the one piece.
        let onboarding = grid.bars.filter { $0.title == "Review the onboarding flow" }
        XCTAssertEqual(onboarding.map(\.whenEnd), [.leading, nil])
        XCTAssertEqual(onboarding.map(\.dueEnd), [nil, .trailing])
    }

    func testADueBeforeItsWhenSitsAtTheLeadingEnd() throws {
        var tree = Tree()
        let thread = tree.add("Launch", todo: false, under: rootID)
        let late = tree.add("Late start", todo: true, under: thread.id)
        tree.setWhen(late.id, date(2026, 11, 20))
        tree.setDue(late.id, date(2026, 11, 10))
        let grid = MonthGrid(month: month, entries: CalendarEntry.all(in: tree, calendar: calendar), state: CalendarState())
        let pieces = grid.bars.filter { $0.entry == late.id }
        XCTAssertEqual(pieces.map(\.row), [2, 3], "Tuesday 10 to Friday 20")
        XCTAssertEqual(pieces.first?.key(at: .leading), .due, "The flag leads")
        XCTAssertNil(pieces.first?.key(at: .trailing))
        XCTAssertEqual(pieces.last?.key(at: .trailing), .when, "The arrow ends")
        XCTAssertNil(pieces.last?.key(at: .leading))
    }

    func testMovingTheDueEndStretchesTheBarToTheDayUnderThePointer() throws {
        let issue = try issue(in: entries)
        let still = MonthGrid(month: month, entries: entries, state: CalendarState())
        // The due end over Friday 27: the bar reaches the end of that week's row.
        let drag = CalendarDrag(entry: issue.id, key: .due, point: CGPoint(x: 800, y: 420), over: date(2026, 11, 27))
        let moving = still.moving(drag)
        let pieces = moving.bars.filter { $0.entry == issue.id }
        XCTAssertEqual(pieces.map(\.row), [1, 2, 3, 4])
        XCTAssertEqual(pieces.last?.to, 4, "Friday")
        XCTAssertEqual(pieces.last?.dueLabel, "due 27 Nov")
        XCTAssertEqual(pieces.last?.dueEnd, .trailing)
        XCTAssertEqual(pieces.first?.from, 4, "The when end stays on Friday 6")
        XCTAssertTrue(pieces.first?.starts ?? false)
        XCTAssertEqual(moving.month, still.month)
        XCTAssertEqual(moving.state, still.state)
        XCTAssertEqual(moving.bars.filter { $0.entry != issue.id }, still.bars.filter { $0.entry != issue.id }, "No other bar moves")
        // The when end over Monday 2: the bar starts a cell earlier and keeps its due day.
        let earlier = CalendarDrag(entry: issue.id, key: .when, point: .zero, over: date(2026, 11, 2))
        let first = still.moving(earlier).bars.first { $0.entry == issue.id }
        XCTAssertEqual(first?.from, 0)
        XCTAssertEqual(first?.row, 1)
        // The when end onto the due day: an item with the flag, no bar.
        let together = CalendarDrag(entry: issue.id, key: .when, point: .zero, over: date(2026, 11, 23, 11))
        let joined = still.moving(together)
        XCTAssertTrue(joined.bars.filter { $0.entry == issue.id }.isEmpty)
        let item = joined.items.first { $0.entry == issue.id }
        XCTAssertEqual(item?.row, 4)
        XCTAssertEqual(item?.column, 0, "Monday 23")
        XCTAssertEqual(item?.isDue, true, "The due day wins the flag")
    }

    func testADragOffTheGridMovesNothing() throws {
        let issue = try issue(in: entries)
        let still = MonthGrid(month: month, entries: entries, state: CalendarState())
        let off = CalendarDrag(entry: issue.id, key: .due, point: CGPoint(x: -20, y: 0), over: nil)
        XCTAssertEqual(entries.moving(off, calendar: calendar), entries)
        XCTAssertEqual(entries.moving(nil, calendar: calendar), entries)
        XCTAssertEqual(still.moving(off), still, "Nothing is rebuilt while the pointer is off the grid")
    }

    func testADropOnTheHoursSnapsToTheQuarterAndKeepsTheLength() {
        let day = date(2026, 11, 3, 17)
        let slot = HourSlot.drop(on: day, at: 14 * 60 + 7, length: 45, calendar: calendar)
        XCTAssertEqual(slot, HourSlot(day: date(2026, 11, 3), start: 14 * 60, length: 45), "At midnight, the start snapped, its own length kept")
        XCTAssertEqual(slot.when(calendar: calendar), date(2026, 11, 3, 14))
        XCTAssertEqual(HourSlot.drop(on: day, at: 14 * 60 + 8, length: nil, calendar: calendar).start, 14 * 60 + 15)
        XCTAssertEqual(HourSlot.drop(on: day, at: 9 * 60 + 52, length: nil, calendar: calendar).length, 60, "An hour when it has none")
        XCTAssertEqual(HourSlot.drop(on: day, at: 24 * 60 + 10, length: nil, calendar: calendar).start, 23 * 60 + 45, "Kept inside the day")
        XCTAssertEqual(HourSlot.drop(on: day, at: -20, length: nil, calendar: calendar).start, 0)
    }

    func testAPointInTheWeeksHoursIsADayAndAMinute() throws {
        let week = CalendarDays.week(containing: now, now: now, entries: [], state: CalendarState(), calendar: calendar)
        XCTAssertEqual([week.firstHour, week.lastHour], [7, 21])
        // Tuesday's column, halfway down 07:00 to 21:00.
        let slot = try XCTUnwrap(week.slot(atX: 150, width: 700, fraction: 0.5, length: 30))
        XCTAssertEqual(slot, HourSlot(day: date(2026, 11, 3), start: 14 * 60, length: 30))
        XCTAssertEqual(week.slot(atX: 699, width: 700, fraction: 0, length: nil)?.day, date(2026, 11, 8), "Sunday")
        XCTAssertEqual(week.slot(atX: 0, width: 700, fraction: 1, length: nil)?.start, 21 * 60)
        XCTAssertNil(week.slot(atX: -1, width: 700, fraction: 0.5, length: nil), "In the labels")
        XCTAssertNil(week.slot(atX: 10, width: 700, fraction: 1.1, length: nil), "Below the hours")
        let day = CalendarDays.day(containing: now, now: now, entries: [], state: CalendarState(), calendar: calendar)
        XCTAssertEqual(day.slot(atX: 400, width: 500, fraction: 3.0 / 14, length: nil)?.start, 10 * 60)
    }

    func testAPointInTheDayColumnIsAMinuteOfItsDay() {
        let column = DayColumn(CalendarDays.day(containing: now, now: now, entries: [], state: CalendarState(), hours: DayHours(starts: 8, ends: 20), calendar: calendar))
        XCTAssertEqual(column.day, date(2026, 11, 3))
        XCTAssertEqual(column.slot(atFraction: 0.5, length: 20), HourSlot(day: date(2026, 11, 3), start: 14 * 60, length: 20))
        XCTAssertEqual(column.slot(atFraction: 0.27, length: nil)?.start, 11 * 60 + 15, "08:00 plus 194 minutes, to the quarter")
        XCTAssertNil(column.slot(atFraction: -0.01, length: nil))
    }

    func testATodoDroppedOnTheRailTakesTheQuarterUnderThePointerAndHalfAnHourWithNoLength() throws {
        let column = DayColumn(CalendarDays.day(containing: now, now: now, entries: [], state: CalendarState(), hours: DayHours(starts: 8, ends: 20), calendar: calendar))
        // 15:00 sits seven hours into the twelve the rail draws.
        let slot = try XCTUnwrap(column.railSlot(atFraction: 7.0 / 12, length: nil))
        XCTAssertEqual(slot, HourSlot(day: date(2026, 11, 3), start: 15 * 60, length: 30))
        XCTAssertEqual(column.railSlot(atFraction: 7.0 / 12, length: 90)?.length, 90, "A to-do keeps its own length")
        XCTAssertEqual(slot.when(calendar: calendar), date(2026, 11, 3, 15))
        XCTAssertEqual(RailLanding.makeTime(slot).hint(calendar: calendar), "Make time · 15:00, 30 min")
        XCTAssertNil(column.railSlot(atFraction: 1.2, length: nil), "Below the hours takes nothing")
    }

    func testABlockCarriedOffTheRailUnschedulesAndKeepsItsDay() throws {
        let issue = try issue(in: entries)
        let timed = CalendarEntry(
            id: issue.id, title: issue.title, thread: issue.thread, tone: issue.tone, when: date(2026, 11, 3), due: nil,
            whenAt: date(2026, 11, 3, 14), dueAt: nil, isDone: false, isRoutine: false, length: 60
        )
        let column = DayColumn(CalendarDays.day(containing: now, now: now, entries: [timed], state: CalendarState(), calendar: calendar))
        let entry = try XCTUnwrap(column.entries.first)
        XCTAssertEqual(column.landing(carrying: entry, by: 60, onRail: true), .move(HourSlot(day: date(2026, 11, 3), start: 15 * 60, length: 60)))
        XCTAssertNil(RailLanding.move(HourSlot(day: date(2026, 11, 3), start: 0, length: 60)).hint(calendar: calendar), "A move shows its ghost alone")
        let off = try XCTUnwrap(column.landing(carrying: entry, by: 60, onRail: false))
        XCTAssertEqual(off, .unschedule(day: date(2026, 11, 3)))
        XCTAssertEqual(off.hint(calendar: calendar), "Unschedule · stays on Tuesday")
    }

    func testTheHintSaysALengthInMinutesThenHours() {
        XCTAssertEqual(RailLanding.length(30), "30 min")
        XCTAssertEqual(RailLanding.length(60), "1h")
        XCTAssertEqual(RailLanding.length(90), "1h30")
    }

    func testABlocksBottomEdgeStretchesByTheQuarterAndNeverUnderOne() {
        XCTAssertEqual(HourSlot.stretched(60, by: 32), 90)
        XCTAssertEqual(HourSlot.stretched(60, by: -38), 15)
        XCTAssertEqual(HourSlot.stretched(30, by: -80), 15)
        XCTAssertEqual(HourSlot.stretched(45, by: 0), 45)
    }

    func testADropKeepsADueOnAnotherDayAndDropsTheTimeOfOneOnTheSameDay() {
        let slot = HourSlot(day: date(2026, 11, 3), start: 14 * 60, length: 90)
        XCTAssertEqual(slot.due(keeping: date(2026, 11, 3, 11), calendar: calendar), date(2026, 11, 3), "Before the start: the day stays, the time goes")
        XCTAssertEqual(slot.due(keeping: date(2026, 11, 3, 18), calendar: calendar), date(2026, 11, 3), "After it too, so the block runs for its length")
        XCTAssertEqual(slot.due(keeping: date(2026, 11, 3), calendar: calendar), date(2026, 11, 3))
        XCTAssertEqual(slot.due(keeping: date(2026, 11, 5, 18), calendar: calendar), date(2026, 11, 5, 18), "Another day is untouched")
        XCTAssertNil(slot.due(keeping: nil, calendar: calendar))
        // The block then runs from the start for the length.
        var tree = Tree()
        let area = tree.add("Launch", todo: false, under: rootID)
        let todo = tree.add("Proof the issue", todo: true, under: area.id)
        tree.setWhen(todo.id, slot.when(calendar: calendar))
        tree.setLength(todo.id, slot.length)
        tree.setDue(todo.id, slot.due(keeping: date(2026, 11, 3, 11), calendar: calendar))
        let plan = CalendarDays.day(containing: now, now: now, entries: CalendarEntry.all(in: tree, calendar: calendar), state: CalendarState(), calendar: calendar)
        let block = plan.blocks.first { $0.entry == todo.id }
        XCTAssertEqual(block.map { [$0.start, $0.end] }, [14 * 60, 15 * 60 + 30])
    }

    func testOnlyAToDoWhoseLengthEndsItsBlockStretches() {
        var tree = Tree()
        let area = tree.add("Launch", todo: false, under: rootID)
        let todo = tree.add("Proof the issue", todo: true, under: area.id)
        func stretches() -> Bool { tree.bud(todo.id)!.stretches(calendar: calendar) }
        XCTAssertFalse(stretches(), "No when")
        tree.setWhen(todo.id, date(2026, 11, 3))
        XCTAssertFalse(stretches(), "A day with no time")
        tree.setWhen(todo.id, date(2026, 11, 3, 14))
        XCTAssertTrue(stretches())
        tree.setDue(todo.id, date(2026, 11, 3, 16))
        XCTAssertFalse(stretches(), "The due's time ends the block")
        tree.setDue(todo.id, date(2026, 11, 3))
        XCTAssertTrue(stretches(), "A due day alone ends nothing")
        let note = tree.add("Notes", todo: false, under: area.id)
        tree.setWhen(note.id, date(2026, 11, 3, 14))
        XCTAssertFalse(tree.bud(note.id)!.stretches(calendar: calendar))
    }

    /// A to-do in the week's hours on Tuesday 3 November, 14:00 for 45 minutes, and the week.
    private func timedWeek() throws -> (CalendarDays, CalendarDays.Block, Tree, UUID) {
        var tree = Tree()
        let area = tree.add("Launch", todo: false, under: rootID)
        let todo = tree.add("Proof the issue", todo: true, under: area.id)
        tree.setWhen(todo.id, date(2026, 11, 3, 14))
        tree.setLength(todo.id, 45)
        let week = CalendarDays.week(containing: now, now: now, entries: CalendarEntry.all(in: tree, calendar: calendar), state: CalendarState(), calendar: calendar)
        return (week, try XCTUnwrap(week.blocks.first { $0.entry == todo.id }), tree, todo.id)
    }

    func testABlocksBodyMovesByTheQuarterAndTheColumnKeepingItsLength() throws {
        let (week, block, _, _) = try timedWeek()
        XCTAssertEqual([block.column, block.start, block.end], [1, 14 * 60, 14 * 60 + 45])
        // Columns 100 points wide, a point a minute.
        func slot(_ x: CGFloat, _ y: CGFloat) -> HourSlot? { week.slot(moving: block, by: CGSize(width: x, height: y), columnWidth: 100, perMinute: 1) }
        XCTAssertEqual(slot(0, 0), HourSlot(day: date(2026, 11, 3), start: 14 * 60, length: 45), "Where it is")
        XCTAssertEqual(slot(20, 68), HourSlot(day: date(2026, 11, 3), start: 15 * 60 + 15, length: 45), "68 minutes down, to the quarter")
        XCTAssertEqual(slot(160, -58), HourSlot(day: date(2026, 11, 5), start: 13 * 60, length: 45), "Two columns on")
        XCTAssertEqual(slot(-900, 0)?.day, date(2026, 11, 2), "Kept to the first day shown")
        XCTAssertEqual(slot(900, 0)?.day, date(2026, 11, 8), "And the last")
        XCTAssertEqual(slot(0, 900)?.start, 23 * 60 + 45, "Kept inside the day")
        XCTAssertNil(week.slot(moving: block, by: .zero, columnWidth: 0, perMinute: 1))
    }

    func testABlocksBodyMovesDownTheDayColumn() throws {
        let (_, _, tree, id) = try timedWeek()
        let column = DayColumn(CalendarDays.day(containing: now, now: now, entries: CalendarEntry.all(in: tree, calendar: calendar), state: CalendarState(), hours: DayHours(starts: 8, ends: 20), calendar: calendar))
        let entry = try XCTUnwrap(column.entries.first { $0.block.entry == id })
        XCTAssertEqual(column.slot(moving: entry, by: -128), HourSlot(day: date(2026, 11, 3), start: 11 * 60 + 45, length: 45))
        XCTAssertEqual(column.slot(moving: entry, by: 7), HourSlot(day: date(2026, 11, 3), start: 14 * 60, length: 45))
        XCTAssertEqual(column.slot(moving: entry, by: 500)?.start, 19 * 60 + 15, "Kept inside the hours drawn, its end at 20:00")
        XCTAssertEqual(column.slot(moving: entry, by: -500)?.start, 8 * 60)
    }

    func testOnlyAToDoWithItsOwnTimeMovesByTheHour() {
        var tree = Tree()
        let area = tree.add("Launch", todo: false, under: rootID)
        let todo = tree.add("Proof the issue", todo: true, under: area.id)
        func moves() -> Bool { tree.bud(todo.id)!.movesByHour(calendar: calendar) }
        XCTAssertFalse(moves(), "No when, as a routine shown on its stamp")
        tree.setWhen(todo.id, date(2026, 11, 3))
        XCTAssertFalse(moves(), "A day with no time")
        tree.setWhen(todo.id, date(2026, 11, 3, 14))
        XCTAssertTrue(moves())
        tree.setDue(todo.id, date(2026, 11, 3, 16))
        XCTAssertTrue(moves(), "A due that ends the block does not hold it")
        let note = tree.add("Notes", todo: false, under: area.id)
        tree.setWhen(note.id, date(2026, 11, 3, 14))
        XCTAssertFalse(tree.bud(note.id)!.movesByHour(calendar: calendar))
    }

    func testABarsBodyCarriesBothDaysByWholeDays() throws {
        let issue = try issue(in: entries)
        let drag = CalendarDrag(entry: issue.id, key: .when, point: .zero, over: date(2026, 11, 12, 8), from: date(2026, 11, 9, 20))
        XCTAssertEqual(drag.days(calendar: calendar), 3)
        let moved = try self.issue(in: entries.moving(drag, calendar: calendar))
        func day(_ date: Date?) -> Date? { calendar.date(byAdding: .day, value: 3, to: date ?? .distantPast) }
        XCTAssertEqual(moved.when, day(issue.when))
        XCTAssertEqual(moved.due, day(issue.due))
        XCTAssertEqual(moved.whenAt, day(issue.whenAt))
        XCTAssertEqual(moved.dueAt, day(issue.dueAt))
        XCTAssertNil(CalendarDrag(entry: issue.id, key: .when, point: .zero, over: nil, from: date(2026, 11, 9)).days(calendar: calendar))
        XCTAssertNil(CalendarDrag(entry: issue.id, key: .when, point: .zero, over: date(2026, 11, 9)).days(calendar: calendar), "An end moves one day")
        // The day said and lit is where the bud's when lands, not the day under the pointer.
        let grid = MonthGrid(month: month, entries: entries, state: CalendarState())
        let landing = try XCTUnwrap(grid.landing(drag))
        XCTAssertEqual(landing.key, .when)
        XCTAssertEqual(landing.day, day(issue.when))
        let end = CalendarDrag(entry: issue.id, key: .due, point: .zero, over: date(2026, 11, 20))
        XCTAssertEqual(grid.landing(end)?.day, date(2026, 11, 20))
        XCTAssertEqual(DateKey.moved(date(2026, 11, 9, 7, 30), byDays: -2, calendar: calendar), date(2026, 11, 7, 7, 30))
    }

    /// An area with a project inside (a to-do holding a to-do), a document and a done to-do.
    private func things() -> (tree: Tree, area: UUID, project: UUID, document: UUID, done: UUID) {
        var tree = Tree()
        let area = tree.add("Launch", todo: false, under: rootID)
        let project = tree.add("Welcome series", todo: true, under: area.id)
        tree.setEmoji(project.id, "📬")
        _ = tree.add("Write the second email", todo: true, under: project.id)
        let document = tree.add("Style guide", todo: false, under: area.id)
        let done = tree.add("Pick a name", todo: true, under: area.id)
        tree.toggle(done.id)
        return (tree, area.id, project.id, document.id, done.id)
    }

    func testAProjectDroppedOnTheRailMakesOneTodoForAnHourThatLinksToItAndStaysPut() throws {
        var (tree, area, project, _, _) = things()
        let drop = try XCTUnwrap(RailDrop.read(project.uuidString, in: tree, vaultFolder: nil))
        XCTAssertEqual(drop, .makeTime(.bud(project), name: "Welcome series"), "Named without its emoji")
        let column = DayColumn(CalendarDays.day(containing: now, now: now, entries: [], state: CalendarState(), hours: DayHours(starts: 8, ends: 20), calendar: calendar))
        // 17:00 sits nine hours into the twelve the rail draws.
        let slot = try XCTUnwrap(column.railSlot(atFraction: 9.0 / 12, length: drop.length))
        XCTAssertEqual(slot, HourSlot(day: date(2026, 11, 3), start: 17 * 60, length: 60))
        XCTAssertEqual(RailLanding.makeTime(slot, for: drop.name).hint(calendar: calendar), "Make time for Welcome series · 17:00, 1h")
        XCTAssertEqual(RailLanding.makeTime(slot, for: drop.name).touchHint, "Make time · 17:00")

        let before = tree.walk(under: rootID).count
        let insideBefore = tree.todosInside(project).map(\.id)
        let made = try XCTUnwrap(tree.makeTime(for: .bud(project), named: "Welcome series", in: slot, calendar: calendar))
        XCTAssertEqual(tree.walk(under: rootID).count + tree.children(of: inboxID).count - 1, before, "One to-do, in the Inbox")
        XCTAssertEqual(made.parent, inboxID)
        XCTAssertTrue(made.isTodo)
        XCTAssertEqual(made.text, "Welcome series")
        XCTAssertEqual(made.when, date(2026, 11, 3, 17))
        XCTAssertEqual(made.length, 60)
        XCTAssertEqual(tree.madeTime(for: made.id), .bud(project))
        XCTAssertEqual(tree.resolve(BudLinks.parse(made.body).first?.target ?? ""), project, "The shared title is named by its path")
        // The project is not moved and not held inside the new to-do.
        XCTAssertEqual(tree.bud(project)?.parent, area)
        XCTAssertEqual(tree.todosInside(project).map(\.id), insideBefore)
        XCTAssertTrue(tree.todosInside(made.id).isEmpty, "Not a to-do inside: checking it closes nothing else")
        tree.toggle(made.id)
        XCTAssertEqual(tree.bud(made.id)?.isDone, true)
        XCTAssertEqual(tree.bud(project)?.isDone, false, "The project stays open")

        let mark = try XCTUnwrap(MadeTimeMark(made.id, in: tree))
        XCTAssertEqual(mark.emoji, "📬")
        XCTAssertEqual(mark.line, "links to the project")
    }

    func testAFileDroppedOnTheRailMakesATodoThatHoldsItsPath() throws {
        var tree = things().tree
        let vault = URL(fileURLWithPath: "/vault")
        let inside = vault.appendingPathComponent("Launch/Media kit.pdf").absoluteString
        let drop = try XCTUnwrap(RailDrop.read(inside, in: tree, vaultFolder: vault))
        XCTAssertEqual(drop, .makeTime(.file("Launch/Media kit.pdf"), name: "Media kit.pdf"), "Its path in the vault")
        XCTAssertEqual(drop.length, 60)
        let outside = URL(fileURLWithPath: "/elsewhere/Press photo.png").absoluteString
        XCTAssertEqual(RailDrop.read(outside, in: tree, vaultFolder: vault), .makeTime(.file("/elsewhere/Press photo.png"), name: "Press photo.png"))

        let slot = HourSlot(day: date(2026, 11, 3), start: 15 * 60, length: 60)
        let made = try XCTUnwrap(tree.makeTime(for: .file("Launch/Media kit.pdf"), named: "Media kit.pdf", in: slot, calendar: calendar))
        XCTAssertEqual(made.body, "[Media kit.pdf](<Launch/Media kit.pdf>)\n")
        XCTAssertEqual(made.when, date(2026, 11, 3, 15))
        XCTAssertEqual(tree.madeTime(for: made.id), .file("Launch/Media kit.pdf"))
        XCTAssertEqual(MadeTimeMark(made.id, in: tree)?.line, "links to the file")
        XCTAssertNil(MadeTimeMark(made.id, in: tree)?.emoji)
    }

    func testAFileRowDragsByItsVaultPathWhichOnlyTheRailTakes() throws {
        var tree = things().tree
        let text = VaultFileDrag.text("Launch/Media kit.pdf")
        XCTAssertNil(PageDropItem(text), "A page or a folder does not take it as a file from outside")
        XCTAssertEqual(RailDrop.read(text, in: tree, vaultFolder: nil), .makeTime(.file("Launch/Media kit.pdf"), name: "Media kit.pdf"))
        XCTAssertNil(RailDrop.read(VaultFileDrag.text(""), in: tree, vaultFolder: nil))
        // Any file the rail takes keeps its mark: no extension, or a Markdown file no bud is.
        let slot = HourSlot(day: date(2026, 11, 3), start: 15 * 60, length: 60)
        for path in ["Makefile", "LICENSE", "Launch/Press notes.md"] {
            let drop = try XCTUnwrap(RailDrop.read(VaultFileDrag.text(path), in: tree, vaultFolder: nil))
            guard case .makeTime(let thing, let name) = drop else { return XCTFail(path) }
            let made = try XCTUnwrap(tree.makeTime(for: thing, named: name, in: slot, calendar: calendar))
            XCTAssertEqual(tree.madeTime(for: made.id), .file(path), path)
            XCTAssertEqual(MadeTimeMark(made.id, in: tree)?.line, "links to the file", path)
        }
    }

    func testABudNamedByAnEmojiAloneGivesTheEmojiAsTheName() throws {
        var tree = things().tree
        let area = try XCTUnwrap(tree.children(of: rootID).first)
        let lone = tree.add("📬", todo: false, under: area.id)
        XCTAssertEqual(RailDrop.read(lone.id.uuidString, in: tree, vaultFolder: nil)?.name, "📬")
        let kept = tree.add("", todo: false, under: area.id)
        tree.setEmoji(kept.id, "🗂️")
        XCTAssertEqual(RailDrop.read(kept.id.uuidString, in: tree, vaultFolder: nil)?.name, "🗂️", "Its own emoji stands in")
        let blank = tree.add(" ", todo: false, under: area.id)
        XCTAssertNil(RailDrop.read(blank.id.uuidString, in: tree, vaultFolder: nil), "No name to give, so no ghost")
    }

    func testTheRailReadsWhatEachDragCarries() throws {
        let (tree, area, _, document, done) = things()
        let todo = try XCTUnwrap(tree.children(of: area).first { $0.text == "Welcome series" }.flatMap { tree.children(of: $0.id).first })
        XCTAssertEqual(RailDrop.read(todo.id.uuidString, in: tree, vaultFolder: nil), .schedule(todo.id, length: nil))
        XCTAssertEqual(RailDrop.read(todo.id.uuidString, in: tree, vaultFolder: nil)?.length, 30, "A to-do keeps its half hour")
        XCTAssertNil(RailDrop.read(todo.id.uuidString, in: tree, vaultFolder: nil)?.name)
        XCTAssertEqual(RailDrop.read(area.uuidString, in: tree, vaultFolder: nil), .makeTime(.bud(area), name: "Launch"))
        XCTAssertEqual(RailDrop.read(document.uuidString, in: tree, vaultFolder: nil), .makeTime(.bud(document), name: "Style guide"))
        XCTAssertNil(RailDrop.read(done.uuidString, in: tree, vaultFolder: nil), "A done to-do")
        XCTAssertNil(RailDrop.read(inboxID.uuidString, in: tree, vaultFolder: nil), "A place with no page")
        XCTAssertNil(RailDrop.read(UUID().uuidString, in: tree, vaultFolder: nil))
        XCTAssertNil(RailDrop.read("A line of text", in: tree, vaultFolder: nil))
        // A to-do holding to-dos linked from elsewhere, as the New to-do sheet makes one, is
        // scheduled as the Calendar's hours schedule it.
        var linked = tree
        let holder = linked.add("Money hour", todo: true, under: inboxID)
        XCTAssertTrue(linked.linkTodo(holder.id, to: todo.id))
        XCTAssertFalse(linked.todosInside(holder.id).isEmpty)
        XCTAssertEqual(RailDrop.read(holder.id.uuidString, in: linked, vaultFolder: nil), .schedule(holder.id, length: nil))
    }

    func testTheRailMarksATodoMadeForAThingAndNoOther() throws {
        var (tree, area, project, document, _) = things()
        let slot = HourSlot(day: date(2026, 11, 3), start: 11 * 60, length: 60)
        let forArea = try XCTUnwrap(tree.makeTime(for: .bud(area), named: "Launch", in: slot, calendar: calendar))
        let forDocument = try XCTUnwrap(tree.makeTime(for: .bud(document), named: "Style guide", in: slot, calendar: calendar))
        XCTAssertEqual(MadeTimeMark(forArea.id, in: tree)?.line, "links to the area")
        XCTAssertEqual(MadeTimeMark(forDocument.id, in: tree)?.line, "links to the document")
        XCTAssertEqual(MadeTimeMark(forDocument.id, in: tree)?.symbol, "doc.text")
        // A to-do whose body only mentions a link, or lists it, makes time for nothing.
        let plain = tree.add("Proof the issue", todo: true, under: area)
        tree.setBody(plain.id, "Read [[Style guide]] first.\n")
        XCTAssertNil(tree.madeTime(for: plain.id))
        tree.setBody(plain.id, "- [[Welcome series]]\n")
        XCTAssertNil(tree.madeTime(for: plain.id))
        tree.setBody(plain.id, "[[No such page]]\n")
        XCTAssertNil(tree.madeTime(for: plain.id))
        // A bare link to a plain to-do is no time made for a thing.
        let other = tree.add("Proof the second issue", todo: true, under: area)
        tree.setBody(plain.id, "[[Proof the second issue]]\n")
        XCTAssertNil(tree.madeTime(for: plain.id))
        XCTAssertNil(MadeTimeMark(plain.id, in: tree))
        _ = other
        XCTAssertNil(tree.makeTime(for: .bud(UUID()), named: "Gone", in: slot, calendar: calendar))
        XCTAssertNil(tree.makeTime(for: .bud(project), named: "  ", in: slot, calendar: calendar))
        // The column reads the marks once.
        let column = DayColumn(
            CalendarDays.day(containing: now, now: now, entries: CalendarEntry.all(in: tree, calendar: calendar), state: CalendarState(), calendar: calendar),
            tree: tree
        )
        XCTAssertEqual(column.marks[forArea.id]?.line, "links to the area")
        XCTAssertNil(column.marks[plain.id])
    }

    func testAKeyDrawsWithItsSymbol() {
        XCTAssertEqual(DateKey.when.symbol, "arrow.right")
        XCTAssertEqual(DateKey.due.symbol, "flag")
        XCTAssertEqual(DateKey.allCases.map(\.rawValue), ["when", "due"], "The front matter keys")
    }
}

#if canImport(SwiftUI)
/// The store's one step for a drag: the day written to the file, nothing else changed, and the
/// toast whose Undo puts it back.
@MainActor
final class CalendarDragStoreTests: XCTestCase {
    /// The device's own calendar with the board's locale, so the toast's day reads "27 Nov".
    private var calendar: Calendar {
        var c = Calendar.current
        c.locale = Locale(identifier: "en_GB")
        return c
    }

    private func loaded(_ tree: Tree = Tree.seedAsMade()) async -> (BudStore, MemoryVault) {
        let vault = MemoryVault(tree: tree)
        let store = BudStore(vault: vault, devices: DeviceStore(peers: MemoryPeers(now: { Date() }), calendar: calendar))
        await store.reload()
        return (store, vault)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: hour, minute: minute))!
    }

    /// Waits for an undo, which runs on its own task, to reach the tree and the vault.
    private func settled(_ store: BudStore, until done: @escaping @MainActor () -> Bool) async {
        for _ in 0..<100 where !done() { await Task.yield() }
        await store.settle()
    }

    func testDraggingABarsEndWritesOnlyThatDayAndUndoPutsItBack() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let issue = try XCTUnwrap(store.add("Send the first issue", todo: true, under: thread.id))
        store.setWhen(issue.id, date(2026, 11, 6, 9, 30))
        store.setDue(issue.id, date(2026, 11, 23, 17))
        store.setBody(issue.id, "Three stories and a note from the editor.")
        store.addTag(issue.id, "launch")
        await store.settle()
        let before = try await vault.text(issue.id.uuidString)
        XCTAssertTrue(before.contains("when: 2026-11-06\n"), before)
        XCTAssertTrue(before.contains("due: 2026-11-23\n"), before)

        store.moveDate(.due, of: issue.id, to: date(2026, 11, 27))
        await store.settle()
        let after = try await vault.text(issue.id.uuidString)
        XCTAssertEqual(after, before.replacingOccurrences(of: "due: 2026-11-23\n", with: "due: 2026-11-27\n"), "Only the due key changes")
        XCTAssertEqual(store.tree.bud(issue.id)?.due, date(2026, 11, 27, 17), "The time of day stays")
        XCTAssertEqual(store.tree.bud(issue.id)?.when, date(2026, 11, 6, 9, 30))
        XCTAssertEqual(store.toasts.current?.action.message, "Made Send the first issue due 27 Nov")
        XCTAssertEqual(store.toasts.current?.action.systemImage, "flag")

        store.toasts.undo()
        await settled(store) { store.tree.bud(issue.id)?.due == self.date(2026, 11, 23, 17) }
        let restored = try await vault.text(issue.id.uuidString)
        XCTAssertEqual(restored, before)
        XCTAssertNil(store.toasts.current, "Undo takes the toast with it")

        store.moveDate(.when, of: issue.id, to: date(2026, 11, 2, 23))
        await store.settle()
        let earlier = try await vault.text(issue.id.uuidString)
        XCTAssertEqual(earlier, before.replacingOccurrences(of: "when: 2026-11-06\n", with: "when: 2026-11-02\n"), "Only the when key changes")
        XCTAssertEqual(store.tree.bud(issue.id)?.when, date(2026, 11, 2, 9, 30))
        XCTAssertEqual(store.toasts.current?.action.message, "Scheduled Send the first issue for 2 Nov")
        XCTAssertEqual(store.toasts.current?.action.systemImage, "calendar")
    }

    func testDraggingAnItemMovesItsOneDay() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let walk = try XCTUnwrap(store.add("A walk before the first meeting", todo: false, under: thread.id))
        store.setWhen(walk.id, date(2026, 11, 3, 7))
        await store.settle()
        let before = try await vault.text(walk.id.uuidString)
        XCTAssertEqual(before, "---\nwhen: 2026-11-03\n---\n")

        store.moveDate(.when, of: walk.id, to: date(2026, 11, 14))
        await store.settle()
        let moved = try await vault.text(walk.id.uuidString)
        XCTAssertEqual(moved, "---\nwhen: 2026-11-14\n---\n", "The one day moves and no due appears")
        XCTAssertEqual(store.tree.bud(walk.id)?.when, date(2026, 11, 14, 7))
        XCTAssertNil(store.tree.bud(walk.id)?.due)
        XCTAssertEqual(store.toasts.current?.action.message, "Scheduled A walk before the first meeting for 14 Nov")

        store.toasts.undo()
        await settled(store) { store.tree.bud(walk.id)?.when == self.date(2026, 11, 3, 7) }
        let restored = try await vault.text(walk.id.uuidString)
        XCTAssertEqual(restored, before)

        store.moveDate(.due, of: walk.id, to: date(2026, 11, 20))
        await store.settle()
        let unchanged = try await vault.text(walk.id.uuidString)
        XCTAssertEqual(unchanged, before, "A day the bud does not have cannot be dragged")
    }

    func testDraggingARoutineOffItsStampedDayGivesItAWhenAndUndoTakesItAway() async throws {
        var tree = Tree.seedAsMade()
        let thread = try XCTUnwrap(tree.children(of: rootID).first)
        let key = Tree.stampKey("Weekly review", at: date(2026, 11, 16, 9))
        tree.plant("Weekly review", todo: true, under: thread.id, from: key)
        let (store, vault) = await loaded(tree)
        let review = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.from == key })
        XCTAssertNil(review.when, "Shown on its stamped day, with no when of its own")
        let before = try await vault.text(review.id.uuidString)
        XCTAssertFalse(before.contains("when:"), before)

        store.moveDate(.when, of: review.id, to: date(2026, 11, 18))
        await store.settle()
        let given = try await vault.text(review.id.uuidString)
        XCTAssertTrue(given.contains("when: 2026-11-18\n"), given)
        XCTAssertEqual(given.replacingOccurrences(of: "when: 2026-11-18\n", with: ""), before, "The when key alone is added")
        XCTAssertEqual(store.tree.bud(review.id)?.when, date(2026, 11, 18, 9), "Two days on from the stamp, at its time")
        XCTAssertEqual(store.toasts.current?.action.message, "Scheduled Weekly review for 18 Nov")

        store.toasts.undo()
        await settled(store) { store.tree.bud(review.id)?.when == nil }
        let restored = try await vault.text(review.id.uuidString)
        XCTAssertEqual(restored, before, "Back on its stamped day with no when")
    }

    func testADropOnTheSameDayChangesNothingAndSaysNothing() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let issue = try XCTUnwrap(store.add("Send the first issue", todo: true, under: thread.id))
        store.setDue(issue.id, date(2026, 11, 23, 17))
        await store.settle()
        let before = try await vault.text(issue.id.uuidString)
        store.toasts.dismiss()
        store.moveDate(.due, of: issue.id, to: date(2026, 11, 23, 8))
        await store.settle()
        let unchanged = try await vault.text(issue.id.uuidString)
        XCTAssertEqual(unchanged, before)
        XCTAssertEqual(store.tree.bud(issue.id)?.due, date(2026, 11, 23, 17))
        XCTAssertNil(store.toasts.current)
    }

    func testDraggingABlocksBodyKeepsItsLengthAndUndoPutsItBack() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let todo = try XCTUnwrap(store.add("Proof the issue", todo: true, under: thread.id))
        store.setWhen(todo.id, date(2026, 11, 3, 14))
        store.setLength(todo.id, 45)
        await store.settle()
        store.move(todo.id, to: HourSlot(day: date(2026, 11, 4), start: 9 * 60 + 30, length: 30))
        await store.settle()
        XCTAssertEqual(store.tree.bud(todo.id)?.when, date(2026, 11, 4, 9, 30))
        XCTAssertEqual(store.tree.bud(todo.id)?.length, 45, "Its own length, not the one drawn")
        store.toasts.undo()
        await settled(store) { store.tree.bud(todo.id)?.when == self.date(2026, 11, 3, 14) }
        XCTAssertEqual(store.tree.bud(todo.id)?.length, 45)

        // No length stays no length; a due that ends the block moves with it.
        let read = try XCTUnwrap(store.add("Read the proofs", todo: true, under: thread.id))
        store.setWhen(read.id, date(2026, 11, 3, 10))
        store.setDue(read.id, date(2026, 11, 3, 11, 30))
        await store.settle()
        let before = try await vault.text(read.id.uuidString)
        store.move(read.id, to: HourSlot(day: date(2026, 11, 3), start: 13 * 60, length: 90))
        await store.settle()
        XCTAssertEqual(store.tree.bud(read.id)?.when, date(2026, 11, 3, 13))
        XCTAssertEqual(store.tree.bud(read.id)?.due, date(2026, 11, 3, 14, 30))
        XCTAssertNil(store.tree.bud(read.id)?.length)
        store.toasts.undo()
        await settled(store) { store.tree.bud(read.id)?.due == self.date(2026, 11, 3, 11, 30) }
        let restored = try await vault.text(read.id.uuidString)
        XCTAssertEqual(restored, before)
    }

    func testDraggingARoutinesBarDrawnFromItsDueMovesOnlyTheDue() async throws {
        var tree = Tree.seedAsMade()
        let thread = try XCTUnwrap(tree.children(of: rootID).first)
        let key = Tree.stampKey("Weekly review", at: date(2026, 11, 16, 9))
        tree.plant("Weekly review", todo: true, under: thread.id, from: key)
        let (store, _) = await loaded(tree)
        let review = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.from == key })
        store.setDue(review.id, date(2026, 11, 20, 17))
        await store.settle()
        store.moveDates(of: review.id, byDays: 2)
        await store.settle()
        XCTAssertNil(store.tree.bud(review.id)?.when, "No when from the stamp")
        XCTAssertEqual(store.tree.bud(review.id)?.due, date(2026, 11, 22, 17))
    }

    func testUnschedulingKeepsTheDayAndTakesTheTimeAndLength() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let todo = try XCTUnwrap(store.add("Proof the issue", todo: true, under: thread.id))
        store.setWhen(todo.id, date(2026, 11, 3, 14))
        store.setLength(todo.id, 45)
        await store.settle()
        let before = try await vault.text(todo.id.uuidString)

        XCTAssertTrue(store.unschedule(todo.id))
        await store.settle()
        XCTAssertEqual(store.tree.bud(todo.id)?.when, date(2026, 11, 3))
        XCTAssertNil(store.tree.bud(todo.id)?.length)
        XCTAssertEqual(store.toasts.current?.action.message, "Took the time off Proof the issue")
        XCTAssertFalse(store.unschedule(todo.id), "Nothing left to take")

        store.toasts.undo()
        await settled(store) { store.tree.bud(todo.id)?.length == 45 }
        XCTAssertEqual(store.tree.bud(todo.id)?.when, date(2026, 11, 3, 14))
        let restored = try await vault.text(todo.id.uuidString)
        XCTAssertEqual(restored, before)
    }

    func testATodoDroppedOnTheRailGetsThatTimeAndHalfAnHour() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let todo = try XCTUnwrap(store.add("Proof the issue", todo: true, under: thread.id))
        let column = DayColumn(store.dayColumn(on: date(2026, 11, 3), hours: DayHours(starts: 8, ends: 20)))
        let slot = try XCTUnwrap(column.railSlot(atFraction: 7.0 / 12, length: store.tree.bud(todo.id)?.length))
        XCTAssertTrue(store.schedule(todo.id, in: slot))
        await store.settle()
        XCTAssertEqual(store.tree.bud(todo.id)?.when, date(2026, 11, 3, 15))
        XCTAssertEqual(store.tree.bud(todo.id)?.length, 30)
        let saved = try await vault.text(todo.id.uuidString)
        XCTAssertTrue(saved.contains("length: 30"), saved)
    }

    func testABlockDroppedOffTheRailLosesItsTimeAndKeepsItsDay() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let todo = try XCTUnwrap(store.add("Proof the issue", todo: true, under: thread.id))
        store.setWhen(todo.id, date(2026, 11, 3, 14))
        store.setLength(todo.id, 60)
        await store.settle()
        let column = DayColumn(store.dayColumn(on: date(2026, 11, 3)))
        let entry = try XCTUnwrap(column.entries.first { $0.block.entry == todo.id })
        guard case .unschedule? = column.landing(carrying: entry, by: 0, onRail: false) else { return XCTFail("Off the rail unschedules") }
        XCTAssertTrue(store.unschedule(todo.id))
        await store.settle()
        XCTAssertEqual(store.tree.bud(todo.id)?.when, date(2026, 11, 3))
        XCTAssertNil(store.tree.bud(todo.id)?.length)
    }

    func testDraggingABarsBodyMovesBothDaysAndUndoPutsThemBack() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let issue = try XCTUnwrap(store.add("Send the first issue", todo: true, under: thread.id))
        store.setWhen(issue.id, date(2026, 11, 6, 9, 30))
        store.setDue(issue.id, date(2026, 11, 23, 17))
        await store.settle()
        let before = try await vault.text(issue.id.uuidString)

        store.moveDates(of: issue.id, byDays: 4)
        await store.settle()
        XCTAssertEqual(store.tree.bud(issue.id)?.when, date(2026, 11, 10, 9, 30))
        XCTAssertEqual(store.tree.bud(issue.id)?.due, date(2026, 11, 27, 17))
        XCTAssertEqual(store.toasts.current?.action.message, "Moved Send the first issue to 10 Nov")

        store.toasts.undo()
        await settled(store) { store.tree.bud(issue.id)?.due == self.date(2026, 11, 23, 17) }
        XCTAssertEqual(store.tree.bud(issue.id)?.when, date(2026, 11, 6, 9, 30))
        let restored = try await vault.text(issue.id.uuidString)
        XCTAssertEqual(restored, before)
    }

    func testAProjectDroppedOnTheRailPlantsOneLinkedTodoAndUndoTakesItAway() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let project = try XCTUnwrap(store.add("Welcome series", todo: true, under: thread.id))
        _ = try XCTUnwrap(store.add("Write the second email", todo: true, under: project.id))
        await store.settle()
        let projectBefore = try await vault.text(project.id.uuidString)
        let slot = HourSlot(day: date(2026, 11, 3), start: 17 * 60, length: 60)
        let made = try XCTUnwrap(store.makeTime(for: .bud(project.id), named: "Welcome series", in: slot))
        await store.settle()
        XCTAssertEqual(store.tree.bud(made.id)?.parent, inboxID)
        XCTAssertEqual(store.tree.bud(made.id)?.when, date(2026, 11, 3, 17))
        XCTAssertEqual(store.tree.bud(made.id)?.length, 60)
        XCTAssertEqual(store.tree.madeTime(for: made.id), .bud(project.id))
        let saved = try await vault.text(made.id.uuidString)
        XCTAssertTrue(saved.contains("length: 60"), saved)
        XCTAssertTrue(saved.contains("[["), saved)
        let projectAfter = try await vault.text(project.id.uuidString)
        XCTAssertEqual(projectAfter, projectBefore, "The project is not touched")
        XCTAssertEqual(store.tree.bud(project.id)?.parent, thread.id)

        store.toasts.undo()
        await settled(store) { store.tree.bud(made.id) == nil }
        XCTAssertNil(store.tree.bud(made.id))
    }

    func testTheMonthDrawsTheBudWhereADragWouldDropItAndWritesNothing() throws {
        let clock: @Sendable () -> Date = { Tree.stillNow }
        let devices = DeviceStore(peers: MemoryPeers(now: clock), now: clock)
        let fixed = BudStore.asMade(devices: devices)
        defer { fixed.calendarState = CalendarState() }
        let thread = try XCTUnwrap(fixed.tree.children(of: rootID).first)
        let issue = try XCTUnwrap(fixed.add("Send the first issue", todo: true, under: thread.id))
        let day: TimeInterval = 86_400
        let due = fixed.now.addingTimeInterval(20 * day)
        fixed.setWhen(issue.id, fixed.now.addingTimeInterval(3 * day))
        fixed.setDue(issue.id, due)
        fixed.calendarState = CalendarState()
        let grid = fixed.monthGrid
        let still = grid.bars.filter { $0.entry == issue.id }
        let drag = CalendarDrag(entry: issue.id, key: .due, point: .zero, over: fixed.now.addingTimeInterval(27 * day))
        let moving = grid.moving(drag).bars.filter { $0.entry == issue.id }
        XCTAssertEqual(moving.count, still.count + 1, "One more week's row")
        XCTAssertEqual(fixed.monthGrid.bars.filter { $0.entry == issue.id }, still, "The grid itself is as it was")
        XCTAssertEqual(fixed.tree.bud(issue.id)?.due, due, "A preview writes nothing")
        XCTAssertNil(fixed.toasts.current)
    }
}
#endif
