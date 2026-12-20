import XCTest
@testable import BudKit

/// Archive on an area: the drop and the menu offer it for an area as for a to-do, never for the
/// Archive place nor what is in it; the sidebar leaves the place out; a vault's `Archive` folder
/// reads as the place, listed under the archived areas in name order.
final class ArchiveAreasTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func action(_ id: UUID, in tree: Tree) -> BudDropAction? {
        BudDrag.action(for: id, on: .archive, in: tree, today: Tree.stillNow, calendar: calendar)
    }

    private func named(_ title: String, in tree: Tree) throws -> Bud {
        try XCTUnwrap(tree.buds.first { $0.text == title }, title)
    }

    func testArchiveTakesAnAreaButNotTheArchivePlaceNorABudInsideIt() throws {
        var tree = Tree.seed(now: Tree.stillNow)
        let routines = try named("Routines", in: tree)
        let gifts = try named("Gift ideas", in: tree)
        let walk = try named("A walk before the first meeting", in: tree)
        XCTAssertEqual(action(routines.id, in: tree), .archive, "An area")
        XCTAssertEqual(action(gifts.id, in: tree), .archive, "A note at the top: a root bud with no state")
        XCTAssertEqual(action(walk.id, in: tree), .archive, "A to-do keeps its rule")
        XCTAssertNil(action(archiveID, in: tree), "The Archive place itself")
        XCTAssertTrue(tree.move(routines.id, under: archiveID))
        XCTAssertNil(action(routines.id, in: tree), "An archived area is there already")
        XCTAssertNil(action(walk.id, in: tree), "A to-do inside an archived area")
        XCTAssertNil(action(try named("Health reset", in: tree).id, in: tree), "A project inside an archived area")
    }

    func testTheBudMenuOffersArchiveOnAnAreaAndNotInsideTheArchive() throws {
        var tree = Tree.seed(now: Tree.stillNow)
        let routines = try named("Routines", in: tree)
        let items = { (id: UUID) in
            BudMenuModel.items(
                for: id, in: tree, kind: .area, at: BudMenuPlace(dayFace: true), today: Tree.stillNow, calendar: self.calendar)
        }
        XCTAssertTrue(items(routines.id).contains(.archive))
        XCTAssertEqual(items(routines.id).suffix(2), [.archive, .trash])
        tree.move(routines.id, under: archiveID)
        XCTAssertFalse(items(routines.id).contains(.archive))
        XCTAssertEqual(
            RowSwipe.actions(for: try named("A walk before the first meeting", in: tree).id, in: tree, dayList: true, today: Tree.stillNow, calendar: calendar),
            [.trash], "No Archive on a swipe inside the Archive")
    }

    func testTheSidebarLeavesTheArchivePlaceAndWhatIsInItOut() throws {
        var tree = Tree.seed(now: Tree.stillNow)
        let routines = try named("Routines", in: tree)
        let health = try named("Health reset", in: tree)
        XCTAssertTrue(SidebarItem.items(in: tree).contains(.area(routines.id)))
        tree.move(routines.id, under: archiveID)
        let archived = try XCTUnwrap(tree.bud(routines.id))
        XCTAssertFalse(SidebarItem.isArea(archived, in: tree, folders: [routines.id]), "An area inside the Archive is not an area")
        XCTAssertFalse(SidebarItem.areas(in: tree, folders: [routines.id]).contains { $0.id == routines.id })
        let items = SidebarItem.items(in: tree, folders: [routines.id])
        XCTAssertFalse(items.contains(.area(routines.id)))
        XCTAssertFalse(items.contains(.area(archiveID)))
        XCTAssertFalse(items.contains(.project(health.id)))
        XCTAssertEqual(items.last, .archive)
        XCTAssertNil(SidebarItem.row(for: health.id, in: tree), "No row lights for what is in the Archive")
        XCTAssertNil(SidebarItem.count(of: .archive, in: tree), "The Archive row shows no count")
        XCTAssertEqual(PageKind.of(routines.id, in: tree, isFolder: { _ in true }, isProject: { _ in false }), .folder)
    }

    func testTheArchivedAreasAreInNameOrderAndTheirPlaceIsTheArchive() throws {
        var tree = Tree.seed(now: Tree.stillNow)
        let side = try named("Side project", in: tree)
        let routines = try named("Routines", in: tree)
        let launch = try named("Launch the newsletter", in: tree)
        tree.move(side.id, under: archiveID)
        tree.move(routines.id, under: archiveID)
        XCTAssertEqual(tree.archivedAreas().map(\.text), ["Routines", "Side project"])
        XCTAssertEqual(tree.place(of: side.id), .archive)
        XCTAssertEqual(tree.place(of: launch.id), .archive, "What is inside an archived area")
        XCTAssertTrue(tree.isInArchive(launch.id))
        XCTAssertEqual(tree.title(of: archiveID), "Archive")
        XCTAssertNil(tree.parent(of: archiveID))
        XCTAssertFalse(tree.walk(under: rootID).contains { $0.id == launch.id }, "Everything never sees it")
        // Through records and back, as a vault hands them over.
        let again = Tree(records: tree.records(), id: { UUID(uuidString: $0) ?? Bud.id(forPath: $0) })
        XCTAssertEqual(again.bud(side.id)?.parent, archiveID)
        XCTAssertEqual(again.bud(launch.id)?.parent, side.id)
    }

    func testAFinishedChapterStaysAtTheTopLevelThroughItsRecord() throws {
        var tree = Tree.seed(now: Tree.stillNow)
        let roadmap = try named("Q4 roadmap", in: tree)
        tree.close(roadmap.id, cascade: true)
        XCTAssertEqual(tree.place(of: roadmap.id), .everything, "A chapter stands at the top level, as the vault keeps it")
        let again = Tree(records: tree.records(), id: { UUID(uuidString: $0) ?? Bud.id(forPath: $0) })
        XCTAssertEqual(again.bud(roadmap.id)?.parent, rootID)
        XCTAssertEqual(again.archived().map(\.id), [roadmap.id])
        XCTAssertTrue(again.archivedAreas().isEmpty)
    }

    /// An Obsidian vault with an `Archive` folder of its own: what the core reads there is in
    /// the place, a file with a folder beside it one area with its children.
    func testAVaultsOwnArchiveFolderListsUnderTheArchivedAreas() throws {
        let records = [
            BudRecord(path: "Routines", title: "Routines", folder: true),
            BudRecord(path: "Routines/Weekly review.md", parent: "Routines", title: "Weekly review", kind: .todo, state: .open),
            BudRecord(path: "Archive/Pilot issue.md", title: "Pilot issue", place: .archive),
            BudRecord(path: "Archive/Old thing.md", title: "Old thing", place: .archive),
            BudRecord(
                path: "Archive/Old thing/Leftover.md", parent: "Archive/Old thing.md", title: "Leftover", kind: .todo, state: .open,
                place: .archive),
        ]
        let tree = Tree(records: records)
        XCTAssertEqual(tree.archivedAreas().map(\.text), ["Old thing", "Pilot issue"])
        let old = try named("Old thing", in: tree)
        XCTAssertEqual(tree.children(of: old.id).map(\.text), ["Leftover"])
        XCTAssertEqual(tree.children(of: rootID).map(\.text), ["Routines"], "Nothing of the Archive at the top")
        XCTAssertEqual(SidebarItem.areas(in: tree).map(\.name), ["Routines"])
        XCTAssertTrue(tree.archived().isEmpty, "No finished chapters")
        XCTAssertEqual(tree.records().filter { $0.place == .archive }.count, 3)
    }

    func testATrailUnderTheArchiveStartsAtTheArchiveAsItsCrumbDoes() throws {
        var tree = Tree.seed(now: Tree.stillNow)
        let routines = try named("Routines", in: tree)
        let walk = try named("A walk before the first meeting", in: tree)
        XCTAssertEqual(tree.trail(of: walk.id), ["Everything", "Routines", "Health reset"])
        tree.move(routines.id, under: archiveID)
        XCTAssertEqual(tree.trail(of: walk.id), ["Archive", "Routines", "Health reset"])
        XCTAssertEqual(tree.trail(of: routines.id), ["Archive"])
    }

    func testALinkedToDoInAnArchivedAreaIsNoPartOfALiveProject() throws {
        var tree = Tree.seed(now: Tree.stillNow)
        let issue = tree.add("Spring issue", todo: true, under: rootID)
        let layout = tree.add("Lay out the pages", todo: true, under: issue.id)
        let sale = tree.add("Spring plant sale", todo: false, under: rootID)
        tree.add("Price the seedlings", todo: true, under: sale.id)
        tree.setBody(issue.id, "- [[Price the seedlings]]")
        var line = try XCTUnwrap(tree.projects(on: Tree.stillNow, calendar: calendar).first { $0.project.id == issue.id })
        XCTAssertEqual(line.total, 2, "Linked while its area is live")
        tree.move(sale.id, under: archiveID)
        line = try XCTUnwrap(tree.projects(on: Tree.stillNow, calendar: calendar).first { $0.project.id == issue.id })
        XCTAssertEqual(line.total, 1, "Put away with its area")
        XCTAssertEqual(line.next?.id, layout.id)
    }

    func testTheInsideCountsReadEveryRowOverOneIndex() throws {
        var tree = Tree.seed(now: Tree.stillNow)
        let routines = try named("Routines", in: tree)
        let side = try named("Side project", in: tree)
        tree.move(routines.id, under: archiveID)
        let counts = tree.insideCounts(of: [routines.id, side.id, archiveID])
        XCTAssertEqual(counts[routines.id], tree.descendants(of: routines.id).count)
        XCTAssertEqual(counts[side.id], tree.descendants(of: side.id).count)
        XCTAssertEqual(counts[archiveID], tree.descendants(of: archiveID).count)
    }

    // MARK: the page's words

    func testTheArchiveHeadCountsChaptersAndAreasTogether() {
        XCTAssertEqual(PlaceText.archive(chapters: 2, areas: 2).line, "2 finished chapters · 2 areas")
        XCTAssertEqual(PlaceText.archive(chapters: 1, areas: 1).line, "1 finished chapter · 1 area")
        XCTAssertEqual(PlaceText.archive(chapters: 0, areas: 3).line, "3 areas")
        XCTAssertEqual(PlaceText.archive(chapters: 4).line, "4 finished chapters")
        XCTAssertNil(PlaceText.archive(chapters: 0, areas: 0).line)
    }

    func testAnArchivedAreasMenuOffersOpenRestoreCopyLinkAndTrash() {
        let items = ArchiveMenuModel.areaItems
        XCTAssertEqual(items, [.open, .restore, .copyLink, .trash])
        XCTAssertEqual(items.map(\.label.title), ["Open", "Restore", "Copy link", "Move to Trash"])
        XCTAssertEqual(ArchiveMenuModel.rows(items).map(\.dividerBefore), [false, false, false, true])
        XCTAssertEqual(items.map { $0.command.map { Keys.key(for: $0).label } }, ["↩", nil, "⌘L", "⌘⌫"])
    }
}

#if canImport(SwiftUI)
/// The store over a memory vault: Archive moves an area with its branch into the Archive place
/// and Undo puts it back where it stood; Restore moves it back to the top level.
@MainActor
final class ArchiveStoreVaultTests: XCTestCase {
    private func laidOut() async -> (BudStore, MemoryVault) {
        let vault = MemoryVault(tree: Tree.seed())
        let store = BudStore(vault: vault)
        await store.reload()
        await store.started()
        return (store, vault)
    }

    private func area(_ title: String, in store: BudStore) throws -> Bud {
        try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == title }, title)
    }

    func testArchiveMovesAnAreaWithItsBranchAndUndoPutsItBackWhereItWas() async throws {
        let (store, vault) = await laidOut()
        let routines = try area("Routines", in: store)
        let inside = Set(store.tree.descendants(of: routines.id))
        let level = store.tree.children(of: rootID).map(\.id)
        let open = store.tree.openCount(under: routines.id)
        XCTAssertGreaterThan(open, 0)
        XCTAssertTrue(store.fileInArchive(routines.id), "No dialog: nothing closes")
        XCTAssertNil(store.modal)
        XCTAssertEqual(store.tree.bud(routines.id)?.parent, archiveID)
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Archived Routines", "Once the vault has taken it")
        XCTAssertEqual(store.tree.bud(routines.id)?.parent, archiveID)
        XCTAssertEqual(Set(store.tree.descendants(of: routines.id)), inside, "Everything inside goes with it")
        XCTAssertEqual(store.tree.openCount(under: routines.id), open, "Nothing closes")
        XCTAssertEqual(store.tree.archivedAreas().map(\.id), [routines.id])
        XCTAssertFalse(store.areas.contains { $0.id == routines.id })
        let record = try await vault.snapshot().first { $0.path == routines.id.uuidString }
        XCTAssertEqual(record?.place, .archive)

        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        XCTAssertEqual(store.tree.bud(routines.id)?.parent, rootID)
        XCTAssertEqual(store.tree.children(of: rootID).map(\.id), level, "Back in its old place")
        XCTAssertEqual(Set(store.tree.descendants(of: routines.id)), inside)
        XCTAssertTrue(store.areas.contains { $0.id == routines.id })
    }

    func testRestoreMovesAnArchivedAreaBackToTheTopLevel() async throws {
        let (store, vault) = await laidOut()
        let side = try area("Side project", in: store)
        store.archive(side.id, cascade: false)
        await store.settle()
        XCTAssertEqual(store.tree.bud(side.id)?.parent, archiveID)
        store.restoreFromArchive(side.id)
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Restored Side project")
        XCTAssertEqual(store.tree.bud(side.id)?.parent, rootID)
        XCTAssertTrue(store.areas.contains { $0.id == side.id })
        let record = try await vault.snapshot().first { $0.path == side.id.uuidString }
        XCTAssertEqual(record?.place, .everything)

        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        XCTAssertEqual(store.tree.bud(side.id)?.parent, archiveID, "Undo archives it again")
    }

    /// A move the vault refuses, as a name the Archive folder holds already: the area comes back
    /// at the top level, the refusal is the one toast, and no Undo for a move that never was.
    func testAnArchiveTheVaultRefusesOffersNoUndo() async throws {
        let (store, vault) = await laidOut()
        let routines = try area("Routines", in: store)
        await vault.refuseNextMove(.refused("A file with that name is already in the Archive."))
        XCTAssertTrue(store.fileInArchive(routines.id))
        await store.settle()
        XCTAssertEqual(store.tree.bud(routines.id)?.parent, rootID, "The reload puts it back")
        XCTAssertEqual(store.toasts.current?.action.message.hasPrefix("Couldn't move Routines"), true)
        XCTAssertNil(store.toasts.current?.action.undo, "No Undo for a move that never was")
    }

    func testAnAreaInsideTheArchiveIsNoAreaAndOpensWithNoRowLit() async throws {
        let (store, _) = await laidOut()
        store.dayFace = true
        let routines = try area("Routines", in: store)
        store.show(.area(routines.id))
        XCTAssertTrue(store.fileInArchive(routines.id))
        await store.settle()
        XCTAssertFalse(store.isSidebarRow(routines.id))
        XCTAssertNotEqual(store.pageKind(routines.id), .area)
        XCTAssertFalse(store.sidebarItems.contains(.area(routines.id)))
        store.openArchive()
        XCTAssertTrue(store.openPage(routines.id))
        XCTAssertEqual(store.center, routines.id)
        XCTAssertNil(store.litRow, "No sidebar row lit")
        XCTAssertFalse(store.fileInArchive(routines.id), "Archived already")
        XCTAssertNil(store.modal, "Nothing asks")
    }

    func testAFinishedChapterKeepsItsRule() async throws {
        let (store, _) = await laidOut()
        let roadmap = try area("Q4 roadmap", in: store)
        store.archive(roadmap.id, cascade: true)
        await store.settle()
        XCTAssertEqual(store.tree.bud(roadmap.id)?.parent, rootID)
        XCTAssertEqual(store.tree.bud(roadmap.id)?.isDone, true)
        XCTAssertEqual(store.tree.archived().map(\.id), [roadmap.id])
        XCTAssertTrue(store.tree.archivedAreas().isEmpty)
    }
}
#endif
