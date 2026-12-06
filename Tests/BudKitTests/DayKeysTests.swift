import XCTest
@testable import BudKit

final class DayKeysTests: XCTestCase {
    private let seed = Tree.seed(now: Tree.stillNow)
    private let keys = KeyLayout(defaults: UserDefaults(suiteName: "day-keys-\(UUID())")!, desktop: false)

    func testANumberOpensTodayCalendarProjectsThenTheAreasInOrderUpToNine() throws {
        let items = SidebarItem.items(in: seed)
        let areas = SidebarItem.areas(in: seed).map { SidebarItem.area($0.id) }
        XCTAssertGreaterThan(areas.count, 1)
        XCTAssertEqual(DayKeys.row(number: 1, in: items), .today)
        XCTAssertEqual(DayKeys.row(number: 2, in: items), .calendar)
        XCTAssertEqual(DayKeys.row(number: 3, in: items), .projects)
        XCTAssertEqual(DayKeys.row(number: 4, in: items), areas[0])
        XCTAssertEqual(DayKeys.row(number: 5, in: items), areas[1])
        XCTAssertNil(DayKeys.row(number: 4 + areas.count, in: items), "Past the last area")
        XCTAssertNil(DayKeys.row(number: 0, in: items))
        XCTAssertNil(DayKeys.row(number: 10, in: items), "No ⌘10")
    }

    func testTheAreasKeysFollowTheFirstAreasKeyUpToNine() {
        XCTAssertEqual(DayKeys.areaKeys(first: Key("4", .command), count: 2), [Key("4", .command), Key("5", .command)])
        XCTAssertEqual(DayKeys.areaKeys(first: Key("4", .command), count: 12).map(\.label), ["⌘4", "⌘5", "⌘6", "⌘7", "⌘8", "⌘9"], "Capped at ⌘9")
        XCTAssertEqual(DayKeys.areaKeys(first: Key("7", [.command, .option]), count: 5).count, 3, "A recorded digit keeps going from there")
        XCTAssertEqual(DayKeys.areaKeys(first: Key("a", .command), count: 3), [Key("a", .command)], "A key that is no digit is the first area's alone")
        XCTAssertEqual(DayKeys.areaKeys(first: Key("4", .command), count: 0), [])
    }

    func testOptionArrowsStepThroughTheSidebarHeldAtEitherEnd() {
        let items = SidebarItem.items(in: seed)
        XCTAssertEqual(DayKeys.step(.today, by: 1, in: items), .calendar)
        XCTAssertEqual(DayKeys.step(.calendar, by: -1, in: items), .today)
        XCTAssertEqual(DayKeys.step(.today, by: -1, in: items), .today)
        XCTAssertEqual(DayKeys.step(.archive, by: 1, in: items), .archive)
        XCTAssertEqual(DayKeys.step(nil, by: 1, in: items), .today, "From a page with no row, down is the first row")
        XCTAssertEqual(DayKeys.step(nil, by: -1, in: items), .archive)
    }

    func testCommandNMakesAToDoWhereTheWindowIs() {
        let area = UUID(), folder = UUID(), project = UUID()
        XCTAssertEqual(DayKeys.newTarget(opened: .today, project: nil, editingProject: false, page: nil, listsPage: false), .today)
        XCTAssertEqual(DayKeys.newTarget(opened: .area(area), project: nil, editingProject: false, page: area, listsPage: true), .area(area))
        XCTAssertEqual(DayKeys.newTarget(opened: .area(area), project: nil, editingProject: false, page: folder, listsPage: true), .area(folder))
        XCTAssertEqual(DayKeys.newTarget(opened: .area(area), project: nil, editingProject: false, page: folder, listsPage: false), .inbox, "A document has no list")
        XCTAssertEqual(DayKeys.newTarget(opened: .area(area), project: project, editingProject: false, page: area, listsPage: true), .project(project))
        XCTAssertEqual(DayKeys.newTarget(opened: .today, project: project, editingProject: true, page: nil, listsPage: false), .inbox)
        for row in [SidebarItem.calendar, .projects, .archive] {
            XCTAssertEqual(DayKeys.newTarget(opened: row, project: nil, editingProject: false, page: nil, listsPage: false), .inbox)
        }
        XCTAssertEqual(DayKeys.newTarget(opened: nil, project: nil, editingProject: false, page: nil, listsPage: false), .inbox, "The Inbox and the pages with no row")
    }

    func testAListTakesTheArrowsReturnEscSpaceAndCommandDelete() {
        XCTAssertEqual(DayKeys.listAction(for: Key(.downArrow), in: keys), .step(1))
        XCTAssertEqual(DayKeys.listAction(for: Key(.upArrow), in: keys), .step(-1))
        XCTAssertEqual(DayKeys.listAction(for: Key(.return), in: keys), .open)
        XCTAssertEqual(DayKeys.listAction(for: Key(.escape), in: keys), .close)
        XCTAssertEqual(DayKeys.listAction(for: Key(.space), in: keys), .check)
        XCTAssertEqual(DayKeys.listAction(for: Key(.delete, .command), in: keys), .trash)
        XCTAssertEqual(DayKeys.listAction(for: Key("[", .command), in: keys), .closeProject)
        XCTAssertNil(DayKeys.listAction(for: Key(.delete), in: keys), "Delete alone is no key of the list")
        XCTAssertNil(DayKeys.listAction(for: Key(.downArrow, .option), in: keys), "⌥↓ is the sidebar's")
        XCTAssertNil(DayKeys.listAction(for: Key("n", .command), in: keys))
    }

    func testAnAreaStepsDownTheListOrAcrossTheGallery() {
        XCTAssertEqual(DayKeys.areaAction(for: Key(.downArrow), gallery: false, in: keys), .step(1))
        XCTAssertEqual(DayKeys.areaAction(for: Key(.upArrow), gallery: false, in: keys), .step(-1))
        XCTAssertNil(DayKeys.areaAction(for: Key(.rightArrow), gallery: false, in: keys))
        XCTAssertEqual(DayKeys.areaAction(for: Key(.rightArrow), gallery: true, in: keys), .step(1))
        XCTAssertEqual(DayKeys.areaAction(for: Key(.leftArrow), gallery: true, in: keys), .step(-1))
        XCTAssertNil(DayKeys.areaAction(for: Key(.downArrow), gallery: true, in: keys))
        for gallery in [false, true] {
            XCTAssertEqual(DayKeys.areaAction(for: Key(.return), gallery: gallery, in: keys), .open)
            XCTAssertEqual(DayKeys.areaAction(for: Key(.downArrow, .command), gallery: gallery, in: keys), .open)
            XCTAssertEqual(DayKeys.areaAction(for: Key(.upArrow, .command), gallery: gallery, in: keys), .up)
            XCTAssertEqual(DayKeys.areaAction(for: Key(.delete, .command), gallery: gallery, in: keys), .trash)
            XCTAssertEqual(DayKeys.areaAction(for: Key(.space), gallery: gallery, in: keys), .preview, "Space keeps Quick Look")
        }
    }

    func testAHeldKeyRepeatsAStepAndNothingElse() {
        XCTAssertTrue(DayKeys.ListAction.step(1).repeats)
        for action in [DayKeys.ListAction.open, .close, .check, .trash, .closeProject] {
            XCTAssertFalse(action.repeats, "\(action)")
        }
        XCTAssertTrue(DayKeys.AreaAction.step(-1).repeats)
        for action in [DayKeys.AreaAction.open, .up, .trash, .preview] {
            XCTAssertFalse(action.repeats, "\(action)")
        }
        XCTAssertTrue(DayKeys.CalendarAction.shift(1).repeats)
        XCTAssertFalse(DayKeys.CalendarAction.today.repeats)
    }

    func testOptionArrowsAreTheSidebarsKeys() {
        XCTAssertEqual(DayKeys.sidebarStep(for: Key(.downArrow, .option), in: keys), 1)
        XCTAssertEqual(DayKeys.sidebarStep(for: Key(.upArrow, .option), in: keys), -1)
        XCTAssertNil(DayKeys.sidebarStep(for: Key(.downArrow), in: keys))
    }

    func testANewToDosTargetNamesThePageThatMakesIt() {
        let id = UUID()
        XCTAssertEqual(DayKeys.NewTarget.area(id).page, id)
        XCTAssertEqual(DayKeys.NewTarget.project(id).page, id)
        XCTAssertNil(DayKeys.NewTarget.today.page)
        XCTAssertNil(DayKeys.NewTarget.inbox.page)
    }

    func testTrashingAnUnfoldedLineRingsTheNextLineOutsideIt() throws {
        var tree = Tree()
        let area = tree.add("Garden", todo: false, under: rootID)
        let beds = tree.add("Beds", todo: true, under: area.id)
        _ = tree.add("Dig", todo: true, under: beds.id)
        _ = tree.add("Rake", todo: true, under: beds.id)
        let sow = tree.add("Sow", todo: true, under: area.id)
        let lookup = TodoLookup(tree)
        let lines = TodoLine.lines([beds.id, sow.id], in: lookup, unfolded: [TodoLine.id(beds.id, under: nil)])
        XCTAssertEqual(lines.count, 4, "Beds, its two inside, Sow")
        let focus = TodoFocus()
        focus.selected = lines[0].id
        focus.letGo(lines[0], in: lines)
        XCTAssertEqual(focus.selected, TodoLine.id(sow.id, under: nil), "Not a to-do inside the trashed one")
    }

    func testTheCalendarStepsOnTheArrowsAndComesBackOnT() {
        XCTAssertEqual(DayKeys.calendarAction(for: Key(.leftArrow), in: keys), .shift(-1))
        XCTAssertEqual(DayKeys.calendarAction(for: Key(.rightArrow), in: keys), .shift(1))
        XCTAssertEqual(DayKeys.calendarAction(for: Key("t"), in: keys), .today)
        XCTAssertNil(DayKeys.calendarAction(for: Key("t", .command), in: keys))
    }

    func testARecordedKeyIsTheOneTheListAnswersTo() {
        let layout = KeyLayout(defaults: UserDefaults(suiteName: "day-keys-\(UUID())")!, desktop: false)
        layout.startRecording(.check)
        XCTAssertEqual(layout.record(Key("x")), .bound)
        XCTAssertEqual(DayKeys.listAction(for: Key("x"), in: layout), .check)
        XCTAssertNil(DayKeys.listAction(for: Key(.space), in: layout))
    }

    func testTheSidebarsKeysNeverClashWithTheClassicOnes() {
        let layout = KeyLayout(defaults: UserDefaults(suiteName: "day-keys-\(UUID())")!, desktop: false)
        XCTAssertNil(layout.holder(of: Key("1", .command), besides: .today), "⌘1 is the canvas's on the other face only")
        XCTAssertNil(layout.holder(of: Key("4", .command), besides: .firstArea))
        XCTAssertEqual(layout.holder(of: Key("k", .command), besides: .today), .goAnywhere, "A key both faces answer still clashes")
    }

    func testASelectionStepsThroughTheLinesAndMovesOnWhenItsLineGoes() throws {
        var tree = Tree()
        let area = tree.add("Garden", todo: false, under: rootID)
        let ids = ["Water", "Weed", "Sow"].map { tree.add($0, todo: true, under: area.id).id }
        let lines = TodoLine.lines(ids, in: TodoLookup(tree), unfolded: [])
        let focus = TodoFocus()
        focus.step(1, in: lines)
        XCTAssertEqual(focus.selected, lines[0].id, "Down from nothing is the first line")
        focus.step(1, in: lines)
        focus.step(1, in: lines)
        focus.step(1, in: lines)
        XCTAssertEqual(focus.selected, lines[2].id, "Held at the end")
        focus.step(-1, in: lines)
        XCTAssertEqual(focus.selectedLine(in: lines)?.bud.id, ids[1])
        focus.toggleOpen(lines[1])
        focus.letGo(lines[1], in: lines)
        XCTAssertNil(focus.open, "A trashed line's card closes")
        XCTAssertEqual(focus.selected, lines[2].id, "The next line takes the ring")
        focus.letGo(lines[2], in: Array(lines.prefix(1)) + [lines[2]])
        XCTAssertEqual(focus.selected, lines[0].id, "The last line gives it to the one before")
    }

    func testAListTakesNoKeysWhileItsPageTitleIsTyped() {
        let line = UUID()
        XCTAssertTrue(DayKeys.listTakesKeys(.appearing, takesKeys: true, paused: false))
        XCTAssertFalse(DayKeys.listTakesKeys(.appearing, takesKeys: false, paused: false))
        XCTAssertTrue(DayKeys.listTakesKeys(.ringed(line), takesKeys: false, paused: false))
        XCTAssertFalse(DayKeys.listTakesKeys(.ringed(nil), takesKeys: true, paused: false))
        XCTAssertFalse(DayKeys.listTakesKeys(.appearing, takesKeys: true, paused: true))
        XCTAssertFalse(DayKeys.listTakesKeys(.ringed(line), takesKeys: true, paused: true), "a sync that rings a line keeps off")
    }
}

#if canImport(SwiftUI)
@MainActor
final class DayKeysStoreTests: XCTestCase {
    private func sidebarStore() -> BudStore {
        let store = BudStore(fileURL: nil)
        store.dayFace = true
        return store
    }

    func testTheNumbersOpenTheSidebarsRowsAndTheClassicViewsStayAway() throws {
        let store = sidebarStore()
        let areas = SidebarItem.areas(in: store.tree)
        XCTAssertTrue(store.perform(.dayCalendar))
        XCTAssertEqual(store.opened, .calendar)
        XCTAssertTrue(store.perform(.projects))
        XCTAssertEqual(store.opened, .projects)
        XCTAssertTrue(store.perform(.firstArea))
        XCTAssertEqual(store.opened, .area(try XCTUnwrap(areas.first).id))
        XCTAssertTrue(store.showRow(number: 5))
        XCTAssertEqual(store.opened, .area(areas[1].id))
        XCTAssertFalse(store.showRow(number: 4 + areas.count))
        XCTAssertTrue(store.perform(.today))
        XCTAssertEqual(store.opened, .today)
        for id in [Command.ID.canvas, .files, .board, .calendar, .newUnderThis] {
            XCTAssertFalse(store.perform(id), "\(id)")
        }
        let classic = BudStore(fileURL: nil)
        XCTAssertFalse(classic.perform(.today), "The classic face keeps ⌘1 for the canvas")
        XCTAssertTrue(classic.perform(.canvas))
    }

    func testOptionArrowsStepTheSidebarInPlaceAndNeverThroughTheMenu() {
        let store = sidebarStore()
        store.show(.today)
        XCTAssertFalse(store.perform(.nextSidebarRow), "The day face's key handler steps, not a menu key")
        XCTAssertTrue(store.stepSidebar(by: 1))
        XCTAssertEqual(store.opened, .calendar)
        XCTAssertTrue(store.stepSidebar(by: -1))
        XCTAssertEqual(store.opened, .today)
    }

    func testCommandNInAnAreaRingsTheNewCard() throws {
        var tree = Tree()
        let area = tree.add("Garden", todo: false, under: rootID)
        let water = tree.add("Water", todo: true, under: area.id)
        let made = tree.add("New to-do", todo: true, under: area.id)
        let focus = TodoFocus()
        focus.selected = TodoLine.id(water.id, under: nil)
        focus.openNew(made)
        let line = TodoLine.id(made.id, under: nil)
        XCTAssertEqual(focus.selected, line, "The ring moves to the new to-do")
        XCTAssertEqual(focus.open, line)
        XCTAssertEqual(focus.card, made.id)
        focus.openNew(made)
        XCTAssertEqual(focus.open, line, "Asked again, the card stays open")
    }

    func testCommandNIsNotedForThePageItLandsOnOrCapturesForTheInbox() throws {
        let store = sidebarStore()
        store.show(.today)
        XCTAssertTrue(store.perform(.newTodo))
        XCTAssertEqual(store.lastCommand?.command, .newTodo)
        XCTAssertNil(store.lastCommand?.bud, "Today's add line takes it")
        XCTAssertNil(store.modal)
        let area = try XCTUnwrap(SidebarItem.areas(in: store.tree).first).id
        store.show(.area(area))
        XCTAssertTrue(store.perform(.newTodo))
        XCTAssertEqual(store.lastCommand?.bud, area, "The area's page makes it and opens its card")
        let project = try XCTUnwrap(store.tree.buds.first { store.isProject($0.id) }).id
        store.openProject(project)
        XCTAssertEqual(store.newTodoTarget, .project(project))
        XCTAssertTrue(store.perform(.newTodo))
        XCTAssertEqual(store.lastCommand?.bud, project)
        store.closeProject()
        XCTAssertNil(store.project)
        store.show(.calendar)
        XCTAssertTrue(store.perform(.newTodo))
        XCTAssertEqual(store.modal, .capture, "Nowhere to add: the Inbox")
    }

    func testEverySidebarRowRunsThroughTheStoreAndEveryInPlaceRowIsLeftToItsControl() {
        let store = sidebarStore()
        for command in Command.all where command.face == .day {
            store.modal = nil
            store.show(.today)
            XCTAssertEqual(store.perform(command.id), !command.inPlace, "\(command.id)")
        }
    }
}
#endif
