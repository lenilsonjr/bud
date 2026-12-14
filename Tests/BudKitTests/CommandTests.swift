import XCTest
@testable import BudKit

final class CommandTests: XCTestCase {
    func testTheTableHoldsEveryKeyTheAppAnswersTo() throws {
        XCTAssertEqual(Command.all.map(\.id), Command.ID.allCases, "Every id has one row, in the table's order")
        let expected: [Command.ID: (String, Command.Scope, Key)] = [
            .goAnywhere: ("Go anywhere", .everywhere, Key("k", .command)),
            .capture: ("Capture", .everywhere, Key(.space, .option)),
            .goAnywhereDesktop: ("Go anywhere from the desktop", .everywhere, Key(.space, [.option, .shift])),
            .undo: ("Undo", .everywhere, Key("z", .command)),
            .canvas: ("Canvas", .everywhere, Key("1", .command)),
            .files: ("Files", .everywhere, Key("2", .command)),
            .board: ("Board", .everywhere, Key("3", .command)),
            .calendar: ("Calendar", .everywhere, Key("4", .command)),
            .shortcuts: ("Keyboard shortcuts", .everywhere, Key("/", .command)),
            .newUnderThis: ("New under this", .everywhere, Key("n")),
            .rowDown: ("Next row", .everywhere, Key(.downArrow)),
            .rowUp: ("Previous row", .everywhere, Key(.upArrow)),
            .choose: ("Choose", .everywhere, Key(.return)),
            .openInFiles: ("Open in Files", .everywhere, Key(.return, .command)),
            .close: ("Close", .everywhere, Key(.escape)),
            .open: ("Open", .canvas, Key(.space)),
            .back: ("Back", .canvas, Key(.escape)),
            .nextMatch: ("Next match", .canvas, Key("g", .command)),
            .previousMatch: ("Previous match", .canvas, Key("g", [.command, .shift])),
            .soil: ("Soil", .canvas, Key("j", .command)),
            .nest: ("Add inside the last one", .canvas, Key(.tab)),
            .rise: ("Back up a level", .canvas, Key(.tab, .shift)),
            .closeOrReopen: ("Close or reopen", .document, Key(.return, .command)),
            .read: ("Read", .document, Key(.escape)),
            .linkAsTyped: ("Link as typed", .document, Key(.tab)),
            .newTodo: ("New to-do", .everywhere, Key("n", .command)),
            .today: ("Today", .everywhere, Key("1", .command)),
            .inbox: ("Inbox", .everywhere, Key("2", .command)),
            .dayCalendar: ("Calendar", .everywhere, Key("3", .command)),
            .projects: ("Projects", .everywhere, Key("4", .command)),
            .firstArea: ("Areas, in the sidebar's order", .everywhere, Key("5", .command)),
            .nextSidebarRow: ("Next sidebar row", .everywhere, Key(.downArrow, .option)),
            .previousSidebarRow: ("Previous sidebar row", .everywhere, Key(.upArrow, .option)),
            .toggleRail: ("Show or hide the calendar", .everywhere, Key("r", .command)),
            .check: ("Check", .list, Key(.space)),
            .trash: ("Move to the Trash", .list, Key(.delete, .command)),
            .closeProject: ("Close the project", .list, Key("[", .command)),
            .reopenInArea: ("Reopen in its area", .list, Key("r", [.command, .shift])),
            .copyLink: ("Copy link", .list, Key("l", .command)),
            .moveTo: ("Move to…", .list, Key("m", [.command, .shift])),
            .addTodoInside: ("Add a to-do inside", .list, Key("n", [.command, .shift])),
            .moveUp: ("Move up", .list, Key(.upArrow, .command)),
            .moveDown: ("Move down", .list, Key(.downArrow, .command)),
            .planToday: ("Today", .list, Key("t", .command)),
            .pickWhen: ("When…", .list, Key("s", .command)),
            .pickDeadline: ("Deadline…", .list, Key("d", [.command, .shift])),
            .renameLine: ("Rename", .list, Key("e", .command)),
            .preview: ("Quick Look", .area, Key(.space)),
            .openBelow: ("Open", .area, Key(.downArrow, .command)),
            .upALevel: ("Up a level", .area, Key(.upArrow, .command)),
            .nextCard: ("Next card", .area, Key(.rightArrow)),
            .previousCard: ("Previous card", .area, Key(.leftArrow)),
            .previousRange: ("Previous", .calendar, Key(.leftArrow)),
            .nextRange: ("Next", .calendar, Key(.rightArrow)),
            .calendarToday: ("Today", .calendar, Key("t")),
            .previousDay: ("Previous day", .day, Key(.leftArrow)),
            .nextDay: ("Next day", .day, Key(.rightArrow)),
            .backToToday: ("Back to today", .day, Key("t")),
        ]
        let inPlace: Set<Command.ID> = [
            .undo, .rowDown, .rowUp, .choose, .openInFiles, .close, .nest, .rise, .linkAsTyped,
            .check, .trash, .closeProject, .preview, .openBelow, .upALevel, .nextCard, .previousCard,
            .previousRange, .nextRange, .calendarToday, .nextSidebarRow, .previousSidebarRow,
            .previousDay, .nextDay, .backToToday, .reopenInArea, .copyLink, .moveTo,
            .addTodoInside, .moveUp, .moveDown, .planToday, .pickWhen, .pickDeadline, .renameLine,
        ]
        for id in Command.ID.allCases {
            let command = Command.of(id)
            let (name, scope, key) = try XCTUnwrap(expected[id], "\(id) is in the table and the test")
            XCTAssertEqual(command.name, name)
            XCTAssertEqual(command.scope, scope)
            XCTAssertEqual(command.key, key)
            XCTAssertEqual(command.inPlace, inPlace.contains(id), "\(id) acts where it is bound or through the store")
            XCTAssertEqual(Keys.key(for: id), key, "The binding reads the default while nothing is recorded over it")
        }
    }

    func testNoTwoCommandsInTheSameScopeShareAKeyOnEitherFace() {
        for day in [false, true] {
            for scope in Command.Scope.allCases {
                let keys = Command.all(in: scope, dayFace: day).map(\.key)
                XCTAssertEqual(keys.count, Set(keys).count, "\(scope) binds each key once")
            }
        }
    }

    func testEachFaceHasItsOwnRows() {
        let classic: Set<Command.ID> = [.canvas, .files, .board, .calendar, .newUnderThis, .openInFiles, .open, .back, .nextMatch, .previousMatch, .soil, .nest, .rise]
        for command in Command.all {
            switch command.face {
            case .classic: XCTAssertTrue(classic.contains(command.id), "\(command.id)")
            case .both: XCTAssertFalse(classic.contains(command.id), "\(command.id)")
            case .day: XCTAssertTrue([Command.Scope.everywhere, .day, .list, .area, .calendar].contains(command.scope), "\(command.id)")
            }
        }
        XCTAssertEqual(Command.all(in: .canvas, dayFace: true), [], "The canvas is behind the flag")
    }

    func testEachScopeListsItsCommandsInTheTablesOrder() {
        XCTAssertEqual(Command.all(in: .canvas).map(\.id), [.open, .back, .nextMatch, .previousMatch, .soil, .nest, .rise])
        XCTAssertEqual(Command.all(in: .files), [])
        XCTAssertEqual(Command.all(in: .document).map(\.id), [.closeOrReopen, .read, .linkAsTyped])
        XCTAssertEqual(Command.all(in: .list).map(\.id), [
            .check, .trash, .closeProject, .reopenInArea, .copyLink, .moveTo,
            .addTodoInside, .moveUp, .moveDown, .planToday, .pickWhen, .pickDeadline, .renameLine,
        ])
        XCTAssertEqual(Command.all(in: .area).map(\.id), [.preview, .openBelow, .upALevel, .nextCard, .previousCard])
        XCTAssertEqual(Command.all(in: .calendar).map(\.id), [.previousRange, .nextRange, .calendarToday])
        XCTAssertEqual(Command.Scope.allCases.flatMap(Command.all(in:)).count, Command.all.count)
    }

    func testTheMenuBarListsTheRowsTheStorePerformsUnderTheScopesThatHaveOne() {
        let listed = Command.menuScopes().flatMap { Command.menu(in: $0) }
        XCTAssertEqual(listed.map(\.id), [.goAnywhere, .capture, .goAnywhereDesktop, .canvas, .files, .board, .calendar, .shortcuts, .newUnderThis, .open, .back, .nextMatch, .previousMatch, .soil, .closeOrReopen, .read])
        XCTAssertTrue(listed.allSatisfy { !$0.inPlace })
        XCTAssertEqual(Command.menuScopes(), [.everywhere, .canvas, .document], "Files has no row of its own yet")
        let day = Command.menuScopes(dayFace: true).flatMap { Command.menu(in: $0, dayFace: true) }
        XCTAssertEqual(day.map(\.id), [.goAnywhere, .capture, .goAnywhereDesktop, .shortcuts, .today, .inbox, .dayCalendar, .projects, .firstArea, .toggleRail, .closeOrReopen, .read])
        XCTAssertEqual(Command.menuScopes(dayFace: true), [.everywhere, .document])
        XCTAssertEqual(Command.fileMenu(dayFace: true).map(\.id), [.newTodo], "New to-do takes New Window's place")
        XCTAssertEqual(Command.fileMenu(dayFace: false), [], "The classic face keeps New Window")
        XCTAssertTrue(Command.all.allSatisfy { $0.menu == .commands || $0.id == .newTodo })
    }

    func testNoTwoMenuRowsShareAModifiedKeyWhateverTheirScope() {
        // A menu key equivalent is answered before any view sees the key, so a modified key can
        // stand for one row only. A bare key is no equivalent: Esc is Back on the canvas and
        // Read on a page.
        let keys = Command.menuScopes().flatMap { Command.menu(in: $0) }.map(\.key).filter(\.hasModifiers)
        XCTAssertEqual(keys.count, Set(keys).count)
        let day = Command.menuScopes(dayFace: true).flatMap { Command.menu(in: $0, dayFace: true) }.map(\.key).filter(\.hasModifiers)
        XCTAssertEqual(day.count, Set(day).count, "The sidebar's ⌘1 is Today's, not the canvas's")
        XCTAssertEqual(keys.filter { $0 == Key(.return, .command) }.count, 1, "The page's Close or reopen alone has the key")
    }

    func testAKeyDrawsItselfTheWayTheBoardDoes() {
        XCTAssertEqual(Key("k", .command).label, "⌘K")
        XCTAssertEqual(Key("g", [.command, .shift]).label, "⇧⌘G")
        XCTAssertEqual(Key(.space, .option).label, "⌥Space")
        XCTAssertEqual(Key(.escape).label, "Esc")
        XCTAssertEqual(Key(.return, .command).label, "⌘↩")
        XCTAssertEqual(Key(.tab, [.shift, .control]).label, "⌃⇧⇥")
        XCTAssertEqual(Key(.upArrow).label + Key(.downArrow).label, "↑↓")
        XCTAssertEqual(Key("/", .command).label, "⌘/")
        XCTAssertEqual(Key(.space, [.option, .shift]).label, "⌥⇧Space")
        XCTAssertEqual(Key(.delete, .command).label + Key(.leftArrow).label + Key(.rightArrow).label, "⌘⌫←→")
    }

    func testTheSystemWideKeysAreRowsOfTheTable() {
        XCTAssertEqual(Command.systemWide, [.capture, .goAnywhereDesktop])
        for id in Command.systemWide {
            XCTAssertTrue(Command.of(id).key.hasModifiers, "\(id) needs a modifier to be heard from the desktop")
            XCTAssertNotNil(PhysicalKey(Command.of(id).key), "\(id) sits somewhere on the US keyboard, to be registered before anything is recorded")
            XCTAssertEqual(Command.of(id).scope, .everywhere)
            XCTAssertFalse(Command.of(id).inPlace, "The menu bar lists it, so System Settings can rebind it by name")
        }
    }

    func testOnlyAModifiedKeyCanStandInTheMenuBar() {
        XCTAssertTrue(Key("k", .command).hasModifiers)
        XCTAssertFalse(Key("n").hasModifiers)
        XCTAssertFalse(Key(.escape).hasModifiers)
        XCTAssertFalse(Key("o", .shift).hasModifiers, "Shift alone types a capital, so the key is bare")
        XCTAssertTrue(Key("g", [.command, .shift]).hasModifiers)
    }
}

#if canImport(SwiftUI)
import Combine

@MainActor
final class CommandStoreTests: XCTestCase {
    private func store() -> (BudStore, UUID) {
        let store = BudStore(fileURL: nil)
        let bud = store.tree.children(of: rootID).first { store.tree.hasChildren($0.id) }!.id
        return (store, bud)
    }

    func testACanvasCommandDoesNotFireInFilesNorADocumentCommandOnTheCanvas() {
        let (store, bud) = store()
        store.surface = .files
        XCTAssertFalse(store.allows(.open))
        XCTAssertFalse(store.perform(.open))
        XCTAssertNil(store.lastCommand)
        store.surface = .canvas
        XCTAssertTrue(store.perform(.open, on: bud))
        XCTAssertEqual(store.lastCommand?.command, .open)
        XCTAssertEqual(store.lastCommand?.bud, bud)
        XCTAssertFalse(store.perform(.read), "A document command waits for a page")
        store.openAsFile(bud)
        XCTAssertTrue(store.allows(.read))
        XCTAssertTrue(store.perform(.read))
        XCTAssertEqual(store.lastCommand?.command, .read)
    }

    func testADocumentCommandNeedsABudsPageNotAPlaceOrEverything() {
        let (store, bud) = store()
        store.openInbox()
        XCTAssertFalse(store.allows(.read))
        store.open(.today)
        XCTAssertFalse(store.allows(.read))
        store.openAsFile(rootID)
        XCTAssertFalse(store.allows(.read))
        store.openAsFile(bud)
        XCTAssertTrue(store.allows(.read))
    }

    func testNewUnderThisWorksUnderTheLitCardAndUnderThePageInFiles() {
        let (store, bud) = store()
        let lit = store.tree.children(of: bud).first!.id
        XCTAssertTrue(store.perform(.newUnderThis, on: lit))
        XCTAssertEqual(store.modal, .add(parent: lit))
        store.modal = nil
        store.openAsFile(bud)
        XCTAssertTrue(store.perform(.newUnderThis))
        XCTAssertEqual(store.modal, .add(parent: bud))
    }

    func testNewUnderThisIsRefusedInFilesWithoutABudsPage() {
        let (store, bud) = store()
        store.openInbox()
        XCTAssertFalse(store.allows(.newUnderThis))
        XCTAssertFalse(store.perform(.newUnderThis))
        store.open(.today)
        XCTAssertFalse(store.perform(.newUnderThis))
        store.openAsFile(rootID)
        XCTAssertFalse(store.perform(.newUnderThis))
        XCTAssertNil(store.modal)
        XCTAssertNil(store.lastCommand)
        store.surface = .canvas
        XCTAssertTrue(store.allows(.newUnderThis), "The canvas always has a target: the lit card or the center")
        XCTAssertTrue(store.perform(.newUnderThis, on: bud))
        XCTAssertEqual(store.modal, .add(parent: bud))
    }

    func testEveryMenuRowRunsThroughTheStoreAndEveryInPlaceRowIsLeftToItsControl() throws {
        let (store, bud) = store()
        let todo = try XCTUnwrap(store.add("Water the ferns", todo: true, under: bud))
        for command in Command.all where command.face.works(onDay: false) {
            store.modal = nil
            if command.scope == .document { store.openAsFile(todo.id) } else { store.surface = .canvas }
            XCTAssertEqual(store.perform(command.id, on: bud), !command.inPlace, "\(command.id)")
        }
        store.modal = nil
        store.surface = .canvas
        XCTAssertEqual(store.lastCommand?.command, Command.all.last { !$0.inPlace && $0.face != .day }?.id)
    }

    func testACardOverTheWindowTakesEveryKey() {
        let (store, bud) = store()
        store.modal = .capture
        XCTAssertFalse(store.allows(.goAnywhere))
        XCTAssertFalse(store.allows(.back))
        XCTAssertFalse(store.perform(.newUnderThis, on: bud))
        XCTAssertNil(store.lastCommand)
        store.modal = nil
        XCTAssertTrue(store.allows(.goAnywhere))
    }

    func testOpenNeedsTheLitCard() {
        let (store, bud) = store()
        XCTAssertTrue(store.allows(.open), "The menu lists Open on the canvas")
        XCTAssertFalse(store.perform(.open), "Space with nothing lit goes on")
        XCTAssertNil(store.lastCommand)
        XCTAssertTrue(store.perform(.open, on: bud))
        XCTAssertEqual(store.lastCommand?.bud, bud)
    }

    func testCloseOrReopenNeedsAToDosPage() throws {
        let (store, bud) = store()
        let note = try XCTUnwrap(store.add("A thought", todo: false, under: bud))
        store.openAsFile(note.id)
        XCTAssertTrue(store.allows(.read))
        XCTAssertFalse(store.allows(.closeOrReopen))
        XCTAssertFalse(store.perform(.closeOrReopen))
        let todo = try XCTUnwrap(store.add("Water the ferns", todo: true, under: bud))
        store.openAsFile(todo.id)
        XCTAssertTrue(store.allows(.closeOrReopen))
    }

    func testThePageIsABudsOwnInFilesAndNothingElse() {
        let (store, bud) = store()
        XCTAssertNil(store.page, "The canvas has no page")
        store.openAsFile(bud)
        XCTAssertEqual(store.page, bud)
        store.openAsFile(rootID)
        XCTAssertNil(store.page, "Everything is no bud's page")
        store.openInbox()
        XCTAssertNil(store.page)
    }

    func testTheSameCommandTwiceIsTwoChanges() {
        let (store, _) = store()
        store.perform(.back)
        let first = store.lastCommand
        store.perform(.back)
        XCTAssertNotEqual(store.lastCommand, first)
        XCTAssertEqual(store.lastCommand?.command, .back)
    }

    func testTheWindowsCommandsOpenGoAnywhereAndSwitchTheSurface() {
        let (store, _) = store()
        XCTAssertFalse(store.searching)
        store.perform(.goAnywhere)
        XCTAssertTrue(store.searching)
        store.perform(.files)
        XCTAssertEqual(store.surface, .files)
        store.perform(.board)
        XCTAssertEqual(store.surface, .board)
        store.perform(.calendar)
        XCTAssertEqual(store.surface, .calendar)
        store.perform(.canvas)
        XCTAssertEqual(store.surface, .canvas)
        store.perform(.capture)
        XCTAssertEqual(store.modal, .capture)
        store.searching = false
        store.perform(.goAnywhereDesktop)
        XCTAssertTrue(store.searching, "Inside the window the desktop's Go anywhere is the window's")
    }

    func testTheGoAnywhereKeyClosesWhatItOpened() {
        let (store, _) = store()
        XCTAssertTrue(store.perform(.goAnywhere))
        XCTAssertTrue(store.searching)
        XCTAssertTrue(store.perform(.goAnywhere))
        XCTAssertFalse(store.searching, "Pressed again, the key closes Go anywhere")
        store.perform(.goAnywhere)
        store.perform(.goAnywhereDesktop)
        XCTAssertTrue(store.searching, "The desktop's key leaves the window's Go anywhere up")
        store.openGoAnywhere()
        XCTAssertTrue(store.searching, "A button or a menu row only ever opens it")
    }

    func testTheRowChosenInGoAnywhereGoesTheSameWayFromTheWindowAndTheDesktop() throws {
        let (store, bud) = store()
        store.go(.bud(bud), inFiles: false)
        XCTAssertEqual(store.center, bud)
        XCTAssertEqual(store.surface, .canvas)
        store.go(.bud(bud), inFiles: true)
        XCTAssertEqual(store.surface, .files)
        XCTAssertEqual(store.page, bud, "⌘Return opens the bud in Files")
        let captured = try XCTUnwrap(store.capture("A thought"))
        store.go(.bud(captured.id), inFiles: false)
        XCTAssertTrue(store.inboxOpen, "An inbox bud opens the Inbox")
        store.go(.destination(.everything), inFiles: false)
        XCTAssertEqual(store.center, rootID)
        XCTAssertEqual(store.surface, .canvas, "Everything is the root on the canvas, as a bud is")
        store.go(.destination(.everything), inFiles: true)
        XCTAssertEqual(store.surface, .files, "Or its page in Files when asked")
        XCTAssertEqual(store.center, rootID)
        store.go(.destination(.today), inFiles: false)
        XCTAssertEqual(store.lens, .today)
        XCTAssertEqual(store.surface, .files)
        store.go(.destination(.todos), inFiles: false)
        XCTAssertEqual(store.lens, .todos)
        store.go(.destination(.pinned), inFiles: false)
        XCTAssertEqual(store.lens, .pinned)
        store.go(.destination(.archive), inFiles: false)
        XCTAssertEqual(store.place, .archive)
        XCTAssertNil(store.lens)
        store.go(.destination(.trash), inFiles: false)
        XCTAssertEqual(store.place, .trash)
        store.go(.destination(.inbox), inFiles: true)
        XCTAssertTrue(store.inboxOpen)
    }

    func testSwitchingThroughEveryViewKeepsTheCenter() {
        let (store, bud) = store()
        store.center = bud
        // Every view in turn, then back to the canvas.
        for view in Array(Surface.allCases.dropFirst()) + [.canvas] {
            XCTAssertTrue(store.perform(view.command))
            XCTAssertEqual(store.surface, view)
            XCTAssertEqual(store.center, bud, "\(view) keeps the center")
        }
    }

    func testAViewNotBuiltYetHasNoPageAndTakesNoCanvasOrDocumentKey() {
        let (store, bud) = store()
        store.openAsFile(bud)
        store.perform(.board)
        XCTAssertNil(store.page, "A quiet page is no bud's page")
        XCTAssertFalse(store.allows(.open))
        XCTAssertFalse(store.allows(.read))
        XCTAssertFalse(store.allows(.newUnderThis))
        XCTAssertTrue(store.allows(.goAnywhere))
        store.perform(.files)
        XCTAssertEqual(store.page, bud, "Back in Files the same bud is the page")
    }

    func testKeyboardShortcutsOpensTheSheetAndAgainClosesIt() {
        let (store, _) = store()
        XCTAssertTrue(store.allows(.shortcuts))
        XCTAssertTrue(store.perform(.shortcuts))
        XCTAssertEqual(store.modal, .shortcuts)
        XCTAssertTrue(store.allows(.shortcuts), "The sheet's own key closes it, the one key a card lets through")
        XCTAssertFalse(store.allows(.goAnywhere))
        XCTAssertTrue(store.perform(.shortcuts))
        XCTAssertNil(store.modal)
        store.surface = .files
        XCTAssertTrue(store.perform(.shortcuts), "Files has the key too")
        store.modal = .settings
        XCTAssertFalse(store.perform(.shortcuts), "Another card keeps every key")
        XCTAssertEqual(store.modal, .settings)
    }

    func testEveryKeyIsTheRecordersWhileARowRecords() throws {
        let keys = try freshLayout(desktop: false)
        let store = BudStore(fileURL: nil, keys: keys)
        store.perform(.shortcuts)
        keys.startRecording(.soil)
        XCTAssertFalse(store.allows(.shortcuts), "Not even the sheet's own key closes it")
        XCTAssertFalse(store.perform(.shortcuts))
        XCTAssertEqual(store.modal, .shortcuts)
        store.modal = nil
        XCTAssertFalse(store.allows(.goAnywhere), "The menu bar greys out whatever is up")
        XCTAssertFalse(store.allows(.undo))
        XCTAssertFalse(store.perform(.back))
        XCTAssertNil(store.lastCommand)
        store.modal = .shortcuts
        keys.cancelRecording()
        XCTAssertTrue(store.perform(.shortcuts))
        XCTAssertNil(store.modal)
    }

    func testTheStoreReadsTheLayoutItWasGivenAndTheAppsOtherwise() throws {
        XCTAssertTrue(BudStore(vault: MemoryVault(tree: Tree())).keys === Keys.layout, "The app's store reads the app's keys")
        let keys = try freshLayout(desktop: false)
        let store = BudStore(fileURL: nil, keys: keys)
        XCTAssertTrue(store.keys === keys)
        var changes = 0
        let feed = store.objectWillChange.sink { _ in changes += 1 }
        defer { feed.cancel() }
        keys.startRecording(.soil)
        XCTAssertGreaterThanOrEqual(changes, 1, "The layout's change goes out as the store's")
        XCTAssertFalse(store.allows(.goAnywhere), "The store's own layout is the one recording")
        XCTAssertNil(Keys.layout.recording, "The app's layout heard nothing")
        keys.cancelRecording()
        XCTAssertTrue(store.allows(.goAnywhere))
    }

    func testCloseOrReopenTicksThePage() throws {
        let (store, parent) = store()
        let todo = try XCTUnwrap(store.add("Water the ferns", todo: true, under: parent))
        store.openAsFile(todo.id)
        XCTAssertTrue(store.perform(.closeOrReopen))
        XCTAssertTrue(store.tree.bud(todo.id)?.isDone ?? false)
        XCTAssertTrue(store.perform(.closeOrReopen))
        XCTAssertFalse(store.tree.bud(todo.id)?.isDone ?? true)
    }
}
#endif
