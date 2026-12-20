import XCTest
@testable import BudKit

final class DayKeysTests: XCTestCase {
    private let seed = Tree.sidebarSeed(now: Tree.stillNow)
    private let keys = KeyLayout(defaults: UserDefaults(suiteName: "day-keys-\(UUID())")!, desktop: false)

    func testANumberOpensTodayTheInboxCalendarThenTheAreasInOrderUpToNine() throws {
        let items = SidebarItem.items(in: seed)
        let areas = SidebarItem.areas(in: seed).map { SidebarItem.area($0.id) }
        XCTAssertGreaterThan(areas.count, 1)
        XCTAssertEqual(DayKeys.row(number: 1, in: items), .today)
        XCTAssertEqual(DayKeys.row(number: 2, in: items), .inbox)
        XCTAssertEqual(DayKeys.row(number: 3, in: items), .calendar)
        XCTAssertEqual(DayKeys.firstAreaNumber, 4)
        XCTAssertEqual(DayKeys.row(number: 4, in: items), areas[0], "A loose project has no number")
        XCTAssertEqual(DayKeys.row(number: 5, in: items), areas[1], "Nor has an area's project")
        XCTAssertNil(DayKeys.row(number: 4 + areas.count, in: items), "Past the last area")
        XCTAssertNil(DayKeys.row(number: 0, in: items))
        XCTAssertNil(DayKeys.row(number: 10, in: items), "No ⌘10")
    }

    func testEachRowsNumberIsItsPlaceInTheSidebarAndReadsBack() throws {
        let items = SidebarItem.items(in: seed)
        let areas = SidebarItem.areas(in: seed).map { SidebarItem.area($0.id) }
        XCTAssertEqual(DayKeys.number(of: .today, in: items), 1)
        XCTAssertEqual(DayKeys.number(of: .inbox, in: items), 2)
        XCTAssertEqual(DayKeys.number(of: .calendar, in: items), 3)
        XCTAssertEqual(DayKeys.number(of: areas[0], in: items), DayKeys.firstAreaNumber)
        XCTAssertNil(DayKeys.number(of: .archive, in: items), "The Archive has no number")
        for item in items {
            if let number = DayKeys.number(of: item, in: items) { XCTAssertEqual(DayKeys.row(number: number, in: items), item) }
        }
        XCTAssertEqual(DayKeys.row(for: .today, in: items), .today)
        XCTAssertEqual(DayKeys.row(for: .inbox, in: items), .inbox)
        XCTAssertEqual(DayKeys.row(for: .dayCalendar, in: items), .calendar)
        XCTAssertEqual(DayKeys.row(for: .firstArea, in: items), areas[0])
        XCTAssertNil(DayKeys.row(for: .firstArea, in: SidebarItem.views + [.archive]), "No area, no first area")
        XCTAssertNil(DayKeys.row(for: .check, in: items))
        // Each view command's key names the digit of the row it opens.
        let keys = KeyLayout(defaults: UserDefaults(suiteName: "day-keys-\(UUID())")!, desktop: false)
        for id in [Command.ID.today, .inbox, .dayCalendar, .firstArea] {
            let row = try XCTUnwrap(DayKeys.row(for: id, in: items))
            let number = try XCTUnwrap(DayKeys.number(of: row, in: items))
            XCTAssertEqual(keys.key(for: id), Key(Character(String(number)), .command), "\(id)")
        }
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
        XCTAssertEqual(DayKeys.step(.today, by: 1, in: items), .inbox)
        XCTAssertEqual(DayKeys.step(.inbox, by: 1, in: items), .calendar)
        XCTAssertEqual(DayKeys.step(.inbox, by: -1, in: items), .today)
        XCTAssertEqual(DayKeys.step(.today, by: -1, in: items), .today)
        XCTAssertEqual(DayKeys.step(.archive, by: 1, in: items), .archive)
        XCTAssertEqual(DayKeys.step(nil, by: 1, in: items), .today, "From a page with no row, down is the first row")
        XCTAssertEqual(DayKeys.step(nil, by: -1, in: items), .archive)
    }

    func testCommandNMakesAToDoWhereTheWindowIs() {
        let area = UUID(), folder = UUID(), project = UUID()
        XCTAssertEqual(DayKeys.newTarget(opened: .today, project: nil, editingProject: false, page: nil, listsPage: false), .today)
        XCTAssertEqual(DayKeys.newTarget(opened: .inbox, project: nil, editingProject: false, page: nil, listsPage: false), .inboxLine, "The Inbox page's add line")
        XCTAssertNil(DayKeys.NewTarget.inboxLine.page)
        XCTAssertEqual(DayKeys.newTarget(opened: .area(area), project: nil, editingProject: false, page: area, listsPage: true), .area(area))
        XCTAssertEqual(DayKeys.newTarget(opened: .area(area), project: nil, editingProject: false, page: folder, listsPage: true), .area(folder))
        XCTAssertEqual(DayKeys.newTarget(opened: .area(area), project: nil, editingProject: false, page: folder, listsPage: false), .inbox, "A document has no list")
        XCTAssertEqual(DayKeys.newTarget(opened: .area(area), project: project, editingProject: false, page: area, listsPage: true), .project(project))
        XCTAssertEqual(DayKeys.newTarget(opened: .today, project: project, editingProject: true, page: nil, listsPage: false), .inbox)
        XCTAssertEqual(DayKeys.newTarget(opened: .project(project), project: project, editingProject: false, page: project, listsPage: false), .project(project))
        XCTAssertEqual(DayKeys.newTarget(opened: .project(project), project: nil, editingProject: false, page: project, listsPage: false), .project(project), "A project's row lists its to-dos")
        XCTAssertEqual(DayKeys.newTarget(opened: .project(project), project: nil, editingProject: false, page: folder, listsPage: false), .inbox, "A document inside it has no list")
        for row in [SidebarItem.calendar, .archive] {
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

    func testARingedToDoKeepsTheListsKeysAndTheAreaKeepsUpALevelAndTheGallery() {
        for key in [Key(.downArrow), Key(.upArrow), Key(.return), Key(.downArrow, .command), Key(.delete, .command), Key(.space)] {
            XCTAssertNil(DayKeys.areaAction(for: key, gallery: false, ringed: true, in: keys), "\(key) is the list's")
            XCTAssertEqual(
                DayKeys.areaAction(for: key, gallery: false, ringed: false, in: keys), DayKeys.areaAction(for: key, gallery: false, in: keys),
                "With no ring the rows keep \(key)")
        }
        XCTAssertEqual(DayKeys.areaAction(for: Key(.upArrow, .command), gallery: false, ringed: true, in: keys), .up)
        XCTAssertEqual(DayKeys.areaAction(for: Key(.rightArrow), gallery: true, ringed: true, in: keys), .step(1))
        XCTAssertEqual(DayKeys.areaAction(for: Key(.leftArrow), gallery: true, ringed: true, in: keys), .step(-1))
        XCTAssertNil(DayKeys.areaAction(for: Key(.delete, .command), gallery: true, ringed: true, in: keys))
    }

    func testOneSelectionStepsThroughAnAreasToDosThenItsRows() {
        let todos = ["/a", "/b"], rows = ["folder", "file"]
        XCTAssertEqual(DayKeys.areaStep(row: nil, ring: nil, by: 1, todos: todos, rows: rows), .ring("/a"), "Down from the top rings the first to-do")
        XCTAssertEqual(DayKeys.areaStep(row: nil, ring: "/a", by: 1, todos: todos, rows: rows), .ring("/b"))
        XCTAssertEqual(DayKeys.areaStep(row: nil, ring: "/b", by: 1, todos: todos, rows: rows), .row("folder"), "Past the last to-do, the first row")
        XCTAssertEqual(DayKeys.areaStep(row: "folder", ring: nil, by: -1, todos: todos, rows: rows), .ring("/b"), "Up from the first row, the last to-do")
        XCTAssertEqual(DayKeys.areaStep(row: "folder", ring: nil, by: 1, todos: todos, rows: rows), .row("file"))
        XCTAssertEqual(DayKeys.areaStep(row: "file", ring: nil, by: 1, todos: todos, rows: rows), .row("file"), "Held at the end")
        XCTAssertEqual(DayKeys.areaStep(row: nil, ring: "/a", by: -1, todos: todos, rows: rows), .ring("/a"), "Held at the top")
        XCTAssertEqual(DayKeys.areaStep(row: nil, ring: nil, by: 1, todos: [], rows: rows), .row("folder"), "No to-dos, the rows alone")
        XCTAssertEqual(DayKeys.areaStep(row: nil, ring: nil, by: 1, todos: [], rows: []), .row(nil))
        XCTAssertEqual(DayKeys.areaStep(row: nil, ring: "/gone", by: -1, todos: todos, rows: rows), .row("file"), "A ring on no line counts as none")
    }

    func testCommandShiftNOpensAToDoThatBecomesAProjectWhereTheListHoldsNone() throws {
        XCTAssertTrue(DayKeys.insideOpensProject(depth: 0, wasProject: false, listOpens: true), "An area's plain to-do opens as its project")
        XCTAssertFalse(DayKeys.insideOpensProject(depth: 0, wasProject: true, listOpens: true), "A project already unfolds in place")
        XCTAssertFalse(DayKeys.insideOpensProject(depth: 1, wasProject: false, listOpens: true), "A line inside unfolds in its card")
        XCTAssertFalse(DayKeys.insideOpensProject(depth: 0, wasProject: false, listOpens: false), "Today's list unfolds the line")
        var tree = Tree()
        let area = tree.add("Garden", todo: false, under: rootID)
        let made = tree.add("New to-do", todo: true, under: area.id)
        let focus = TodoFocus()
        let line = TodoLine(bud: made, depth: 0, under: nil, unfolded: false)
        focus.editMade(line)
        XCTAssertEqual(focus.selected, line.id, "Ringed on the project's page")
        XCTAssertEqual(focus.editing, line.id, "Its title a field")
        XCTAssertEqual(focus.leave(made.id, name: nil, draft: ""), .remove, "Esc with no name takes it away, as a to-do made by a key")
    }

    func testTheRingStepsOutOfAListOnlyPastItsEnds() {
        let order = ["/a", "/b", "/c"]
        XCTAssertTrue(DayKeys.stepsOut("/c", by: 1, in: order))
        XCTAssertTrue(DayKeys.stepsOut("/a", by: -1, in: order))
        XCTAssertFalse(DayKeys.stepsOut("/b", by: 1, in: order))
        XCTAssertFalse(DayKeys.stepsOut("/a", by: 1, in: order))
        XCTAssertFalse(DayKeys.stepsOut(nil, by: 1, in: order), "From no ring the list rings its own first line")
        XCTAssertFalse(DayKeys.stepsOut("/elsewhere", by: 1, in: order))
    }

    func testOnlyTheListHoldingTheSharedRingTakesTheKeyboard() {
        let first = ["/a", "/b"], second = ["/c"]
        XCTAssertTrue(DayKeys.sharedListTakesKeys(.appearing, ring: nil, own: first, takesKeys: true, paused: false))
        XCTAssertFalse(DayKeys.sharedListTakesKeys(.appearing, ring: nil, own: second, takesKeys: false, paused: false))
        XCTAssertTrue(
            DayKeys.sharedListTakesKeys(.appearing, ring: "/c", own: second, takesKeys: false, paused: false),
            "A group shown again while it holds the ring takes the keyboard")
        XCTAssertFalse(
            DayKeys.sharedListTakesKeys(.appearing, ring: "/c", own: first, takesKeys: true, paused: false),
            "The first group leaves it to the ring's group")
        XCTAssertTrue(DayKeys.sharedListTakesKeys(.ringed(true), ring: "/c", own: second, takesKeys: false, paused: false))
        XCTAssertFalse(DayKeys.sharedListTakesKeys(.ringed(true), ring: "/c", own: first, takesKeys: true, paused: false))
        XCTAssertTrue(DayKeys.sharedListTakesKeys(.asked, ring: "/c", own: second, takesKeys: false, paused: false), "The ring's list answers")
        XCTAssertFalse(DayKeys.sharedListTakesKeys(.asked, ring: "/c", own: first, takesKeys: true, paused: false))
        XCTAssertTrue(DayKeys.sharedListTakesKeys(.asked, ring: nil, own: first, takesKeys: true, paused: false))
        XCTAssertFalse(DayKeys.sharedListTakesKeys(.ringed(true), ring: "/c", own: second, takesKeys: false, paused: true))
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
        XCTAssertNil(layout.holder(of: Key("2", .command), besides: .inbox), "⌘2 is Files's on the other face only")
        XCTAssertNil(layout.holder(of: Key("5", .command), besides: .firstArea))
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
        XCTAssertTrue(DayKeys.listTakesKeys(.appearing, takesKeys: true, paused: false))
        XCTAssertFalse(DayKeys.listTakesKeys(.appearing, takesKeys: false, paused: false))
        XCTAssertTrue(DayKeys.listTakesKeys(.ringed(true), takesKeys: false, paused: false))
        XCTAssertFalse(DayKeys.listTakesKeys(.ringed(false), takesKeys: true, paused: false))
        XCTAssertFalse(DayKeys.listTakesKeys(.appearing, takesKeys: true, paused: true))
        XCTAssertFalse(DayKeys.listTakesKeys(.ringed(true), takesKeys: true, paused: true), "a sync that rings a line keeps off")
    }

    // MARK: The ring on Today

    /// An area with three to-dos, the first holding two of its own and linking a third from
    /// elsewhere, as a list shows it with the first unfolded.
    private func garden() -> (tree: Tree, top: [UUID], inside: [UUID], linked: UUID, lines: [TodoLine]) {
        var tree = Tree()
        let area = tree.add("Garden", todo: false, under: rootID)
        let shed = tree.add("Shed", todo: false, under: rootID)
        let top = ["Water", "Weed", "Sow"].map { tree.add($0, todo: true, under: area.id).id }
        let inside = ["Fill the can", "Find the hose"].map { tree.add($0, todo: true, under: top[0]).id }
        let linked = tree.add("Oil the hinges", todo: true, under: shed.id).id
        tree.setBody(top[0], "- [[Oil the hinges]]")
        let lines = TodoLine.lines(top, in: TodoLookup(tree), unfolded: [TodoLine.id(top[0], under: nil)])
        return (tree, top, inside, linked, lines)
    }

    func testTheRingsKeysAnswerOnlyInAListThatTakesThem() {
        let table: [(Key, DayKeys.ListAction)] = [
            (Key("n", [.command, .shift]), .addInside),
            (Key(.upArrow, .command), .move(-1)),
            (Key(.downArrow, .command), .move(1)),
            (Key("t", .command), .today),
            (Key("s", .command), .when),
            (Key("d", [.command, .shift]), .deadline),
            (Key("m", [.command, .shift]), .moveTo),
            (Key("e", .command), .rename),
        ]
        for (key, action) in table {
            XCTAssertEqual(DayKeys.listAction(for: key, in: keys, ringKeys: true), action, key.label)
            XCTAssertNil(DayKeys.listAction(for: key, in: keys), "\(key.label) is no key of another list")
        }
        for (key, action) in [(Key(.downArrow), DayKeys.ListAction.step(1)), (Key(.return), .open), (Key(.space), .check), (Key(.escape), .close)] {
            XCTAssertEqual(DayKeys.listAction(for: key, in: keys, ringKeys: true), action, "\(key.label) keeps its action")
        }
        XCTAssertNil(DayKeys.listAction(for: Key("k", .command), in: keys, ringKeys: true), "⌘K stays Go anywhere's")
        XCTAssertNil(DayKeys.listAction(for: Key("n", .command), in: keys, ringKeys: true), "⌘N comes through the menu")
        XCTAssertTrue(DayKeys.ListAction.move(-1).repeats, "A held ⌘↑ keeps moving")
        XCTAssertTrue(DayKeys.ListAction.step(1).repeats)
        for action in [DayKeys.ListAction.addInside, .today, .when, .deadline, .moveTo, .rename] {
            XCTAssertFalse(action.repeats, "\(action) runs once a press")
        }
    }

    func testTheRingStepsUpFromTheListIntoLeftFromAndBack() {
        let (_, top, _, _, lines) = garden()
        let left = [UUID(), UUID()]
        let order = DayKeys.ringOrder(leftFrom: left, lines: lines.map(\.id))
        XCTAssertEqual(order.count, left.count + lines.count)
        XCTAssertEqual(DayKeys.leftFrom(order[1]), left[1])
        XCTAssertNil(DayKeys.leftFrom(lines[0].id), "A list's line is no Left from line")
        XCTAssertNil(DayKeys.leftFrom(nil))
        let focus = TodoFocus()
        focus.selected = lines[0].id
        focus.step(-1, through: order)
        XCTAssertEqual(focus.selected, DayKeys.leftFromID(left[1]), "Up from the first line is the last Left from line")
        focus.step(1, through: order)
        XCTAssertEqual(focus.selectedLine(in: lines)?.bud.id, top[0])
        focus.selected = nil
        focus.step(1, through: order)
        XCTAssertEqual(focus.selected, DayKeys.leftFromID(left[0]), "Down from none is the first line, Left from's")
        focus.selected = nil
        focus.step(-1, through: order)
        XCTAssertEqual(focus.selected, lines.last?.id, "Up from none is the list's last line")
    }

    func testALeftFromLineAnswersTodayFileAndDropAndNothingElse() {
        XCTAssertEqual(DayKeys.leftFromAction(for: .today), .today)
        XCTAssertEqual(DayKeys.leftFromAction(for: .moveTo), .file)
        XCTAssertEqual(DayKeys.leftFromAction(for: .trash), .drop)
        for action in [DayKeys.ListAction.open, .check, .addInside, .move(1), .when, .deadline, .rename] {
            XCTAssertNil(DayKeys.leftFromAction(for: action), "\(action)")
        }
    }

    func testTheRingSurvivesAReloadWhileItsLineIsThere() {
        let (_, _, _, _, lines) = garden()
        let order = lines.map(\.id)
        let focus = TodoFocus()
        focus.selected = lines[2].id
        focus.keep(was: order, now: order)
        XCTAssertEqual(focus.selected, lines[2].id)
        focus.keep(was: order, now: order.filter { $0 != lines[2].id })
        XCTAssertNil(focus.selected, "Its line gone from its list, the ring goes")
        XCTAssertNil(DayKeys.kept(nil, was: order, now: order))
    }

    func testAnotherListSharingTheRingNeverDropsIt() {
        let (_, _, _, _, lines) = garden()
        let mine = lines.map(\.id), other = ["/elsewhere-1", "/elsewhere-2"]
        let focus = TodoFocus()
        focus.selected = mine[1]
        focus.keep(was: other, now: [other[0]])
        XCTAssertEqual(focus.selected, mine[1], "A change in another list leaves this list's ring")
        focus.keep(was: other, now: [])
        XCTAssertEqual(focus.selected, mine[1])
        XCTAssertEqual(DayKeys.kept("/new", was: mine, now: mine + ["/new"]), "/new", "A line just come in stays ringed")
    }

    func testAFreshToDoStopsBeingFreshOnceNamedAndOnlyItsEscTakesItAway() throws {
        let (_, _, inside, _, lines) = garden()
        let focus = TodoFocus()
        // ⇧⌘N on a line a level down: its card opens on the new one, title a field.
        let new = UUID()
        focus.made(new, at: .first(inside: inside[0]), from: lines[1])
        XCTAssertEqual(focus.fresh, new)
        XCTAssertEqual(focus.leave(new, name: "Call the printer", draft: "Call the printer"), .keep(rename: "Call the printer"))
        XCTAssertNil(focus.fresh, "Named, it is no longer fresh")
        // Much later: ⌘E on it, then Esc. Nothing goes.
        let line = TodoLine(bud: Bud(text: "Call the printer", state: .open, parent: inside[0], order: 1), depth: 1, under: inside[0], unfolded: false)
        focus.edit(line)
        XCTAssertEqual(focus.leave(new, name: nil, draft: "Call the printer"), .keep(rename: nil), "Esc on a named to-do only cancels")
        focus.endEditing()

        // Made in a row: Esc with the made name still in it trashes, with Undo.
        let other = UUID()
        focus.made(other, at: .after(lines[4].bud.id), from: lines[4])
        XCTAssertEqual(focus.leave(other, name: nil, draft: "New to-do"), .trash)
        XCTAssertNil(focus.fresh)
        // Esc with the title emptied takes it away without a trace.
        let blank = UUID()
        focus.made(blank, at: .after(lines[4].bud.id), from: lines[4])
        XCTAssertEqual(focus.leave(blank, name: nil, draft: "  "), .remove)
        // A click away names it; a card closing does too.
        let clicked = UUID()
        focus.made(clicked, at: .first(inside: inside[1]), from: lines[2])
        focus.close()
        XCTAssertNil(focus.fresh, "Its card closed, it is named as it stands")
        XCTAssertEqual(focus.leave(clicked, name: nil, draft: "New to-do"), .keep(rename: nil))
    }

    func testTheListAsksForNoKeysWhileItsTitleFieldIsOpen() {
        let (_, _, _, _, lines) = garden()
        let focus = TodoFocus()
        XCTAssertFalse(focus.holdsField)
        focus.made(UUID(), at: .after(lines[4].bud.id), from: lines[4])
        XCTAssertTrue(focus.holdsField, "A to-do just made has its field: the list keeps off it")
        XCTAssertFalse(DayKeys.listTakesKeys(.ringed(true), takesKeys: true, paused: focus.holdsField))
        focus.endEditing()
        XCTAssertFalse(focus.holdsField)
        focus.rename(lines[0])
        XCTAssertTrue(focus.holdsField, "Rename in the card")
    }

    func testCommandNGoesAfterTheRingedLineOrToTheAddLine() {
        let lines = ["/a", "/b"]
        XCTAssertEqual(DayKeys.newPlace(ring: "/b", listHasKeys: true, lines: lines), .after("/b"))
        XCTAssertEqual(DayKeys.newPlace(ring: "/b", listHasKeys: false, lines: lines), .addLine, "The add line or the journal has the keyboard")
        XCTAssertEqual(DayKeys.newPlace(ring: nil, listHasKeys: true, lines: lines), .addLine)
        XCTAssertEqual(DayKeys.newPlace(ring: DayKeys.leftFromID(UUID()), listHasKeys: true, lines: lines), .addLine, "A Left from line is no list line")
    }

    func testANewToDoGoesAfterTheRingedLineOrFirstInsideIt() {
        let (tree, top, inside, linked, lines) = garden()
        let first = lines[0], child = lines[1], link = lines[3]
        XCTAssertEqual(lines.map(\.bud.id), [top[0]] + inside + [linked] + top.dropFirst())
        XCTAssertEqual(DayKeys.insertion(after: first, parent: tree.bud(first.bud.id)?.parent), .after(top[0]))
        XCTAssertEqual(DayKeys.insertion(after: child, parent: tree.bud(child.bud.id)?.parent), .after(inside[0]))
        XCTAssertEqual(
            DayKeys.insertion(after: link, parent: tree.bud(linked)?.parent), .last(inside: top[0]),
            "A linked line has no place beside it under this to-do")
        XCTAssertEqual(DayKeys.insertion(inside: first), .first(inside: top[0]))
        let new = UUID()
        XCTAssertEqual(DayKeys.lineID(of: new, at: .after(top[0]), from: first), TodoLine.id(new, under: nil))
        XCTAssertEqual(DayKeys.lineID(of: new, at: .after(inside[0]), from: child), TodoLine.id(new, under: top[0]))
        XCTAssertEqual(DayKeys.lineID(of: new, at: .first(inside: top[1]), from: lines[4]), TodoLine.id(new, under: top[1]))
    }

    func testAToDoMadeByAKeyIsRingedAndItsTitleAField() {
        let (_, top, inside, _, lines) = garden()
        let focus = TodoFocus()
        let new = UUID()
        focus.made(new, at: .first(inside: top[1]), from: lines[4])
        XCTAssertTrue(focus.unfolded.contains(lines[4].id), "Made inside, the line unfolds")
        XCTAssertEqual(focus.selected, TodoLine.id(new, under: top[1]))
        XCTAssertEqual(focus.editing, focus.selected)
        XCTAssertEqual(focus.fresh, new)
        focus.endEditing()
        XCTAssertNil(focus.editing)
        XCTAssertNil(focus.fresh)

        let deeper = UUID()
        focus.made(deeper, at: .first(inside: inside[0]), from: lines[1])
        XCTAssertEqual(focus.open, lines[1].id, "A line a level down never unfolds: its card opens on the new one")
        XCTAssertEqual(focus.card, deeper)
        XCTAssertEqual(focus.renaming, deeper)
        XCTAssertEqual(focus.selected, lines[1].id)
    }

    func testCommandEEditsInTheRowAndCommandSOpensTheCardOnItsPicker() {
        let (_, top, _, _, lines) = garden()
        let focus = TodoFocus()
        focus.toggleOpen(lines[4])
        focus.edit(lines[4])
        XCTAssertNil(focus.open, "The title is typed in the row, its card closed")
        XCTAssertEqual(focus.editing, lines[4].id)
        XCTAssertEqual(focus.selected, lines[4].id)
        focus.ask(.deadline, on: lines[5])
        XCTAssertEqual(focus.open, lines[5].id)
        XCTAssertEqual(focus.card, top[2])
        XCTAssertEqual(focus.asking, TodoFocus.PickerAsk(bud: top[2], kind: .deadline))
    }

    func testCommandArrowsMoveWithinTheLevelButNotThroughTodaysOwnOrder() throws {
        var (tree, top, inside, linked, lines) = garden()
        XCTAssertNil(DayKeys.level(of: lines[0].id, in: lines, sortedTop: true), "Today orders its own level")
        XCTAssertEqual(DayKeys.level(of: lines[0].id, in: lines, sortedTop: false), top)
        let level = try XCTUnwrap(DayKeys.level(of: lines[2].id, in: lines, sortedTop: true))
        XCTAssertEqual(level, inside + [linked])
        XCTAssertEqual(tree.partner(of: inside[1], by: -1, in: level), inside[0])
        XCTAssertNil(tree.partner(of: inside[0], by: -1, in: level), "Held at the top")
        XCTAssertNil(tree.partner(of: inside[1], by: 1, in: level), "A linked line lives elsewhere")
        XCTAssertTrue(tree.swap(inside[1], inside[0]))
        XCTAssertEqual(tree.todosInside(top[0]).map(\.id), [inside[1], inside[0], linked])
        XCTAssertNil(DayKeys.level(of: "/nothing", in: lines, sortedTop: false))
    }

    func testATreePlacesANewSiblingRightAfterTheRingedOneOrFirst() throws {
        var (tree, top, _, _, _) = garden()
        let area = try XCTUnwrap(tree.bud(top[0])?.parent)
        let after = tree.add("Mulch", todo: true, under: area)
        XCTAssertEqual(tree.place(after.id, after: top[0]), [top[0], after.id, top[1], top[2]])
        XCTAssertEqual(tree.children(of: area).map(\.id), [top[0], after.id, top[1], top[2]])
        let first = tree.add("Plan the beds", todo: true, under: area)
        tree.place(first.id, after: nil)
        XCTAssertEqual(tree.children(of: area).first?.id, first.id)
        XCTAssertNil(tree.place(UUID(), after: nil))
    }

    func testAListTakesTheKeyboardBackWhenThePageAsks() {
        XCTAssertTrue(DayKeys.listTakesKeys(.asked, takesKeys: true, paused: false))
        XCTAssertFalse(DayKeys.listTakesKeys(.asked, takesKeys: false, paused: false), "A past day's list takes none")
        XCTAssertFalse(DayKeys.listTakesKeys(.asked, takesKeys: true, paused: true))
        let focus = TodoFocus()
        focus.askKeys()
        focus.askKeys()
        XCTAssertEqual(focus.keysAsked, 2)
    }
}

#if canImport(SwiftUI)
@MainActor
final class DayKeysStoreTests: XCTestCase {
    private func sidebarStore() -> BudStore {
        let tree = Tree.sidebarSeed()
        let store = BudStore(vault: MemoryVault(tree: tree, fileURL: nil), tree: tree)
        store.dayFace = true
        return store
    }

    func testTheNumbersOpenTheSidebarsRowsAndTheClassicViewsStayAway() throws {
        let store = sidebarStore()
        let areas = SidebarItem.areas(in: store.tree)
        XCTAssertTrue(store.perform(.inbox))
        XCTAssertEqual(store.opened, .inbox)
        XCTAssertNil(store.page, "The Inbox draws no bud's page")
        XCTAssertTrue(store.perform(.dayCalendar))
        XCTAssertEqual(store.opened, .calendar)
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
        XCTAssertEqual(store.opened, .inbox)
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
        store.show(.inbox)
        XCTAssertEqual(store.newTodoTarget, .inboxLine)
        XCTAssertTrue(store.perform(.newTodo))
        XCTAssertNil(store.lastCommand?.bud, "The Inbox page's add line takes it")
        XCTAssertNil(store.modal)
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
