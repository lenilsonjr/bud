import XCTest
@testable import BudKit

/// The new to-do sheet: the search over every open to-do, by `#tag` and plain words, what it
/// counts, and the one to-do Create plants in the Inbox with the picked ones linked inside.
final class NewTodoSheetTests: XCTestCase {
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

    /// The seed world with the launch to-dos tagged #launch, one of them in its body, and the
    /// sender's address done.
    private func world() -> Tree {
        var tree = Tree.seedAsMade(now: now)
        func id(_ title: String) -> UUID { tree.walk(under: rootID).first { $0.text == title }!.id }
        tree.addTag(id("Pick a name"), "launch")
        tree.addTag(id("Review the onboarding flow"), "Launch")
        tree.setBody(id("Shortlist three candidates"), "Before Friday #launch")
        tree.addTag(id("Verify the address"), "launch")
        tree.toggle(id("Verify the address"))
        return tree
    }

    private func titles(_ query: String, in tree: Tree) -> [String] {
        TodoSearch(query).results(in: tree).map(\.text)
    }

    func testTheSearchReadsTagsAndWords() {
        let search = TodoSearch("  #Launch name #  ")
        XCTAssertEqual(search.tags, ["launch"])
        XCTAssertEqual(search.words, ["name"])
        XCTAssertTrue(TodoSearch("").isEmpty)
        XCTAssertTrue(TodoSearch("#").isEmpty, "A bare mark asks for nothing")
    }

    func testATagKeepsTheOpenToDosThatCarryIt() {
        let tree = world()
        XCTAssertEqual(titles("#launch", in: tree), ["Pick a name", "Shortlist three candidates", "Review the onboarding flow"], "Its list or its body, any case; the done one stays out")
        XCTAssertEqual(titles("#launch name", in: tree), ["Pick a name"], "Tags and words together")
        XCTAssertEqual(titles("#nothing", in: tree), [])
    }

    func testPlainTextMatchesTitlesAndAnEmptySearchListsEveryOpenToDo() {
        let tree = world()
        XCTAssertEqual(titles("REVIEW", in: tree), ["Review the onboarding flow"])
        XCTAssertEqual(titles("paper", in: tree), [], "A note in the Inbox is not a to-do")
        let all = titles("", in: tree)
        XCTAssertTrue(all.contains("Ten minutes a day"))
        XCTAssertFalse(all.contains("Verify the address"), "Done")
        XCTAssertFalse(all.contains("Design notes"), "A note")
        var inbox = tree
        inbox.add("Call the printer back", todo: true, under: inboxID)
        XCTAssertEqual(titles("printer", in: inbox), ["Call the printer back"], "The Inbox's to-dos too")
    }

    func testTheCountSaysHowManyAndInHowManyAreas() {
        var tree = world()
        let lookup = TodoLookup(tree)
        // At the top every project is a loose one, in no area.
        XCTAssertEqual(TodoSearch.countLine(TodoSearch("#launch").results(in: tree), in: lookup), "3 open")
        XCTAssertEqual(TodoSearch.countLine(TodoSearch("review").results(in: tree), in: lookup), "1 open")
        func id(_ title: String) -> UUID { tree.walk(under: rootID).first { $0.text == title }!.id }
        let routines = id("Routines"), side = id("Side project")
        tree.move(id("Launch the newsletter"), under: side)
        tree.move(id("Q4 roadmap"), under: routines)
        let laid = TodoLookup(tree)
        XCTAssertEqual(TodoSearch.countLine(TodoSearch("#launch").results(in: tree), in: laid), "3 open, in 2 areas")
        XCTAssertEqual(TodoSearch.countLine(TodoSearch("review").results(in: tree), in: laid), "1 open, in 1 area")
        XCTAssertEqual(TodoSearch.countLine([], in: lookup), "0 open")
    }

    func testPickingTogglesAndTheSummarySaysWhatIsMade() {
        var draft = NewTodoDraft(slot: HourSlot(day: at(3), start: 14 * 60, length: 60))
        XCTAssertFalse(draft.canCreate)
        draft.name = "   "
        XCTAssertFalse(draft.canCreate, "A blank name makes nothing")
        draft.name = " Launch hour "
        XCTAssertEqual(draft.title, "Launch hour")
        XCTAssertEqual(draft.summary, "Into the Inbox")
        let (a, b) = (UUID(), UUID())
        draft.toggle(a)
        XCTAssertEqual(draft.summary, "1 linked inside")
        draft.toggle(b)
        XCTAssertEqual(draft.summary, "2 linked inside")
        draft.toggle(a)
        XCTAssertEqual(draft.picked, [b])
        XCTAssertEqual(draft.slotLine(now: now, calendar: calendar), "Today 14:00 · 1h")
        draft.slot = HourSlot(day: at(4), start: 9 * 60 + 30, length: 45)
        XCTAssertEqual(draft.slotLine(now: now, calendar: calendar), "\(DayText.short(at(4), calendar: calendar)) 09:30 · 45m")
        draft.slot.length = 90
        XCTAssertTrue(draft.slotLine(now: now, calendar: calendar).hasSuffix("· \(TodoText.length(90))"), "The length as a row writes it")
    }

    func testPickedToDosStayListedWhateverTheSearch() {
        let tree = world()
        let pick = tree.walk(under: rootID).first { $0.text == "Pick a name" }!
        let review = tree.walk(under: rootID).first { $0.text == "Review the onboarding flow" }!
        var draft = NewTodoDraft(slot: HourSlot(day: at(3), start: 14 * 60, length: 60), query: "#nothing")
        draft.toggle(review.id)
        draft.toggle(pick.id)
        draft.toggle(UUID())
        XCTAssertEqual(draft.pickedTodos(in: tree).map(\.text), ["Review the onboarding flow", "Pick a name"], "In the order picked, a gone one left out")
        XCTAssertEqual(titles(draft.query, in: tree), [])
        draft.toggle(review.id)
        XCTAssertEqual(draft.pickedTodos(in: tree).map(\.text), ["Pick a name"], "Unpicked")
    }

    func testAFreshDraftStartsAtTheNextQuarterStrictlyAfterNow() {
        XCTAssertEqual(NewTodoDraft.on(at(3, 15), now: at(3, 10, 7), calendar: calendar).slot, HourSlot(day: at(3), start: 10 * 60 + 15, length: 60))
        XCTAssertEqual(NewTodoDraft.on(at(3), now: at(3, 10), calendar: calendar).slot.start, 10 * 60 + 15, "On the quarter, the next one")
        XCTAssertEqual(NewTodoDraft.on(at(3), now: at(3, 23, 40), calendar: calendar).slot, HourSlot(day: at(3), start: 23 * 60 + 45, length: 60))
        XCTAssertEqual(NewTodoDraft.on(at(3), now: at(3, 23, 45), calendar: calendar).slot, HourSlot(day: at(4), start: 9 * 60, length: 60), "Past 23:45, tomorrow")
        XCTAssertEqual(NewTodoDraft.on(at(5, 18), now: at(3, 10), calendar: calendar).slot, HourSlot(day: at(5), start: 9 * 60, length: 60))
    }

    func testCreatePlantsOneScheduledToDoInTheInboxHoldingLinks() throws {
        var tree = world()
        let pick = tree.walk(under: rootID).first { $0.text == "Pick a name" }!
        let review = tree.walk(under: rootID).first { $0.text == "Review the onboarding flow" }!
        let before = tree.buds.filter { $0.id != pick.id && $0.id != review.id }
        var draft = NewTodoDraft(name: "Launch hour", slot: HourSlot(day: at(4), start: 14 * 60, length: 90))
        draft.toggle(pick.id)
        draft.toggle(review.id)
        let hour = try XCTUnwrap(tree.plant(draft, created: now, calendar: calendar))
        XCTAssertEqual(hour.parent, inboxID)
        XCTAssertEqual(hour.state, .open)
        XCTAssertEqual(hour.text, "Launch hour")
        XCTAssertEqual(hour.when, at(4, 14))
        XCTAssertEqual(hour.length, 90)
        XCTAssertEqual(tree.linkedTodos(of: hour.id).map(\.id), [pick.id, review.id])
        XCTAssertEqual(tree.bud(pick.id), pick, "The linked to-dos are not moved or changed")
        XCTAssertEqual(tree.bud(review.id), review)
        XCTAssertEqual(tree.buds.filter { $0.id != pick.id && $0.id != review.id && $0.id != hour.id }, before)
        XCTAssertNil(tree.plant(NewTodoDraft(slot: draft.slot), calendar: calendar), "No name, nothing planted")
    }
}

#if canImport(SwiftUI)
/// Create through the store: the to-do in the vault's Inbox with its time, length and links,
/// and a drop on the hours writing a when and a length.
@MainActor
final class NewTodoSheetStoreTests: XCTestCase {
    func testCreateWritesTheToDoAndItsLinksToTheVault() async throws {
        let vault = MemoryVault(tree: Tree.seedAsMade())
        let store = BudStore(vault: vault, devices: DeviceStore(peers: MemoryPeers(now: { Date() })))
        await store.reload()
        let pick = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" })
        let day = store.calendar.startOfDay(for: Date())
        let draft = NewTodoDraft(name: "Launch hour", slot: HourSlot(day: day, start: 14 * 60, length: 90), picked: [pick.id])
        let hour = try XCTUnwrap(store.createTodo(draft))
        await store.settle()
        let made = try XCTUnwrap(store.tree.buds.first { $0.text == "Launch hour" })
        XCTAssertEqual(made.parent, inboxID)
        XCTAssertEqual(made.length, 90)
        XCTAssertEqual(made.when, hour.when)
        XCTAssertEqual(store.tree.linkedTodos(of: made.id).map(\.id), [pick.id])
        XCTAssertEqual(store.tree.bud(pick.id)?.parent, pick.parent)
    }

    func testADropOnTheHoursWritesAWhenAndALength() async throws {
        let vault = MemoryVault(tree: Tree.seedAsMade())
        let store = BudStore(vault: vault, devices: DeviceStore(peers: MemoryPeers(now: { Date() })))
        await store.reload()
        let walk = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Ten minutes a day" })
        let day = store.calendar.startOfDay(for: Date())
        let slot = HourSlot.drop(on: day, at: 9 * 60 + 50, length: walk.length, calendar: store.calendar)
        XCTAssertTrue(store.schedule(walk.id, in: slot))
        await store.settle()
        XCTAssertEqual(store.tree.bud(walk.id)?.when, slot.when(calendar: store.calendar))
        XCTAssertEqual(store.tree.bud(walk.id)?.length, 60)
        store.resize(walk.id, to: 45)
        await store.settle()
        XCTAssertEqual(store.tree.bud(walk.id)?.length, 45)
        let note = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Design notes" })
        XCTAssertFalse(store.schedule(note.id, in: slot), "A note takes no slot")
    }
}
#endif
