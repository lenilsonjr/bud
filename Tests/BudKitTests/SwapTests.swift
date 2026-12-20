import XCTest
@testable import BudKit

final class SwapTests: XCTestCase {
    func testSiblingsTradePlacesAndNothingElseDoes() {
        var t = Tree.seedAsMade()
        let threads = t.children(of: rootID).map(\.id)
        XCTAssertTrue(t.swap(threads[0], threads[2]))
        var expected = threads
        expected.swapAt(0, 2)
        XCTAssertEqual(t.children(of: rootID).map(\.id), expected)

        let inside = t.children(of: threads[0])[0].id
        let before = t.children(of: rootID).map(\.id)
        XCTAssertFalse(t.swap(threads[1], inside), "Not siblings")
        XCTAssertFalse(t.swap(threads[1], threads[1]), "The same bud")
        XCTAssertFalse(t.swap(threads[1], UUID()), "No such bud")
        XCTAssertEqual(t.children(of: rootID).map(\.id), before)
    }

    func testSiblingsWithTheSameOrderStillTradePlaces() {
        var t = Tree()
        let a = t.add("A", todo: false, under: rootID)
        let b = t.add("B", todo: false, under: rootID)
        for i in t.buds.indices { t.buds[i].order = 1 }
        let before = t.children(of: rootID).map(\.id)
        XCTAssertTrue(t.swap(a.id, b.id))
        XCTAssertEqual(t.children(of: rootID).map(\.id), Array(before.reversed()))
    }

    func testASiblingIsTheOneBeforeOrAfterAndNilAtTheEnds() {
        let t = Tree.seedAsMade()
        let threads = t.children(of: rootID).map(\.id)
        XCTAssertNil(t.sibling(of: threads[0], offset: -1))
        XCTAssertEqual(t.sibling(of: threads[0], offset: 1), threads[1])
        XCTAssertEqual(t.sibling(of: threads[1], offset: -1), threads[0])
        XCTAssertNil(t.sibling(of: threads[threads.count - 1], offset: 1))
        XCTAssertNil(t.sibling(of: rootID, offset: 1))
    }

    func testReorderIgnoresBudsThatAreNotChildrenOfTheParent() {
        var t = Tree.seedAsMade()
        let threads = t.children(of: rootID).map(\.id)
        let inside = t.children(of: threads[0])[0].id
        t.reorder([threads[1], inside, threads[0]], under: rootID)
        XCTAssertEqual(Array(t.children(of: rootID).map(\.id).prefix(2)), [threads[1], threads[0]])
        XCTAssertEqual(t.bud(inside)?.parent, threads[0], "A bud from another parent stays where it is")
    }

    func testReorderSetsTheOrderAndKeepsTheRestAfter() {
        var t = Tree.seedAsMade()
        let threads = t.children(of: rootID).map(\.id)
        t.reorder([threads[2], threads[0]], under: rootID)
        XCTAssertEqual(t.children(of: rootID).map(\.id), [threads[2], threads[0]] + threads.filter { $0 != threads[2] && $0 != threads[0] })
    }

    func testTheMemoryVaultKeepsANewOrderAcrossAReload() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let vault = MemoryVault(tree: Tree.seedAsMade(), fileURL: file)
        let threads = await vault.tree.children(of: rootID).map(\.id.uuidString)
        let wanted = Array(threads.reversed())
        try await vault.reorder(wanted, under: nil)
        let top = try await vault.snapshot().filter { $0.parent == nil && $0.place == .everything }.map(\.path)
        XCTAssertEqual(top, wanted)
        let again = MemoryVault(contentsOf: file)
        let reloaded = try await again.snapshot().filter { $0.parent == nil && $0.place == .everything }.map(\.path)
        XCTAssertEqual(reloaded, wanted)
        // A sibling deleted outside the app is skipped; the rest still take the new order.
        let back = Array(wanted.reversed())
        try await vault.reorder([UUID().uuidString] + back, under: nil)
        let skipped = try await vault.snapshot().filter { $0.parent == nil && $0.place == .everything }.map(\.path)
        XCTAssertEqual(skipped, back)
    }

    // MARK: The order a level is read in

    func testNumberedSiblingsComeFirstThenTheRestByNameFoldedForCaseAndDiacritics() {
        var t = Tree()
        let names = ["zinnia", "Échalote", "basil", "Apple", "echinacea", "Mint", "Dill"]
        let ids = Dictionary(uniqueKeysWithValues: names.map { ($0, t.add($0, todo: false, under: rootID).id) })
        t.clearOrder(under: rootID)  // As a folder made outside the app reads.
        XCTAssertEqual(
            t.children(of: rootID).map(\.text), ["Apple", "basil", "Dill", "Échalote", "echinacea", "Mint", "zinnia"],
            "No numbers: by name, case and accents set aside"
        )
        t.number([ids["Mint"]!, ids["zinnia"]!], under: rootID)
        XCTAssertEqual(
            t.children(of: rootID).map(\.text), ["Mint", "zinnia", "Apple", "basil", "Dill", "Échalote", "echinacea"],
            "The numbered ones first, in their numbers"
        )
        let added = t.add("Chard", todo: false, under: rootID)
        XCTAssertNil(added.order, "Numbered in part: a new bud sorts by name")
        XCTAssertEqual(t.children(of: rootID).map(\.text).prefix(4), ["Mint", "zinnia", "Apple", "basil"])
        XCTAssertEqual(t.clearOrder(under: rootID), [ids["Mint"]!, ids["zinnia"]!])
        XCTAssertEqual(t.children(of: rootID).first?.text, "Apple")
        XCTAssertNil(t.add("Sage", todo: false, under: rootID).order, "A level by name stays by name")
    }

    func testTwoSiblingsOfOneNameButForCaseReadTheSameEveryTime() {
        var t = Tree()
        let lower = t.add("garden", todo: false, under: rootID)
        let upper = t.add("Garden", todo: false, under: rootID)
        t.clearOrder(under: rootID)
        let expected = [lower.id, upper.id].sorted { $0.uuidString < $1.uuidString }
        XCTAssertEqual(t.children(of: rootID).map(\.id), expected, "A tie falls to the id")
    }

    func testATreeFromRecordsTakesTheirNumbersAndSortsTheRestByName() {
        let records = [
            BudRecord(path: "Pantry.md", title: "Pantry"),
            BudRecord(path: "attic.md", title: "attic"),
            BudRecord(path: "Studio.md", title: "Studio", order: 2),
            BudRecord(path: "Kitchen.md", title: "Kitchen", order: 1),
            BudRecord(path: "Kitchen/Spices.md", parent: "Kitchen.md", title: "Spices"),
            BudRecord(path: "Kitchen/Bread.md", parent: "Kitchen.md", title: "Bread"),
        ]
        let tree = Tree(records: records)
        XCTAssertEqual(tree.children(of: rootID).map(\.text), ["Kitchen", "Studio", "attic", "Pantry"])
        let kitchen = Bud.id(forPath: "Kitchen.md")
        XCTAssertEqual(tree.children(of: kitchen).map(\.text), ["Bread", "Spices"])
        XCTAssertEqual(tree.records().filter { $0.parent == nil }.map(\.order), [1, 2, nil, nil], "And back")
    }

    func testAMemoryVaultStoresTheOrderAndClearsIt() async throws {
        let vault = MemoryVault(tree: Tree())
        var paths: [String] = []
        for name in ["Pantry", "Attic", "Studio"] {
            paths.append(try await vault.create(parent: nil, title: name, kind: .note, source: nil, preferredPath: nil))
        }
        let made = try await vault.snapshot().map(\.order)
        XCTAssertEqual(made, [1, 2, 3], "Made here: numbered as they came")
        try await vault.clearOrder(under: nil)
        func top() async throws -> [String] {
            Tree(records: try await vault.snapshot()).children(of: rootID).map(\.text)
        }
        let byName = try await top()
        XCTAssertEqual(byName, ["Attic", "Pantry", "Studio"])
        try await vault.reorder([paths[2], UUID().uuidString, paths[0]], under: nil)
        let part = try await vault.snapshot().map(\.order)
        XCTAssertEqual(part, [1, 2, nil], "Only the paths given are numbered")
        try await vault.reorder([paths[2], UUID().uuidString, paths[0], paths[1]], under: nil)
        let records = try await vault.snapshot()
        XCTAssertEqual(records.map(\.order), [1, 2, 3], "Numbered from 1, a path that is gone skipped")
        let manual = try await top()
        XCTAssertEqual(manual, ["Studio", "Pantry", "Attic"])
        try await vault.clearOrder(under: nil, only: [paths[0]])
        let some = try await vault.snapshot().map(\.order)
        XCTAssertEqual(some, [1, 3, nil], "Pantry alone loses its number")
        try await vault.clearOrder(under: nil)
        let unnumbered = try await vault.snapshot().map(\.order)
        XCTAssertEqual(unnumbered, [nil, nil, nil])
        let cleared = try await top()
        XCTAssertEqual(cleared, ["Attic", "Pantry", "Studio"])
    }

    // MARK: The numbered part of a level

    private func level(_ names: [String]) -> (Tree, [UUID]) {
        var t = Tree()
        let ids = names.map { t.add($0, todo: false, under: rootID).id }
        // No numbers, as a folder made outside the app reads: by name.
        t.clearOrder(under: rootID)
        return (t, ids)
    }

    private func orders(_ t: Tree) -> [Double?] { t.children(of: rootID).map(\.order) }

    func testATradeNumbersOnlyThePartOfTheLevelItReaches() {
        var (t, ids) = level(["Attic", "Barn", "Cellar", "Dock", "Eaves"])
        XCTAssertTrue(t.swap(ids[2], ids[1]), "Move Cellar earlier")
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["Attic", "Cellar", "Barn", "Dock", "Eaves"])
        XCTAssertEqual(orders(t), [1, 2, 3, nil, nil], "Numbered through the farther of the two")
        XCTAssertTrue(t.swap(ids[0], ids[2]), "Inside the numbered part")
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["Cellar", "Attic", "Barn", "Dock", "Eaves"])
        XCTAssertEqual(orders(t), [1, 2, 3, nil, nil])
        XCTAssertTrue(t.swap(ids[1], ids[4]), "Reaching past it grows it")
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["Cellar", "Attic", "Eaves", "Dock", "Barn"])
        XCTAssertEqual(orders(t), [1, 2, 3, 4, 5])
    }

    func testANewBudTakesTheNextNumberOnlyInALevelNumberedAllThrough() {
        var (t, ids) = level(["Attic", "Barn", "Cellar"])
        t.number([ids[1]], under: rootID)
        XCTAssertNil(t.add("Annex", todo: false, under: rootID).order, "Part by hand, part by name: by name")
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["Barn", "Annex", "Attic", "Cellar"])
        var manual = Tree()
        let first = manual.add("Barn", todo: false, under: rootID)
        XCTAssertEqual(first.order, 1, "An empty level is numbered all through: the first bud takes 1")
        XCTAssertEqual(manual.add("Attic", todo: false, under: rootID).order, 2, "and stays at the foot")
        XCTAssertEqual(manual.add("Annex", todo: false, under: rootID).order, 3)
        XCTAssertEqual(manual.children(of: rootID).map(\.text), ["Barn", "Attic", "Annex"])
    }

    func testPlacingABudNumbersThroughWhereItLands() {
        var (t, ids) = level(["Attic", "Barn", "Cellar", "Dock"])
        let made = t.add("New to-do", todo: true, under: rootID)
        t.place(made.id, after: ids[0])
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["Attic", "New to-do", "Barn", "Cellar", "Dock"])
        XCTAssertEqual(orders(t), [1, 2, nil, nil, nil])
    }

    func testNumbersInNamesReadByTheirValue() {
        let (t, _) = level(["Week 10", "Week 9", "week 1"])
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["week 1", "Week 9", "Week 10"])
    }

    func testOrdersComeBackAsTheyWere() {
        var (t, ids) = level(["Attic", "Barn", "Cellar"])
        let before = t.orders(under: rootID)
        XCTAssertTrue(t.swap(ids[2], ids[0]))
        t.setOrders(before, under: rootID)
        XCTAssertEqual(orders(t), [nil, nil, nil])
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["Attic", "Barn", "Cellar"])
        t.number([ids[1], ids[0]], under: rootID)
        t.clearOrder([ids[1]], under: rootID)
        XCTAssertEqual(t.children(of: rootID).map(\.text), ["Attic", "Barn", "Cellar"])
        XCTAssertEqual(t.bud(ids[0])?.order, 2)
    }

    func testARecordHoldsAnyNumberAFileCarries() {
        XCTAssertEqual(Tree.whole(3), 3)
        XCTAssertEqual(Tree.whole(9.3e18), .max)
        XCTAssertEqual(Tree.whole(-9.3e18), .min)
    }
}
