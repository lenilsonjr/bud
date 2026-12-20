import XCTest
@testable import BudKit

extension SidebarItem {
    /// The open projects right under `parent`, an area or the root, as the sidebar's sections
    /// read them.
    static func projects(of parent: UUID, in tree: Tree) -> [AreaRow] {
        let section = sections(in: tree)
        return section.projects(under: parent).compactMap { tree.bud($0).map(AreaRow.init) }
    }

    /// The projects in no area.
    static func looseProjects(in tree: Tree) -> [AreaRow] { projects(of: rootID, in: tree) }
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

    func testAnEmptyFolderIsAnAreaAndAPlainToDoNoProject() {
        var world = World()
        let made = world.tree.add("New area", todo: false, under: rootID).id
        let project = world.tree.add("New project", todo: true, under: world.other).id
        XCTAssertFalse(SidebarItem.items(in: world.tree).contains(.area(made)), "An empty note is a loose note")
        XCTAssertFalse(SidebarItem.items(in: world.tree).contains(.project(project)), "A plain to-do is no project")
        XCTAssertTrue(SidebarItem.items(in: world.tree, folders: [made]).contains(.area(made)), "Made as a folder")
        let onDisk = world.tree.add("Trips", todo: false, under: rootID).id
        world.tree.buds[world.tree.buds.firstIndex { $0.id == onDisk }!].folder = true
        XCTAssertTrue(SidebarItem.items(in: world.tree).contains(.area(onDisk)), "The vault calls it a folder")
        let sections = SidebarItem.sections(in: world.tree) { $0.id == project || SidebarItem.isProject($0, in: world.tree) }
        XCTAssertEqual(sections.projects(under: world.other), [project], "The store's test says which to-dos are projects")
    }

    func testEachBudBelongsToTheRowOfItsProjectOrItsArea() {
        let world = World()
        let tree = world.tree
        func row(_ id: UUID) -> SidebarItem? { SidebarItem.row(for: id, in: tree)?.row }
        XCTAssertEqual(row(world.area), .area(world.area))
        XCTAssertEqual(row(world.first), .project(world.first))
        XCTAssertEqual(row(world.sub), .project(world.first), "Under a project with a row: the project's")
        let notes = tree.children(of: world.area).first { $0.text == "Meeting notes" }!.id
        XCTAssertEqual(row(notes), .area(world.area))
        XCTAssertEqual(row(world.done), .area(world.area), "A done project has no row: its area's")
        XCTAssertEqual(row(world.loose), .project(world.loose))
        let inside = tree.children(of: world.loose).first!.id
        XCTAssertEqual(row(inside), .project(world.loose))
        XCTAssertNil(row(world.note), "A loose note has no row")
        XCTAssertEqual(SidebarItem.row(for: world.sub, in: tree)?.top.id, world.area, "The top comes with the row")
        XCTAssertEqual(SidebarItem.row(for: world.note, in: tree)?.top.id, world.note)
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
        func kind(_ id: UUID, folders: Set<UUID> = []) -> PageKind? {
            PageKind.of(id, in: tree, isFolder: { tree.bud($0)?.parent == rootID }, isProject: { _ in false }, folders: folders)
        }
        XCTAssertEqual(kind(world.loose), .project)
        XCTAssertEqual(kind(world.area), .area)
        XCTAssertEqual(kind(world.note), .document)
        XCTAssertEqual(kind(world.note, folders: [world.note]), .area, "One made as a folder is an area at once")
    }

    func testAnOlderSampleStillReadsAsTheSample() {
        XCTAssertTrue(OldBuds.isSample(Tree.seed()))
        XCTAssertTrue(OldBuds.isSample(Tree.seedAsMade()), "Its projects at the top, as it was first made")
    }

    func testACardsAreaIsTheSidebarsAreaAndNoLooseProject() {
        let world = World()
        let lookup = TodoLookup(world.tree)
        let inLoose = world.tree.children(of: world.loose).first!.id
        XCTAssertNil(lookup.area(of: inLoose), "A loose project is no area")
        XCTAssertNil(lookup.area(of: world.loose))
        XCTAssertNil(lookup.area(of: world.note), "Nor is a loose note")
        XCTAssertEqual(lookup.area(of: world.sub)?.id, world.area)
        XCTAssertEqual(lookup.area(of: world.area)?.id, world.area)
        var tree = world.tree
        let made = tree.add("New area", todo: false, under: rootID).id
        XCTAssertNil(TodoLookup(tree).area(of: made))
        XCTAssertEqual(TodoLookup(tree, folders: [made]).area(of: made)?.id, made, "Made as a folder")
        XCTAssertEqual(
            Set(SidebarItem.areas(in: tree, folders: [made]).map(\.id)),
            Set(tree.children(of: rootID).compactMap { TodoLookup(tree, folders: [made]).area(of: $0.id)?.id }),
            "The cards and the sidebar list the same areas")
    }

    func testSeedHasALooseProjectAndTwoAreasWithTheirProjects() throws {
        let tree = Tree.seed(now: Tree.stillNow)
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
        let vault = MemoryVault(tree: Tree.seed())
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

    func testANewEmptyAreaIsAFolderAndStaysAnAreaAfterAReload() async throws {
        let (store, _) = await loaded()
        let made = try XCTUnwrap(store.addArea())
        XCTAssertTrue(store.madeFolders.contains(made.id), "Made as a folder")
        XCTAssertEqual(store.pageKind(made.id), .area)
        await store.settle()
        await store.reload()
        XCTAssertTrue(store.sidebarItems.contains(.area(made.id)))
        XCTAssertTrue(store.areas.contains { $0.id == made.id }, "The area picker lists it")
        XCTAssertEqual(store.pageKind(made.id), .area)
        let second = try XCTUnwrap(store.addArea())
        XCTAssertEqual(second.text, "New area 2", "A name taken at the top gets a number")
    }

    func testANoteInsideAProjectKeepsTheProjectsRowLit() async throws {
        let (store, _) = await loaded()
        let side = try area("Side project", in: store)
        let project = try XCTUnwrap(SidebarItem.projects(of: side, in: store.tree).first).id
        let note = try XCTUnwrap(store.tree.children(of: project).first { !$0.isTodo }).id
        store.show(.project(project))
        store.openAsFile(note)
        XCTAssertEqual(store.opened, .project(project))
        XCTAssertEqual(store.page, note)
        let loose = try XCTUnwrap(store.add("Ideas for the fair", todo: false, under: side))
        store.openAsFile(loose.id)
        XCTAssertEqual(store.opened, .area(side), "Right in the area: the area's row")
    }

    func testEscOnAProjectFromItsOwnRowGoesUpToItsArea() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        let project = try XCTUnwrap(SidebarItem.projects(of: routines, in: store.tree).first).id
        store.show(.project(project))
        store.closeProject()
        XCTAssertEqual(store.opened, .area(routines))
        XCTAssertNil(store.project)
        let loose = try XCTUnwrap(SidebarItem.looseProjects(in: store.tree).first).id
        store.show(.project(loose))
        store.closeProject()
        XCTAssertEqual(store.opened, .today, "A loose project goes up to Today")
        XCTAssertNil(store.project)
        // Over another row the project closes back to that row's own page.
        store.show(.area(routines))
        store.openProject(project)
        store.closeProject()
        XCTAssertEqual(store.opened, .area(routines))
        XCTAssertNil(store.project)
    }

    func testAFoldedAreaUnfoldsForAProjectMadeOrOpenedInIt() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        let project = try XCTUnwrap(SidebarItem.projects(of: routines, in: store.tree).first).id
        store.toggleFold(routines)
        store.show(.project(project))
        XCTAssertFalse(store.foldedAreas.contains(routines), "Opened from Go anywhere")
        XCTAssertTrue(store.sidebarItems.contains(.project(project)))
        store.toggleFold(routines)
        let made = try XCTUnwrap(store.addProject(under: routines))
        XCTAssertFalse(store.foldedAreas.contains(routines))
        XCTAssertTrue(store.sidebarItems.contains(.project(made.id)))
    }

    func testASidebarRowNeverFilesIntoTheInboxNorPlansOntoToday() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        let project = try XCTUnwrap(SidebarItem.projects(of: routines, in: store.tree).first).id
        let loose = try XCTUnwrap(SidebarItem.looseProjects(in: store.tree).first).id
        let made = try XCTUnwrap(store.addProject(under: routines)).id
        for id in [routines, project, loose, made] {
            XCTAssertFalse(store.takesIntoInbox(id))
            XCTAssertFalse(store.fileInInbox(id))
            XCTAssertFalse(store.land(id, on: .today))
        }
        XCTAssertEqual(store.tree.bud(made)?.parent, routines)
        XCTAssertNil(store.tree.bud(made)?.when)
        let inside = try XCTUnwrap(store.tree.children(of: project).first { $0.isTodo && !$0.isDone }).id
        XCTAssertTrue(store.takesIntoInbox(inside), "A to-do inside a project still files")
    }

    func testAnEmptyNewProjectKeepsItsRowAfterARelaunch() async throws {
        let defaults = try freshDefaults()
        let vault = MemoryVault(tree: Tree.seed())
        let store = BudStore(vault: vault, defaults: defaults)
        await store.reload()
        store.dayFace = true
        let routines = try area("Routines", in: store)
        let made = try XCTUnwrap(store.addProject(under: routines)).id
        await store.settle()
        let relaunched = BudStore(vault: vault, defaults: defaults)
        await relaunched.reload()
        XCTAssertTrue(relaunched.sidebarItems.contains(.project(made)), "Still a project with nothing inside")
        relaunched.add("Draft the outline", todo: true, under: made)
        XCTAssertFalse(relaunched.madeProjects.contains(made), "A to-do inside makes it a project for good")
        XCTAssertTrue(relaunched.sidebarItems.contains(.project(made)))
    }

    func testTheArrowsStepFromTheAreaOfAProjectItsFoldHides() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store), side = try area("Side project", in: store)
        let project = try XCTUnwrap(SidebarItem.projects(of: routines, in: store.tree).first).id
        store.show(.project(project))
        store.toggleFold(routines)
        XCTAssertEqual(store.litRow, .area(routines), "The area lights while its fold hides the project")
        XCTAssertTrue(store.stepSidebar(by: 1))
        XCTAssertEqual(store.opened, .area(side))
        store.toggleFold(routines)
        store.show(.project(project))
        store.toggleFold(routines)
        XCTAssertTrue(store.stepSidebar(by: -1))
        let loose = try XCTUnwrap(SidebarItem.looseProjects(in: store.tree).first).id
        XCTAssertEqual(store.opened, .project(loose), "The row above the area")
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
