import XCTest
@testable import BudKit

/// How a folder sorts its listing, and the sequence a drag within a section leaves its level in.
final class FolderSortTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func day(_ d: Int) -> Date { utc.date(from: DateComponents(year: 2026, month: 11, day: d, hour: 9))! }

    /// An area with two folders, a project, three documents and two to-dos, made on different
    /// days, and two files.
    private struct World {
        var tree: Tree
        var area: UUID
        var folders: Set<UUID> = []
        let record: ListingRecord

        init(day: (Int) -> Date) {
            var tree = Tree()
            let area = tree.add("📮 Newsletter", todo: false, under: rootID, created: day(1)).id
            var folders: Set<UUID> = []
            func add(_ text: String, todo: Bool = false, on d: Int, under parent: UUID? = nil) -> UUID {
                tree.add(text, todo: todo, under: parent ?? area, created: day(d)).id
            }
            folders.insert(add("Issues", on: 5))
            folders.insert(add("Assets", on: 2))
            let launch = add("Launch week", todo: true, on: 9)
            _ = add("Set up the sender", todo: true, on: 9, under: launch)
            _ = add("Voice and tone", on: 3)
            _ = add("Masthead notes", on: 8)
            _ = add("Budget", on: 6)
            _ = add("Order paper samples", todo: true, on: 7)
            _ = add("Book the printer", todo: true, on: 4)
            for i in tree.buds.indices where tree.buds[i].parent == area { tree.buds[i].order = nil }
            self.tree = tree
            self.area = area
            self.folders = folders
            record = ListingRecord(files: [
                FileRecord(path: "Newsletter/Cover.png", name: "Cover.png", fileExtension: "png", size: 1, modified: day(20)),
                FileRecord(path: "Newsletter/Masthead.pdf", name: "Masthead.pdf", fileExtension: "pdf", size: 1, modified: day(25)),
            ])
        }

        func id(_ text: String) -> UUID { tree.buds.first { $0.text == text }!.id }

        func listing(_ sort: FolderSort? = nil) -> AreaListing {
            AreaListing(
                folder: area, tree: tree, listing: record, isFolder: { [folders] in folders.contains($0.id) || $0.parent == rootID },
                sort: sort)
        }
    }

    func testNameSortsEverySectionByTitle() {
        let world = World(day: day)
        let listing = world.listing(.name)
        XCTAssertEqual(
            listing.rows.map(\.name),
            ["Assets", "Issues", "Launch week", "Budget", "Masthead notes", "Voice and tone", "Cover.png", "Masthead.pdf"])
    }

    func testNewestAndOldestSortByWhenEachWasMade() {
        let world = World(day: day)
        XCTAssertEqual(
            world.listing(.newest).rows.map(\.name),
            ["Issues", "Assets", "Launch week", "Masthead notes", "Budget", "Voice and tone", "Masthead.pdf", "Cover.png"])
        XCTAssertEqual(
            world.listing(.oldest).rows.map(\.name),
            ["Assets", "Issues", "Launch week", "Voice and tone", "Budget", "Masthead notes", "Cover.png", "Masthead.pdf"])
    }

    func testNewestGoesByTheModifiedDateTheListShows() {
        let world = World(day: day)
        let edited = [world.id("Voice and tone"): day(28)]
        let listing = AreaListing(
            folder: world.area, tree: world.tree, listing: world.record,
            isFolder: { [folders = world.folders] in folders.contains($0.id) }, modified: { edited[$0] }, sort: .newest)
        XCTAssertEqual(
            listing.rows.filter { $0.kind == .document }.map(\.name), ["Voice and tone", "Masthead notes", "Budget"],
            "edited on the 28th, it comes first though it was made first")
    }

    func testManualShowsTheNumberedSequenceThenTheRestByName() {
        var world = World(day: day)
        world.tree.number([world.id("Voice and tone"), world.id("Issues"), world.id("Masthead notes")], under: world.area)
        let listing = world.listing(.manual)
        XCTAssertEqual(
            listing.rows.map(\.name),
            ["Issues", "Assets", "Launch week", "Voice and tone", "Masthead notes", "Budget", "Cover.png", "Masthead.pdf"])
    }

    func testTheToDosKeepTheFolderOrderWhateverTheSort() {
        var world = World(day: day)
        world.tree.number([world.id("Order paper samples"), world.id("Book the printer")], under: world.area)
        for sort in FolderSort.allCases {
            XCTAssertEqual(world.listing(sort).todos, [world.id("Order paper samples"), world.id("Book the printer")], "\(sort)")
        }
    }

    func testAFolderWithoutAChoiceIsManualWhenAnyChildHasANumberElseName() {
        var world = World(day: day)
        XCTAssertEqual(FolderSort.of(world.area, in: world.tree), .name)
        XCTAssertEqual(world.listing().sort, .name)
        world.tree.number([world.id("Budget")], under: world.area)
        XCTAssertEqual(FolderSort.of(world.area, in: world.tree), .manual)
        world.tree.setSort(world.area, .oldest)
        XCTAssertEqual(FolderSort.of(world.area, in: world.tree), .oldest, "its own choice wins")
        XCTAssertEqual(world.listing().sort, .oldest)
        world.tree.setSort(world.area, nil)
        XCTAssertEqual(FolderSort.of(world.area, in: world.tree), .manual)
        XCTAssertEqual(FolderSort.of(rootID, in: world.tree), .manual, "the sidebar is always by hand")
    }

    // MARK: A drag within a section

    func testTheGapIsBeforeARowInItsUpperHalfAndAfterItInItsLower() {
        XCTAssertEqual(DragOrder.gap(over: 2, y: 3, height: 32), 2)
        XCTAssertEqual(DragOrder.gap(over: 2, y: 20, height: 32), 3)
        XCTAssertTrue(DragOrder.stays(2, at: 2))
        XCTAssertTrue(DragOrder.stays(2, at: 3))
        XCTAssertFalse(DragOrder.stays(2, at: 4))
        XCTAssertFalse(DragOrder.stays(2, at: 1))
    }

    func testAMoveTakesTheRowOutAndPutsItInTheGap() {
        let ids = (0..<4).map { _ in UUID() }
        XCTAssertEqual(DragOrder.moved(ids, from: 0, to: 4), [ids[1], ids[2], ids[3], ids[0]], "down to the end")
        XCTAssertEqual(DragOrder.moved(ids, from: 3, to: 0), [ids[3], ids[0], ids[1], ids[2]], "up to the top")
        XCTAssertEqual(DragOrder.moved(ids, from: 1, to: 3), [ids[0], ids[2], ids[1], ids[3]], "one down")
        XCTAssertEqual(DragOrder.moved(ids, from: 1, to: 2), ids, "its own gap")
        XCTAssertEqual(DragOrder.moved(ids, from: 9, to: 0), ids, "a row the section does not hold")
    }

    func testADropKeepsTheOtherSectionsWhereTheyStand() {
        // The level: folder, document, folder, to-do, document, folder.
        let f1 = UUID(), d1 = UUID(), f2 = UUID(), t1 = UUID(), d2 = UUID(), f3 = UUID()
        let level = [f1, d1, f2, t1, d2, f3]
        let folders = [f1, f2, f3]
        XCTAssertEqual(
            DragOrder.sequence(moving: 2, to: 0, in: folders, level: level), [f3, d1, f1, t1, d2, f2],
            "the folders take the folders' places, in their new order")
        XCTAssertEqual(DragOrder.sequence(moving: 1, to: 0, in: [d1, d2], level: level), [f1, d2, f2, t1, d1, f3])
        XCTAssertEqual(DragOrder.sequence(moving: 0, to: 1, in: folders, level: level), level, "a drop in its own gap")
        let stranger = UUID()
        XCTAssertEqual(
            DragOrder.sequence(moving: 0, to: 3, in: [stranger, f1, f2], level: level), level,
            "a row from another level changes nothing")
        XCTAssertEqual(DragOrder.sequence(moving: 2, to: 1, in: [stranger, f1, f2], level: level), [f2, d1, f1, t1, d2, f3])
    }

    func testPuttingALevelInASequenceNumbersOnlyAsFarAsItReaches() {
        var t = Tree()
        let names = ["Apple", "Basil", "Cumin", "Dill", "Endive"]
        let ids = names.map { t.add($0, todo: false, under: rootID).id }
        for i in t.buds.indices { t.buds[i].order = nil }
        // Dill dragged above Basil: Apple, Dill, Basil numbered; Cumin and Endive still by name.
        let sequence = DragOrder.sequence(moving: 3, to: 1, in: ids, level: t.children(of: rootID).map(\.id))
        t.put(sequence, under: rootID)
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["Apple", "Dill", "Basil", "Cumin", "Endive"])
        XCTAssertEqual(t.buds.map(\.order), [1, 3, 4, 2, nil])
        let before = t.buds
        t.put(t.children(of: rootID).map(\.id), under: rootID)
        XCTAssertEqual(t.buds, before, "the sequence the level has changes nothing")
    }

    func testAReadThatLandsAfterTheBudLeftIsDropped() {
        var hold = DropHold()
        let bud = UUID()
        let first = hold.enter()
        hold.leave()
        XCTAssertFalse(hold.take(bud, for: first), "read for a hover that ended")
        XCTAssertNil(hold.bud)
        let second = hold.enter()
        XCTAssertTrue(hold.take(bud, for: second))
        XCTAssertEqual(hold.bud, bud)
        hold.leave()
        XCTAssertNil(hold.bud)
    }

    func testAnAreaNeverDropsInsideAPlace() {
        var world = World(day: day)
        let other = world.tree.add("Q4 roadmap", todo: false, under: rootID).id
        let issues = world.id("Issues")
        let calendar = utc
        func action(_ id: UUID, into place: UUID) -> BudDropAction? {
            BudDrag.action(for: id, on: .into(place), in: world.tree, today: day(15), calendar: calendar)
        }
        XCTAssertNil(action(other, into: world.area), "an area into another area")
        XCTAssertNil(action(other, into: issues), "an area into a folder")
        XCTAssertEqual(action(world.id("Budget"), into: issues), .move(under: issues))
        XCTAssertTrue(BudDrag.isArea(world.tree.bud(other)!))
        XCTAssertFalse(BudDrag.isArea(world.tree.bud(issues)!))
    }

    // MARK: The folder's own choice

    func testTheMemoryVaultKeepsAFoldersSortAcrossAReload() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sort-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let vault = MemoryVault(tree: Tree.seed(), fileURL: file)
        let top = await vault.tree.children(of: rootID).first
        let area = try XCTUnwrap(top)
        try await vault.setSort(area.id.uuidString, FolderSort.newest.rawValue)
        let record = try await vault.bud(area.id.uuidString)
        XCTAssertEqual(record?.sort, "newest")
        let text = try await vault.text(area.id.uuidString)
        XCTAssertTrue(text.contains("sort: newest"))
        let again = MemoryVault(contentsOf: file)
        let reloaded = try await again.snapshot()
        let tree = Tree(records: reloaded)
        XCTAssertEqual(tree.bud(area.id)?.sort, .newest)
        XCTAssertEqual(FolderSort.of(area.id, in: tree), .newest)
        do {
            try await vault.setSort(area.id.uuidString, "size")
            XCTFail("a word that is not a sort is refused")
        } catch {}
        try await vault.setSort(area.id.uuidString, nil)
        let cleared = try await vault.bud(area.id.uuidString)
        XCTAssertNil(cleared?.sort)
    }

    /// A note with no text that the vault says has a folder on disk stays a folder once its sort
    /// or its number gave it a file; a document stays a document.
    func testANoteWithAFolderOnDiskStaysAFolderWithAFile() {
        let area = Bud(text: "📮 Newsletter")
        let numbered = Bud(text: "Issues", parent: area.id, order: 2, folder: true)
        XCTAssertTrue(AreaListing.isFolder(numbered, made: false, path: "Newsletter/Issues.md"))
        let document = Bud(text: "Issues", parent: area.id, order: 2)
        XCTAssertFalse(AreaListing.isFolder(document, made: false, path: "Newsletter/Issues.md"), "no folder on disk: a document")
        let written = Bud(text: "Voice and tone", parent: area.id, order: 2, body: "Warm, not corporate.", folder: true)
        XCTAssertFalse(AreaListing.isFolder(written, made: false, path: "Newsletter/Voice and tone.md"), "text of its own")
        let record = Tree(buds: [area, numbered]).records().first { $0.title == "Issues" }
        XCTAssertEqual(record?.folder, true)
        XCTAssertEqual(Tree(records: Tree(buds: [area, numbered]).records()).bud(numbered.id)?.folder, true)
    }
}
