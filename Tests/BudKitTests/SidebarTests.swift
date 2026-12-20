import XCTest
@testable import BudKit

final class SidebarTests: XCTestCase {
    private let seed = Tree.sidebarSeed(now: Tree.stillNow)

    func testTheSidebarListsTheThreeViewsThenTheProjectsAndAreasThenTheArchive() {
        let areas = SidebarItem.areas(in: seed)
        XCTAssertFalse(areas.isEmpty)
        let items = SidebarItem.items(in: seed)
        XCTAssertEqual(Array(items.prefix(3)), [.today, .inbox, .calendar])
        XCTAssertEqual(items.last, .archive)
        XCTAssertEqual(items.filter { if case .area = $0 { return true } else { return false } }, areas.map { .area($0.id) })
    }

    func testOnlyTheRootsChildrenHaveAnAreasRow() {
        let rows = Set(SidebarItem.items(in: seed).compactMap { item -> UUID? in
            if case .area(let id) = item { return id }
            return nil
        })
        let below = seed.buds.filter { $0.parent != rootID }
        XCTAssertFalse(below.isEmpty, "The seed has buds below the root")
        for bud in below { XCTAssertFalse(rows.contains(bud.id), "\(bud.text) is below the root") }
        XCTAssertTrue(seed.inbox().allSatisfy { !rows.contains($0.id) }, "The Inbox has no rows")
    }

    func testAClosedAreaLeavesTheSidebarForTheArchive() {
        var tree = seed
        let area = tree.add("Spring fair", todo: false, under: rootID)
        tree.add("Book the hall", todo: true, under: area.id)
        XCTAssertTrue(SidebarItem.items(in: tree).contains(.area(area.id)))
        tree.update(area.id, text: area.text, todo: true)
        XCTAssertFalse(SidebarItem.items(in: tree).contains(.area(area.id)), "A to-do at the top is a project")
        _ = tree.close(area.id, cascade: true)
        XCTAssertFalse(SidebarItem.items(in: tree).contains(.area(area.id)))
    }

    func testAnAreaRowIsItsEmojiAndItsNameAndNothingElse() {
        var tree = Tree()
        let area = tree.add("🚀 Launch", todo: false, under: rootID)
        let plain = tree.add("Garden", todo: false, under: rootID)
        tree.add("Plan", todo: false, under: area.id)
        tree.add("Beds", todo: false, under: plain.id)
        let rows = SidebarItem.areas(in: tree)
        XCTAssertEqual(rows.map(\.emoji), ["🚀", nil])
        XCTAssertEqual(rows.map(\.name), ["Launch", "Garden"])
        XCTAssertEqual(rows.map(\.id), [area.id, plain.id])
        XCTAssertEqual(Mirror(reflecting: rows[0]).children.map(\.label), ["id", "emoji", "name"], "No count and no badge")
    }

    func testAnAreasOwnEmojiComesBeforeItsName() {
        var tree = Tree()
        let area = tree.add("Garden", todo: false, under: rootID)
        tree.setEmoji(area.id, "🌱")
        let named = tree.add("🚀 Launch", todo: false, under: rootID)
        tree.setEmoji(named.id, "📦")
        tree.add("Beds", todo: false, under: area.id)
        tree.add("Plan", todo: false, under: named.id)
        let rows = SidebarItem.areas(in: tree)
        XCTAssertEqual(rows.map(\.emoji), ["🌱", "📦"])
        XCTAssertEqual(rows.map(\.name), ["Garden", "Launch"], "one emoji only")
        tree.setEmoji(area.id, "two words")
        XCTAssertEqual(tree.bud(area.id)?.emoji, "🌱", "a text that is not one emoji changes nothing")
        tree.setEmoji(area.id, "")
        XCTAssertNil(tree.bud(area.id)?.emoji, "an empty text clears it")
    }

    func testANameThatIsOnlyAnEmojiKeepsItAsTheName() {
        XCTAssertEqual(AreaRow.split("🌱").0, nil)
        XCTAssertEqual(AreaRow.split("🌱").1, "🌱")
        XCTAssertEqual(AreaRow.split("1 Garden").0, nil, "A digit is not an emoji")
    }

    func testABudOpensInTheAreaItLivesIn() throws {
        let area = try XCTUnwrap(seed.children(of: rootID).first { seed.hasChildren($0.id) })
        let child = try XCTUnwrap(seed.children(of: area.id).first)
        XCTAssertEqual(SidebarItem.area(containing: area.id, in: seed), area.id)
        XCTAssertEqual(SidebarItem.area(containing: child.id, in: seed), area.id)
        for deep in seed.walk(under: child.id) {
            XCTAssertEqual(SidebarItem.area(containing: deep.id, in: seed), area.id)
        }
        XCTAssertNil(SidebarItem.area(containing: rootID, in: seed))
        XCTAssertNil(SidebarItem.area(containing: UUID(), in: seed))
        if let inboxed = seed.inbox().first { XCTAssertNil(SidebarItem.area(containing: inboxed.id, in: seed)) }
    }
}

#if canImport(SwiftUI)
@MainActor
final class SidebarStoreTests: XCTestCase {
    func testTheMacOpensOnToday() {
        XCTAssertEqual(BudStore(fileURL: nil).opened, .today)
    }

    /// A store drawn as the Mac's sidebar, over the seed laid out in areas.
    private func sidebarStore() -> BudStore {
        let tree = Tree.sidebarSeed()
        let store = BudStore(vault: MemoryVault(tree: tree, fileURL: nil), tree: tree)
        store.dayFace = true
        return store
    }

    func testOpeningAProjectsRowMakesItThePageTheDocumentsCommandsActOn() throws {
        let store = sidebarStore()
        let project = try XCTUnwrap(SidebarItem.looseProjects(in: store.tree).first).id
        store.place = .inbox
        store.show(.project(project))
        XCTAssertEqual(store.opened, .project(project))
        XCTAssertEqual(store.center, project)
        XCTAssertNil(store.place)
        XCTAssertEqual(store.page, project)
        XCTAssertTrue(store.allows(.closeOrReopen))
        store.show(.today)
        XCTAssertNil(store.page, "Today draws no bud's page")
        XCTAssertFalse(store.allows(.closeOrReopen))
    }

    func testTheClassicViewsAreOutOfReachAndTheCalendarKeyOpensItsRow() {
        let store = sidebarStore()
        for id in [Command.ID.canvas, .files, .board] {
            XCTAssertFalse(store.allows(id))
            XCTAssertFalse(store.perform(id))
        }
        store.surface = .canvas
        XCTAssertEqual(store.surface, .files, "The canvas is not drawn here")
        XCTAssertFalse(store.perform(.calendar), "⌘4 is the first area's here")
        XCTAssertTrue(store.perform(.dayCalendar))
        XCTAssertEqual(store.opened, .calendar)
        store.show(.today)
        XCTAssertTrue(store.perform(.dayCalendar), "Again, with the calendar already the surface")
        XCTAssertEqual(store.opened, .calendar)
    }

    func testGoAnywhereAlwaysLandsOnSomethingShown() throws {
        let store = sidebarStore()
        let area = try XCTUnwrap(SidebarItem.areas(in: store.tree).first)
        let inside = try XCTUnwrap(store.tree.children(of: area.id).first)
        store.go(.bud(inside.id), inFiles: false)
        XCTAssertEqual(store.opened, .area(area.id))
        XCTAssertEqual(store.page, inside.id)

        store.show(.today)
        store.go(.bud(inside.id), inFiles: false)
        XCTAssertEqual(store.opened, .area(area.id), "The same bud again reopens it")

        store.go(.destination(.archive), inFiles: false)
        XCTAssertEqual(store.opened, .archive)
        XCTAssertEqual(store.place, .archive)
        for (destination, place) in [(Destination.inbox, Place.inbox), (.trash, .trash)] {
            store.go(.destination(destination), inFiles: false)
            XCTAssertNil(store.opened, "\(destination.rawValue) is a page with no row")
            XCTAssertEqual(store.place, place)
            XCTAssertEqual(store.surface, .files)
        }
        store.go(.destination(.today), inFiles: false)
        XCTAssertNil(store.opened)
        XCTAssertEqual(store.lens, .today)
        store.go(.destination(.everything), inFiles: false)
        XCTAssertNil(store.opened)
        XCTAssertEqual(store.center, rootID)
        if let inboxed = store.tree.inbox().first {
            store.show(.today)
            store.go(.bud(inboxed.id), inFiles: false)
            XCTAssertNil(store.opened)
            XCTAssertEqual(store.place, .inbox)
        }
    }

    func testAClosedThreadOpensUnderTheArchive() throws {
        let store = sidebarStore()
        let thread = try XCTUnwrap(store.add("Spring fair", todo: true, under: rootID))
        store.close(thread.id, cascade: true)
        store.show(.archive)
        store.openAsFile(thread.id)
        XCTAssertEqual(store.opened, .archive)
        XCTAssertEqual(store.page, thread.id)
    }

    func testAnOpenAreaThatGoesFallsBackToToday() throws {
        let store = sidebarStore()
        let area = try XCTUnwrap(store.add("Spring fair", todo: false, under: rootID))
        store.show(.area(area.id))
        store.trash(area.id)
        XCTAssertEqual(store.opened, .today)

        let moved = try XCTUnwrap(store.add("Old notes", todo: false, under: rootID))
        store.show(.area(moved.id))
        store.keepAsTemplate(moved.id)
        XCTAssertNotEqual(store.opened, .area(moved.id))
    }

    func testOpeningAnAreaMakesItTheCenter() throws {
        let store = BudStore(fileURL: nil)
        let area = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.place = .inbox
        store.show(.area(area.id))
        XCTAssertEqual(store.opened, .area(area.id))
        XCTAssertEqual(store.center, area.id)
        XCTAssertNil(store.place)
        store.show(.calendar)
        XCTAssertEqual(store.opened, .calendar)
    }

    func testTheGearOpensTheSettingsCard() {
        let store = BudStore(fileURL: nil)
        XCTAssertNil(store.modal)
        store.openSettings()
        XCTAssertEqual(store.modal, .settings)
    }
}
#endif
