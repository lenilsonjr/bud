import XCTest
@testable import BudKit

final class SwapTests: XCTestCase {
    func testSiblingsTradePlacesAndNothingElseDoes() {
        var t = Tree.seed()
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
        let t = Tree.seed()
        let threads = t.children(of: rootID).map(\.id)
        XCTAssertNil(t.sibling(of: threads[0], offset: -1))
        XCTAssertEqual(t.sibling(of: threads[0], offset: 1), threads[1])
        XCTAssertEqual(t.sibling(of: threads[1], offset: -1), threads[0])
        XCTAssertNil(t.sibling(of: threads[threads.count - 1], offset: 1))
        XCTAssertNil(t.sibling(of: rootID, offset: 1))
    }

    func testReorderIgnoresBudsThatAreNotChildrenOfTheParent() {
        var t = Tree.seed()
        let threads = t.children(of: rootID).map(\.id)
        let inside = t.children(of: threads[0])[0].id
        t.reorder([threads[1], inside, threads[0]], under: rootID)
        XCTAssertEqual(Array(t.children(of: rootID).map(\.id).prefix(2)), [threads[1], threads[0]])
        XCTAssertEqual(t.bud(inside)?.parent, threads[0], "A bud from another parent stays where it is")
    }

    func testReorderSetsTheOrderAndKeepsTheRestAfter() {
        var t = Tree.seed()
        let threads = t.children(of: rootID).map(\.id)
        t.reorder([threads[2], threads[0]], under: rootID)
        XCTAssertEqual(t.children(of: rootID).map(\.id), [threads[2], threads[0]] + threads.filter { $0 != threads[2] && $0 != threads[0] })
    }

    func testTheMemoryVaultKeepsANewOrderAcrossAReload() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let vault = MemoryVault(tree: Tree.seed(), fileURL: file)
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
        XCTAssertEqual(added.order, 3, "A level with numbers gives the next one")
        XCTAssertEqual(t.children(of: rootID).map(\.text).prefix(3), ["Mint", "zinnia", "Chard"])
        XCTAssertEqual(t.clearOrder(under: rootID), [ids["Mint"]!, ids["zinnia"]!, added.id])
        XCTAssertEqual(t.children(of: rootID).first?.text, "Apple")
        XCTAssertNil(t.add("Sage", todo: false, under: rootID).order, "A level by name stays by name")
    }

    func testTwoSiblingsOfOneNameButForCaseReadTheSameEveryTime() {
        var t = Tree()
        let lower = t.add("garden", todo: false, under: rootID)
        let upper = t.add("Garden", todo: false, under: rootID)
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
        func top() async throws -> [String] {
            Tree(records: try await vault.snapshot()).children(of: rootID).map(\.text)
        }
        let byName = try await top()
        XCTAssertEqual(byName, ["Attic", "Pantry", "Studio"])
        try await vault.reorder([paths[2], UUID().uuidString, paths[0], paths[1]], under: nil)
        let records = try await vault.snapshot()
        XCTAssertEqual(records.map(\.order), [1, 2, 3], "Numbered from 1, a path that is gone skipped")
        let manual = try await top()
        XCTAssertEqual(manual, ["Studio", "Pantry", "Attic"])
        try await vault.clearOrder(under: nil)
        let unnumbered = try await vault.snapshot().map(\.order)
        XCTAssertEqual(unnumbered, [nil, nil, nil])
        let cleared = try await top()
        XCTAssertEqual(cleared, ["Attic", "Pantry", "Studio"])
    }
}
