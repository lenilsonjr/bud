import XCTest
@testable import BudKit

/// The day page walks to other days: the arrows, ← → and T, a past day's done to-dos, a future
/// day's to-dos and the date line over the weekday.
final class DayNavigationTests: XCTestCase {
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

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    private let keys = KeyLayout(defaults: UserDefaults(suiteName: "day-navigation-\(UUID())")!, desktop: false)

    /// The seed with no `when` anywhere, and to-dos on yesterday (one done, one left open),
    /// today and tomorrow.
    private func planned() -> (tree: Tree, doneYesterday: Bud, openYesterday: Bud, today: Bud, tomorrow: Bud) {
        var tree = Tree.seed(now: now)
        for bud in tree.buds where bud.when != nil { tree.setWhen(bud.id, nil) }
        let area = tree.children(of: rootID)[0]
        let doneYesterday = tree.add("Order paper", todo: true, under: area.id, created: now)
        let openYesterday = tree.add("Proofread the first issue", todo: true, under: area.id, created: now)
        let today = tree.add("Pick the masthead font", todo: true, under: inboxID, created: now)
        let tomorrow = tree.add("Mail the subscribers", todo: true, under: area.id, created: now)
        tree.setWhen(doneYesterday.id, day(-1))
        tree.toggle(doneYesterday.id)
        tree.setWhen(openYesterday.id, day(-1))
        tree.setWhen(today.id, day(0))
        tree.setWhen(tomorrow.id, day(1))
        return (tree, doneYesterday, openYesterday, today, tomorrow)
    }

    // MARK: Keys

    func testTheArrowsStepTheDayAndTComesBackToToday() {
        XCTAssertEqual(DayKeys.dayPageAction(for: Key(.leftArrow), typing: false, in: keys), .step(-1))
        XCTAssertEqual(DayKeys.dayPageAction(for: Key(.rightArrow), typing: false, in: keys), .step(1))
        XCTAssertEqual(DayKeys.dayPageAction(for: Key("t"), typing: false, in: keys), .today)
        XCTAssertNil(DayKeys.dayPageAction(for: Key(.upArrow), typing: false, in: keys))
        XCTAssertNil(DayKeys.dayPageAction(for: Key("t", .command), typing: false, in: keys))
        XCTAssertTrue(DayKeys.DayPageAction.step(1).repeats, "A held arrow keeps stepping")
        XCTAssertFalse(DayKeys.DayPageAction.today.repeats)
    }

    func testTheKeysDoNothingWhileATextFieldHasTheKeyboard() {
        for key in [Key(.leftArrow), Key(.rightArrow), Key("t")] {
            XCTAssertNil(DayKeys.dayPageAction(for: key, typing: true, in: keys), "\(key.label) is the field's")
        }
    }

    func testTheDayPagesKeysCanBeRecordedLikeTheOthers() {
        keys.startRecording(.nextDay)
        XCTAssertEqual(keys.record(Key("n")), .bound)
        XCTAssertEqual(DayKeys.dayPageAction(for: Key("n"), typing: false, in: keys), .step(1))
        XCTAssertNil(DayKeys.dayPageAction(for: Key(.rightArrow), typing: false, in: keys))
        keys.reset(.nextDay)
        XCTAssertEqual(DayKeys.dayPageAction(for: Key(.rightArrow), typing: false, in: keys), .step(1))
    }

    func testTheShortcutsSheetListsThemOnTheDayPage() throws {
        let group = try XCTUnwrap(ShortcutText.groups(dayFace: true).first { $0.title == "On the day page" })
        XCTAssertEqual(group.commands.map(\.name), ["Previous day", "Next day", "Back to today"])
        XCTAssertEqual(group.commands.map(\.key.label), ["←", "→", "T"])
        XCTAssertFalse(ShortcutText.groups().contains { $0.title == "On the day page" }, "The classic face has no day page")
    }

    // MARK: Days

    func testAStepIsOneCalendarDayEitherWay() {
        XCTAssertEqual(DayPlan.step(now, by: -1, calendar: calendar), day(-1))
        XCTAssertEqual(DayPlan.step(now, by: 1, calendar: calendar), day(1))
        XCTAssertEqual(DayPlan.step(day(1), by: 30, calendar: calendar), day(31))
        XCTAssertEqual(DayPlan.kind(of: day(-1), now: now, calendar: calendar), .past)
        XCTAssertEqual(DayPlan.kind(of: now, now: now, calendar: calendar), .today)
        XCTAssertEqual(DayPlan.kind(of: day(0), now: now, calendar: calendar), .today)
        XCTAssertEqual(DayPlan.kind(of: day(2), now: now, calendar: calendar), .future)
    }

    func testAPastDayListsOnlyTheToDosDoneThatDayAndTakesNoNewOne() {
        let world = planned()
        let plan = DayPlan(world.tree, day: day(-1), now: now, calendar: calendar)
        XCTAssertEqual(plan.kind, .past)
        XCTAssertEqual(plan.list.map(\.id), [world.doneYesterday.id], "An open one moved on to another day")
        XCTAssertEqual(plan.leftFrom, [])
        XCTAssertNil(plan.addPrompt)
        XCTAssertNil(plan.addHint)
        XCTAssertFalse(plan.journalOpen)
        XCTAssertEqual(plan.weekday, "Sunday")
    }

    func testTheOpenToDoShowsOnTodaysLeftFromInstead() {
        let world = planned()
        let today = DayPlan(world.tree, day: now, now: now, calendar: calendar)
        XCTAssertEqual(today.kind, .today)
        XCTAssertEqual(today.list.map(\.id), [world.today.id])
        XCTAssertEqual(today.leftFrom.map(\.id), [world.openYesterday.id])
        XCTAssertEqual(today.addPrompt, "Add a to-do")
        XCTAssertNil(today.addHint)
        XCTAssertTrue(today.journalOpen)
    }

    func testAFutureDayListsItsToDosAndOffersALineForThatDay() throws {
        let world = planned()
        let plan = DayPlan(world.tree, day: day(1), now: now, calendar: calendar)
        XCTAssertEqual(plan.kind, .future)
        XCTAssertEqual(plan.list.map(\.id), [world.tomorrow.id])
        XCTAssertEqual(plan.leftFrom, [], "Left from shows only on today")
        XCTAssertEqual(plan.addPrompt, "Add a to-do for Tuesday")
        let hint = try XCTUnwrap(plan.addHint)
        XCTAssertEqual(hint.enter, "↵ to-do on Tuesday")
        XCTAssertEqual(hint.pull, "or pull something in from the right")
        XCTAssertFalse(plan.journalOpen)
        XCTAssertEqual(DayPlan.journalNotYet, "Opens on the day.")
    }

    func testAToDoGivenAFutureDaysWhenShowsOnThatDayAndNotToday() {
        var world = planned()
        let typed = world.tree.add("Choose the paper weight", todo: true, under: inboxID, created: now)
        world.tree.setWhen(typed.id, DayPlan.step(now, by: 2, calendar: calendar))
        XCTAssertTrue(DayPlan(world.tree, day: day(2), now: now, calendar: calendar).list.contains { $0.id == typed.id })
        XCTAssertFalse(DayPlan(world.tree, now: now, calendar: calendar).list.contains { $0.id == typed.id })
    }

    // MARK: The date line

    func testTheDateLineSaysYesterdayAndTomorrowAndNothingElseOnOtherDays() {
        XCTAssertEqual(DayPlan.dateLine(day(-1), now: now, calendar: calendar), "29 November 2026 · Yesterday")
        XCTAssertEqual(DayPlan.dateLine(day(1), now: now, calendar: calendar), "1 December 2026 · Tomorrow")
        XCTAssertEqual(DayPlan.dateLine(now, now: now, calendar: calendar), "30 November 2026")
        XCTAssertEqual(DayPlan.dateLine(day(-2), now: now, calendar: calendar), "28 November 2026")
        XCTAssertEqual(DayPlan.dateLine(day(2), now: now, calendar: calendar), "2 December 2026")
        XCTAssertEqual(DayPlan(Tree(), day: day(1), now: now, calendar: calendar).dateLine, "1 December 2026 · Tomorrow")
    }

    func testTheDateLineReadsTheDayNotTheMomentOnTheEdgesOfTheDay() {
        let lateNight = calendar.date(byAdding: .minute, value: 23 * 60 + 59, to: day(0))!
        XCTAssertEqual(DayPlan.dateLine(day(1), now: lateNight, calendar: calendar), "1 December 2026 · Tomorrow")
        XCTAssertEqual(DayPlan.dateLine(day(-1), now: day(0), calendar: calendar), "29 November 2026 · Yesterday")
    }
}

#if canImport(SwiftUI)
/// The store's shown day: the arrows and Today move it, a typed or pulled to-do takes it.
@MainActor
final class DayNavigationStoreTests: XCTestCase {
    private func loaded() async throws -> (BudStore, MemoryVault) {
        let clock: @Sendable () -> Date = { Tree.stillNow }
        let devices = DeviceStore(peers: MemoryPeers(now: clock), now: clock)
        let tree = Tree.seed(now: Tree.stillNow)
        let vault = MemoryVault(tree: tree)
        let store = BudStore(vault: vault, tree: tree, devices: devices, defaults: try freshDefaults())
        await store.reload()
        return (store, vault)
    }

    func testTheArrowsAndTodayMoveTheShownDay() async throws {
        let (store, _) = try await loaded()
        XCTAssertEqual(store.shownDay, store.today)
        store.stepDay(by: -1)
        XCTAssertEqual(store.shownDay, store.calendar.date(byAdding: .day, value: -1, to: store.today))
        XCTAssertEqual(store.shownKind, .past)
        XCTAssertEqual(store.shownPage.kind, .past)
        store.stepDay(by: 2)
        XCTAssertEqual(store.shownKind, .future)
        store.showToday()
        XCTAssertEqual(store.shownDay, store.today)
        XCTAssertNil(store.shownStart, "Today follows midnight")
        store.showDay(store.today)
        XCTAssertNil(store.shownStart)
        store.stepDay(by: 4)
        store.show(.today)
        XCTAssertEqual(store.shownDay, store.today, "Today's row opens on today")
    }

    func testAToDoTypedOnAFutureDayIsSavedWithThatDay() async throws {
        let (store, vault) = try await loaded()
        store.stepDay(by: 1)
        let bud = try XCTUnwrap(store.addOnShownDay("Choose the paper weight"))
        XCTAssertEqual(bud.when, store.shownDay)
        XCTAssertTrue(store.shownPage.list.contains { $0.id == bud.id })
        XCTAssertFalse(store.todayPage.list.contains { $0.id == bud.id })
        await store.settle()
        let saved = try await vault.snapshot().first { $0.title == "Choose the paper weight" }
        XCTAssertEqual(saved?.when, store.shownDay)
    }

    func testAPastDayTakesNoTypedToDo() async throws {
        let (store, _) = try await loaded()
        store.stepDay(by: -1)
        XCTAssertNil(store.addOnShownDay("Choose the paper weight"))
    }

    func testPullingOnAFutureDayPullsIntoThatDay() async throws {
        let (store, vault) = try await loaded()
        let area = try XCTUnwrap(store.tree.children(of: rootID).first)
        let bud = try XCTUnwrap(store.add("Proofread the first issue", todo: true, under: area.id))
        store.stepDay(by: 3)
        store.pull(bud.id)
        XCTAssertEqual(store.tree.bud(bud.id)?.when, store.shownDay)
        XCTAssertEqual(store.tree.bud(bud.id)?.parent, area.id)
        await store.settle()
        let saved = try await vault.snapshot().first { $0.title == bud.text }
        XCTAssertEqual(saved?.when, store.shownDay)
        store.showToday()
        store.pull(bud.id)
        XCTAssertEqual(store.tree.bud(bud.id)?.when, store.today)
    }
}
#endif
