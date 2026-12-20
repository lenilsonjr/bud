import XCTest
@testable import BudKit

extension Tree {
    /// The seed laid out as the sidebar reads a vault: Routines an area holding Health reset and
    /// Learn a language, Side project an area holding the newsletter, Q4 roadmap a project in no
    /// area, and Gift ideas a loose note.
    static func sidebarSeed(now: Date = Date()) -> Tree {
        var tree = seed(now: now)
        func id(_ title: String) -> UUID { tree.children(of: rootID).first { $0.text == title }!.id }
        let routines = id("Routines"), side = id("Side project")
        _ = tree.move(id("Health reset"), under: routines)
        _ = tree.move(id("Learn a language"), under: routines)
        _ = tree.move(id("Launch the newsletter"), under: side)
        return tree
    }
}

final class SidebarProjectsTests: XCTestCase {
    /// A loose note, a loose project, an area with two projects and a sub-project inside one, a
    /// done project, and an area of its own after it.
    private struct World {
        var tree = Tree()
        let note, loose, area, first, second, sub, done, other: UUID

        init() {
            note = tree.add("Gift ideas", todo: false, under: rootID).id
            loose = tree.add("Q4 roadmap", todo: true, under: rootID).id
            tree.add("Review the onboarding flow", todo: true, under: loose)
            area = tree.add("Garden club", todo: false, under: rootID).id
            first = tree.add("Launch the newsletter", todo: true, under: area).id
            tree.add("Meeting notes", todo: false, under: area)
            second = tree.add("Spring fair", todo: true, under: area).id
            tree.add("Book the hall", todo: true, under: second)
            sub = tree.add("Pick a name", todo: true, under: first).id
            tree.add("Shortlist three candidates", todo: true, under: sub)
            done = tree.add("Summer fair", todo: true, under: area).id
            tree.add("Pack the tables", todo: true, under: done)
            _ = tree.close(done, cascade: true)
            other = tree.add("Routines", todo: false, under: rootID).id
            tree.add("Morning walk", todo: false, under: other)
        }
    }

    func testTheSidebarListsLooseProjectsThenEachAreaWithItsOpenProjects() {
        let world = World()
        XCTAssertEqual(SidebarItem.items(in: world.tree), [
            .today, .inbox, .calendar,
            .project(world.loose),
            .area(world.area), .project(world.first), .project(world.second),
            .area(world.other),
            .archive,
        ], "No loose note, no sub-project, no done project")
    }

    func testAFoldedAreaHidesItsProjects() {
        let world = World()
        XCTAssertEqual(SidebarItem.items(in: world.tree, folded: [world.area]), [
            .today, .inbox, .calendar, .project(world.loose), .area(world.area), .area(world.other), .archive,
        ])
    }

    func testTheProjectsFollowTheirLevelsOrder() {
        var world = World()
        world.tree.setOrders([world.second: 1, world.first: 2] as [UUID: Double?], under: world.area)
        XCTAssertEqual(SidebarItem.projects(of: world.area, in: world.tree).map(\.id), [world.second, world.first])
    }

    func testOneMadeThisSessionShowsBeforeItHoldsAnything() {
        var world = World()
        let area = world.tree.add("New area", todo: false, under: rootID).id
        let project = world.tree.add("New project", todo: true, under: world.other).id
        XCTAssertFalse(SidebarItem.items(in: world.tree).contains(.area(area)), "An empty note is a loose note")
        XCTAssertFalse(SidebarItem.items(in: world.tree).contains(.project(project)), "A plain to-do is no project")
        let items = SidebarItem.items(in: world.tree, made: [area, project])
        XCTAssertTrue(items.contains(.area(area)))
        XCTAssertEqual(items.firstIndex(of: .project(project)), items.firstIndex(of: .area(world.other)).map { $0 + 1 })
    }

    func testEachBudBelongsToTheRowOfItsAreaOrItsLooseProject() {
        let world = World()
        let tree = world.tree
        XCTAssertEqual(SidebarItem.row(for: world.area, in: tree), .area(world.area))
        XCTAssertEqual(SidebarItem.row(for: world.first, in: tree), .area(world.area))
        XCTAssertEqual(SidebarItem.row(for: world.sub, in: tree), .area(world.area))
        XCTAssertEqual(SidebarItem.row(for: world.done, in: tree), .area(world.area))
        XCTAssertEqual(SidebarItem.row(for: world.loose, in: tree), .project(world.loose))
        let inside = tree.children(of: world.loose).first!.id
        XCTAssertEqual(SidebarItem.row(for: inside, in: tree), .project(world.loose))
        XCTAssertNil(SidebarItem.row(for: world.note, in: tree), "A loose note has no row")
        XCTAssertNil(SidebarItem.row(for: rootID, in: tree))
        XCTAssertNil(SidebarItem.row(for: inboxID, in: tree))
        XCTAssertNil(SidebarItem.row(for: warehouseID, in: tree))
        var captured = tree
        let capture = captured.capture("A recipe to try", source: "mac", created: Tree.stillNow, id: UUID())
        XCTAssertNil(SidebarItem.row(for: capture.id, in: captured), "The Inbox has no row")
    }

    func testARootToDoOpensAsAProjectAndALooseNoteAsADocument() {
        let world = World()
        let tree = world.tree
        func kind(_ id: UUID, made: Set<UUID> = []) -> PageKind? {
            PageKind.of(id, in: tree, isFolder: { tree.bud($0)?.parent == rootID }, isProject: { _ in false }, madeArea: made.contains)
        }
        XCTAssertEqual(kind(world.loose), .project)
        XCTAssertEqual(kind(world.area), .area)
        XCTAssertEqual(kind(world.note), .document)
        XCTAssertEqual(kind(world.note, made: [world.note]), .area, "One made as an area is one at once")
    }

    func testSeedHasALooseProjectAndTwoAreasWithTheirProjects() throws {
        let tree = Tree.sidebarSeed(now: Tree.stillNow)
        let titles = SidebarItem.items(in: tree).compactMap { item -> String? in
            switch item {
            case .area(let id), .project(let id): return tree.bud(id)?.text
            case .today, .inbox, .calendar, .archive: return nil
            }
        }
        XCTAssertEqual(titles, ["Q4 roadmap", "Routines", "Health reset", "Learn a language", "Side project", "Launch the newsletter"])
    }
}

#if canImport(SwiftUI)
@MainActor
/// Named for the store tests the Mac's checks run, which these are.
final class SidebarStoreVaultTests: XCTestCase {
    private func until(_ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(2)
        while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    private func loaded() async -> (BudStore, MemoryVault) {
        let vault = MemoryVault(tree: Tree.sidebarSeed())
        let store = BudStore(vault: vault, defaults: (try? freshDefaults()) ?? .standard)
        await store.reload()
        await store.started()
        store.dayFace = true
        return (store, vault)
    }

    private func area(_ title: String, in store: BudStore) throws -> UUID {
        try XCTUnwrap(SidebarItem.areas(in: store.tree).first { $0.name == title }).id
    }

    func testAProjectDroppedWithinItsAreaKeepsItsPlaceAfterAReload() async throws {
        let (store, vault) = await loaded()
        let routines = try area("Routines", in: store)
        let projects = SidebarItem.projects(of: routines, in: store.tree).map(\.id)
        XCTAssertEqual(projects.count, 2)
        XCTAssertTrue(store.drop(projects[1], at: 0, in: projects))
        XCTAssertEqual(SidebarItem.projects(of: routines, in: store.tree).map(\.id), projects.reversed())
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Moved")
        let relaunched = BudStore(vault: vault)
        await relaunched.reload()
        XCTAssertEqual(SidebarItem.projects(of: routines, in: relaunched.tree).map(\.id), projects.reversed())
    }

    func testAProjectDroppedOnAnotherAreaMovesThere() async throws {
        let (store, vault) = await loaded()
        let routines = try area("Routines", in: store), side = try area("Side project", in: store)
        let project = try XCTUnwrap(SidebarItem.projects(of: routines, in: store.tree).first).id
        XCTAssertTrue(store.takes(project, into: side))
        XCTAssertTrue(store.land(project, on: .into(side)))
        XCTAssertEqual(store.tree.bud(project)?.parent, side)
        XCTAssertTrue(SidebarItem.items(in: store.tree).contains(.project(project)))
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Moved to Side project")
        let relaunched = BudStore(vault: vault)
        await relaunched.reload()
        XCTAssertEqual(SidebarItem.projects(of: side, in: relaunched.tree).map(\.id).last, project)
        store.toasts.current?.action.undo?()
        await until { store.tree.bud(project)?.parent == routines }
        XCTAssertEqual(store.tree.bud(project)?.parent, routines)
    }

    func testALooseProjectDropsIntoAnAreaAndAnAreaIntoNoProject() async throws {
        let (store, _) = await loaded()
        let side = try area("Side project", in: store), routines = try area("Routines", in: store)
        let loose = try XCTUnwrap(SidebarItem.looseProjects(in: store.tree).first).id
        let project = try XCTUnwrap(SidebarItem.projects(of: routines, in: store.tree).first).id
        XCTAssertTrue(store.takes(loose, into: side))
        XCTAssertFalse(store.takes(routines, into: project))
        XCTAssertFalse(store.takes(routines, into: loose))
    }

    func testAProjectsRowOpensItsPageLitAndItsAreasRowIsAboveIt() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        let project = try XCTUnwrap(SidebarItem.projects(of: routines, in: store.tree).first).id
        store.show(.project(project))
        XCTAssertEqual(store.opened, .project(project))
        XCTAssertEqual(store.project, project)
        XCTAssertEqual(store.page, project)
        XCTAssertEqual(store.newTodoTarget, .project(project))
        XCTAssertTrue(store.upFromProject())
        XCTAssertEqual(store.opened, .area(routines))
        XCTAssertNil(store.project)

        let loose = try XCTUnwrap(SidebarItem.looseProjects(in: store.tree).first).id
        store.show(.project(loose))
        XCTAssertFalse(store.upFromProject(), "A loose project has no row above it")
        XCTAssertEqual(store.opened, .project(loose))
    }

    func testTheArrowsStepThroughTheProjectRowsAndSkipAFoldedAreasOnes() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        let projects = SidebarItem.projects(of: routines, in: store.tree).map(\.id)
        store.show(.area(routines))
        XCTAssertTrue(store.stepSidebar(by: 1))
        XCTAssertEqual(store.opened, .project(projects[0]))
        store.show(.area(routines))
        store.toggleFold(routines)
        XCTAssertTrue(store.stepSidebar(by: 1))
        XCTAssertEqual(store.opened, .area(try area("Side project", in: store)))
        store.toggleFold(routines)
    }

    func testTheFoldedAreasAreKeptOnThisDevice() throws {
        let defaults = try freshDefaults()
        let area = UUID()
        let store = BudStore(fileURL: nil, defaults: defaults)
        XCTAssertTrue(store.foldedAreas.isEmpty, "Unfolded at first")
        store.toggleFold(area)
        XCTAssertEqual(BudStore(fileURL: nil, defaults: defaults).foldedAreas, [area])
        store.toggleFold(area)
        XCTAssertTrue(BudStore(fileURL: nil, defaults: defaults).foldedAreas.isEmpty)
    }

    func testANewProjectShowsAtOnceAndOpensLit() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        let made = try XCTUnwrap(store.addProject(under: routines))
        XCTAssertTrue(store.isProject(made.id))
        XCTAssertEqual(store.opened, .project(made.id))
        XCTAssertEqual(store.naming, made.id)
        XCTAssertTrue(store.sidebarItems.contains(.project(made.id)))
        let loose = try XCTUnwrap(store.addProject(under: rootID))
        XCTAssertEqual(store.sidebarItems.firstIndex(of: .project(loose.id)).map { store.sidebarItems[$0 + 1] }, .area(routines),
                       "A loose project sits above the areas")
        let area = try XCTUnwrap(store.addArea())
        XCTAssertTrue(store.sidebarItems.contains(.area(area.id)))
        XCTAssertEqual(store.opened, .area(area.id))
    }

    func testTheAreasMenuOffersNewProject() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        let project = try XCTUnwrap(SidebarItem.projects(of: routines, in: store.tree).first).id
        let place = BudMenuPlace(dayFace: true, reorder: true)
        func items(_ id: UUID) -> [BudMenuItem] {
            BudMenuModel.items(for: id, in: store.tree, kind: store.pageKind(id), at: place, today: store.today, calendar: store.calendar)
        }
        XCTAssertTrue(items(routines).contains(.newProject))
        XCTAssertFalse(items(project).contains(.newProject))
    }
}
#endif
