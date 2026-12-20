import XCTest
@testable import BudKit

/// Today's page as the tree answers it: only the to-dos whose `when` is today, Left from, and
/// where File can put a to-do.
final class DayPageTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// 30 November 2026, a Monday, at 14:32.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14, minute: 32))!
    }

    private func day(_ offset: Int, hour: Int = 0) -> Date {
        let start = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
        return calendar.date(byAdding: .hour, value: hour, to: start)!
    }

    /// The seed with no `when` anywhere, and four to-dos: today, today at nine (passed by now),
    /// yesterday, and tomorrow, plus a done one from yesterday.
    private func planned() -> (tree: Tree, today: Bud, nine: Bud, yesterday: Bud, tomorrow: Bud, done: Bud) {
        var tree = Tree.seedAsMade(now: now)
        for bud in tree.buds where bud.when != nil { tree.setWhen(bud.id, nil) }
        let area = tree.children(of: rootID)[0]
        let today = tree.add("Pick the masthead font", todo: true, under: area.id, created: now)
        let nine = tree.add("Call the printer", todo: true, under: inboxID, created: now)
        let yesterday = tree.add("Proofread the first issue", todo: true, under: area.id, created: now)
        let tomorrow = tree.add("Mail the subscribers", todo: true, under: area.id, created: now)
        let done = tree.add("Order paper", todo: true, under: area.id, created: now)
        tree.setWhen(today.id, day(0))
        tree.setWhen(nine.id, day(0, hour: 9))
        tree.setWhen(yesterday.id, day(-1))
        tree.setWhen(tomorrow.id, day(1))
        tree.setWhen(done.id, day(-1))
        tree.toggle(done.id)
        return (tree, today, nine, yesterday, tomorrow, done)
    }

    func testTheListHoldsOnlyTheToDosWhoseWhenIsToday() {
        let world = planned()
        let plan = DayPlan(world.tree, now: now, calendar: calendar)
        XCTAssertEqual(Set(plan.list.map(\.id)), [world.today.id, world.nine.id])
        XCTAssertEqual(plan.list.first?.id, world.today.id, "a day with no time comes before nine")
    }

    func testLeftFromHoldsEveryOpenToDoFromAnEarlierDay() {
        let world = planned()
        let plan = DayPlan(world.tree, now: now, calendar: calendar)
        XCTAssertEqual(plan.leftFrom.map(\.id), [world.yesterday.id])
        XCTAssertEqual(plan.leftFromTitle, "Left from Sunday")
    }

    func testLeftFromOlderThanYesterdaySaysEarlier() {
        var world = planned()
        world.tree.setWhen(world.yesterday.id, day(-4))
        XCTAssertEqual(DayPlan(world.tree, now: now, calendar: calendar).leftFromTitle, "Left from earlier")
    }

    func testAPlainDayHasNoLeftFrom() {
        var tree = Tree.seedAsMade(now: now)
        for bud in tree.buds where bud.when != nil { tree.setWhen(bud.id, nil) }
        let plan = DayPlan(tree, now: now, calendar: calendar)
        XCTAssertEqual(plan.list, [])
        XCTAssertEqual(plan.leftFrom, [])
    }

    func testTheHeaderReadsTheDateAndTheWeekday() {
        let plan = DayPlan(Tree(), now: now, calendar: calendar)
        XCTAssertEqual(plan.dateLine, "30 November 2026")
        XCTAssertEqual(plan.weekday, "Monday")
        XCTAssertEqual(DayPlan.today(now, calendar: calendar), day(0))
    }

    func testDueSoonListsOpenToDosDueWithinSevenDaysWhileTheRailIsClosed() {
        var world = planned()
        world.tree.setDue(world.today.id, day(2))
        world.tree.setDue(world.tomorrow.id, day(7))
        world.tree.setDue(world.yesterday.id, day(9))
        world.tree.setDue(world.done.id, day(1))
        let due = world.tree.dueSoon(on: now, calendar: calendar)
        let strip = Rail.dueSoon(due, railOpen: false, pullFromShown: false, kind: .today, onPage: [])
        XCTAssertTrue(strip.contains { $0.id == world.today.id })
        XCTAssertTrue(strip.contains { $0.id == world.tomorrow.id }, "Seven days on is still soon")
        XCTAssertFalse(strip.contains { $0.id == world.yesterday.id }, "Nine days on is not")
        XCTAssertFalse(strip.contains { $0.id == world.done.id }, "A done to-do is not due")
        XCTAssertEqual(Rail.dueSoon(due, railOpen: false, pullFromShown: false, kind: .future, onPage: []).map(\.id), strip.map(\.id))
    }

    func testDueSoonLeavesOutWhatThePageAlreadyHolds() {
        var world = planned()
        world.tree.setDue(world.today.id, day(2))
        world.tree.setDue(world.tomorrow.id, day(3))
        let due = world.tree.dueSoon(on: now, calendar: calendar)
        let plan = DayPlan(world.tree, now: now, calendar: calendar)
        let onPage = Set(plan.list.map(\.id) + plan.leftFrom.map(\.id))
        let strip = Rail.dueSoon(due, railOpen: false, pullFromShown: false, kind: .today, onPage: onPage)
        XCTAssertFalse(strip.contains { $0.id == world.today.id }, "Already on today's list")
        XCTAssertTrue(strip.contains { $0.id == world.tomorrow.id })
    }

    func testTheRailLiesOverAPageThatWouldLoseItsRoom() {
        XCTAssertTrue(Rail.fitsBeside(pageWidth: 1200))
        XCTAssertTrue(Rail.fitsBeside(pageWidth: Rail.pageMinWidth + Rail.width))
        XCTAssertFalse(Rail.fitsBeside(pageWidth: 768), "An iPad in portrait beside the sidebar")
    }

    func testDueSoonIsAbsentWhileTheRailIsOpenAndOnAPastDay() {
        var world = planned()
        world.tree.setDue(world.today.id, day(2))
        let due = world.tree.dueSoon(on: now, calendar: calendar)
        XCTAssertFalse(due.isEmpty)
        XCTAssertEqual(Rail.dueSoon(due, railOpen: true, pullFromShown: false, kind: .today, onPage: []), [])
        XCTAssertEqual(Rail.dueSoon(due, railOpen: false, pullFromShown: false, kind: .past, onPage: []), [])
        XCTAssertEqual(Rail.dueSoon(due, railOpen: false, pullFromShown: true, kind: .today, onPage: []), [], "Pull from has its own Due soon")
        XCTAssertEqual(Rail.dueSoon([], railOpen: false, pullFromShown: false, kind: .today, onPage: []), [], "Nothing due, no strip")
    }

    // MARK: The rail

    func testTheRailFollowsTheDayPageAndKeepsItsOwnDayElsewhere() {
        XCTAssertTrue(Rail.showsDayPage(opened: .today, project: nil, page: nil))
        XCTAssertTrue(Rail.showsDayPage(opened: .area(UUID()), project: nil, page: nil), "An area with no page shows the day")
        XCTAssertFalse(Rail.showsDayPage(opened: .area(UUID()), project: nil, page: UUID()))
        XCTAssertFalse(Rail.showsDayPage(opened: .today, project: UUID(), page: nil), "A project is over the day")
        XCTAssertFalse(Rail.showsDayPage(opened: .calendar, project: nil, page: nil))
        XCTAssertEqual(Rail.day(followsDayPage: true, shownDay: day(3), own: day(-2), today: day(0)), day(3))
        XCTAssertEqual(Rail.day(followsDayPage: false, shownDay: day(3), own: day(-2), today: day(0)), day(-2))
        XCTAssertEqual(Rail.day(followsDayPage: false, shownDay: day(3), own: nil, today: day(0)), day(0), "Today until stepped")
        XCTAssertNil(Rail.own(showing: day(0, hour: 15), today: day(0), calendar: calendar), "Today is no day of its own")
        XCTAssertEqual(Rail.own(showing: day(1, hour: 9), today: day(0), calendar: calendar), day(1))
    }

    func testTheRailReadsItsDayAndWeek() throws {
        XCTAssertEqual(Rail.title(now, calendar: calendar), "Monday 30 November")
        XCTAssertEqual(Rail.toggleLabel(now, calendar: calendar), "Mon 30")
        XCTAssertEqual(Rail.shortTitle(now, calendar: calendar), "Mon 30 Nov", "The rail head's title where the whole one does not fit")
        let thursday = try XCTUnwrap(calendar.date(byAdding: .day, value: 10, to: now))
        XCTAssertEqual(Rail.shortTitle(thursday, calendar: calendar), "Thu 10 Dec")
        var monday = calendar
        monday.firstWeekday = 2
        let week = Rail.week(containing: day(2), calendar: monday)
        XCTAssertEqual(week, (0..<7).map { day($0) }, "Monday 30 to Sunday 6")
        XCTAssertEqual(week.map { Rail.weekdayLetter($0, calendar: monday) }, ["M", "T", "W", "T", "F", "S", "S"])
        XCTAssertEqual(Rail.progress(done: 1, total: 4), "1 of 4")
        XCTAssertNil(Rail.progress(done: 0, total: 0))
    }

    func testFileOffersTheAreasOnly() {
        let tree = Tree.seedAsMade(now: now)
        let areas = tree.children(of: rootID).filter { !$0.isDone }
        let hits = DayPlan.areas(in: tree, matching: "")
        XCTAssertEqual(hits.map(\.id), areas.map(\.id))
        XCTAssertFalse(hits.contains { $0.id == inboxID })
        let first = areas[0]
        let narrowed = DayPlan.areas(in: tree, matching: String(first.text.prefix(4)).uppercased())
        XCTAssertTrue(narrowed.contains { $0.id == first.id })
    }
}

#if canImport(SwiftUI)
/// Today's page through the store over a memory vault: what it writes is what the vault holds.
@MainActor
final class DayPageStoreVaultTests: XCTestCase {
    private func loaded() async throws -> (BudStore, MemoryVault) {
        let clock: @Sendable () -> Date = { Tree.stillNow }
        let devices = DeviceStore(peers: MemoryPeers(now: clock), now: clock)
        let tree = Tree.seedAsMade(now: Tree.stillNow)
        let vault = MemoryVault(tree: tree)
        let store = BudStore(vault: vault, tree: tree, devices: devices, defaults: try freshDefaults())
        await store.reload()
        return (store, vault)
    }

    private func record(_ vault: MemoryVault, titled title: String) async throws -> BudRecord {
        let records = try await vault.snapshot()
        return try XCTUnwrap(records.first { $0.title == title })
    }

    func testAToDoTypedOnThePageLandsInTheInboxWithWhenToday() async throws {
        let (store, vault) = try await loaded()
        let bud = try XCTUnwrap(store.addToday("Choose the paper weight"))
        XCTAssertEqual(bud.parent, inboxID)
        XCTAssertTrue(bud.isTodo)
        XCTAssertEqual(bud.when, store.today)
        XCTAssertTrue(store.todayPage.list.contains { $0.id == bud.id })
        await store.settle()
        let saved = try await record(vault, titled: "Choose the paper weight")
        XCTAssertEqual(saved.parent, vault.inboxPath)
        XCTAssertEqual(saved.when, store.today)
        XCTAssertEqual(saved.state, .open)
    }

    func testTodayFileAndDropDoWhatLeftFromSays() async throws {
        let (store, vault) = try await loaded()
        let area = try XCTUnwrap(store.tree.children(of: rootID).first)
        let yesterday = try XCTUnwrap(store.calendar.date(byAdding: .day, value: -1, to: store.today))
        var left: [Bud] = []
        for title in ["Proofread the first issue", "Mail the subscribers", "Reprint the flyers"] {
            let bud = try XCTUnwrap(store.add(title, todo: true, under: inboxID))
            store.setWhen(bud.id, yesterday)
            left.append(bud)
        }
        XCTAssertTrue(Set(left.map(\.id)).isSubset(of: Set(store.todayPage.leftFrom.map(\.id))))

        store.planToday(left[0].id)
        store.move(left[1].id, under: area.id)
        store.trash(left[2].id)
        await store.settle()

        let leftFrom = Set(store.todayPage.leftFrom.map(\.id))
        XCTAssertFalse(leftFrom.contains(left[0].id))
        XCTAssertTrue(store.todayPage.list.contains { $0.id == left[0].id })
        XCTAssertEqual(store.tree.bud(left[1].id)?.parent, area.id)
        XCTAssertTrue(leftFrom.contains(left[1].id), "filing keeps the day it was planned for")
        XCTAssertNil(store.tree.bud(left[2].id))
        XCTAssertTrue(store.tree.trashed.contains { $0.id == left[2].id })
        let saved = try await vault.snapshot()
        XCTAssertEqual(saved.first { $0.title == "Proofread the first issue" }?.when, store.today)
        XCTAssertEqual(saved.first { $0.title == "Reprint the flyers" }?.place, .trash)
    }

    func testAJournalLineBecomesAToDoForToday() async throws {
        let (store, vault) = try await loaded()
        store.addJournalLine("Ask the printer about recycled paper")
        await store.settle()
        let line = try XCTUnwrap(store.journal.first)
        XCTAssertEqual(line.text, "Ask the printer about recycled paper")
        XCTAssertEqual(line.time, JournalLine.time(store.now))

        let bud = try XCTUnwrap(store.makeTodo(from: line))
        XCTAssertEqual(store.journal, [])
        XCTAssertEqual(bud.parent, inboxID)
        XCTAssertEqual(bud.when, store.today)
        await store.settle()
        let lines = try await vault.journal(store.now)
        XCTAssertEqual(lines, [])
        let saved = try await record(vault, titled: "Ask the printer about recycled paper")
        XCTAssertEqual(saved.state, .open)
    }

    func testAJournalLineTheVaultRefusesGoesAgainWithAToast() async throws {
        let (store, vault) = try await loaded()
        await vault.refuseJournal(true)
        store.addJournalLine("Ask the printer about recycled paper")
        XCTAssertEqual(store.journal.map(\.text), ["Ask the printer about recycled paper"], "it shows at once")
        await store.settle()
        XCTAssertEqual(store.journal, [])
        XCTAssertEqual(store.toasts.current?.action.message, "Couldn't write to the journal")
    }

    func testALineThatCannotLeaveTheJournalStaysAndItsToDoGoes() async throws {
        let (store, vault) = try await loaded()
        await store.reloadJournal()
        store.addJournalLine("Ask the printer about recycled paper")
        await store.settle()
        let line = try XCTUnwrap(store.journal.first)
        await vault.refuseJournal(true)
        let bud = try XCTUnwrap(store.makeTodo(from: line))
        await store.settle()
        XCTAssertNil(store.tree.bud(bud.id))
        XCTAssertEqual(store.journal, [line])
        XCTAssertEqual(store.toasts.current?.action.message, "Couldn't make the line a to-do")
        await vault.refuseJournal(false)
        let kept = try await vault.journal(store.now)
        XCTAssertEqual(kept, [line])
        let saved = try await vault.snapshot()
        XCTAssertFalse(saved.contains { $0.title == line.text && $0.place != .trash })
    }

    func testTheRailOpensOnItsKeyAndStaysOpenAcrossARelaunch() throws {
        let defaults = try freshDefaults()
        let tree = Tree.seedAsMade(now: Tree.stillNow)
        let store = BudStore(vault: MemoryVault(tree: tree), tree: tree, defaults: defaults)
        store.dayFace = true
        XCTAssertFalse(store.railOpen)
        XCTAssertTrue(store.perform(.toggleRail))
        XCTAssertTrue(store.railOpen)
        XCTAssertTrue(BudStore(vault: MemoryVault(tree: tree), tree: tree, defaults: defaults).railOpen, "Kept across a relaunch")
        XCTAssertTrue(store.perform(.toggleRail))
        XCTAssertFalse(store.railOpen)
        XCTAssertFalse(BudStore(vault: MemoryVault(tree: tree), tree: tree, defaults: defaults).railOpen)
    }

    func testTheRailStepsWithTheDayPageAndOnItsOwnElsewhere() async throws {
        let (store, _) = try await loaded()
        store.dayFace = true
        store.show(.today)
        store.stepRail(by: 1)
        XCTAssertEqual(store.shownDay, store.calendar.date(byAdding: .day, value: 1, to: store.today))
        XCTAssertEqual(store.railDay, store.shownDay)
        store.showToday()
        store.show(.inbox)
        XCTAssertEqual(store.railDay, store.today)
        store.stepRail(by: -1)
        XCTAssertEqual(store.railDay, store.calendar.date(byAdding: .day, value: -1, to: store.today))
        XCTAssertEqual(store.shownDay, store.today, "The day page stays where it was")
        store.showRailToday()
        XCTAssertEqual(store.railDay, store.today)
    }

    func testDueSoonGoesWhileTheRailIsOpen() async throws {
        let (store, _) = try await loaded()
        let listed = Set(store.shownPage.list.map(\.id) + store.shownPage.leftFrom.map(\.id))
        let todo = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.isTodo && $0.state == .open && !listed.contains($0.id) })
        store.setDue(todo.id, store.calendar.date(byAdding: .day, value: 2, to: store.today))
        store.railOpen = false
        XCTAssertTrue(store.dueSoonStrip.contains { $0.id == todo.id })
        store.pullFromShown = true
        XCTAssertEqual(store.dueSoonStrip, [], "Pull from shows its own")
        store.pullFromShown = false
        store.railOpen = true
        XCTAssertEqual(store.dueSoonStrip, [])
    }

    func testJournalKeysStayWithTheirLines() {
        let lines = [JournalLine(time: "09:10", text: "Slept well."), JournalLine(time: "09:10", text: "Slept well.")]
        XCTAssertEqual(Set(DayPage.keyed(lines).map(\.key)).count, 2)
    }
}
#endif
