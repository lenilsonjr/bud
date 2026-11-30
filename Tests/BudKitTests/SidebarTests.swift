import XCTest
@testable import BudKit

final class SidebarTests: XCTestCase {
    private let seed = Tree.seed(now: Tree.stillNow)

    func testTheSidebarListsTheThreeViewsThenTheAreasThenTheArchive() {
        let areas = seed.children(of: rootID).filter { !$0.isDone }.map { SidebarItem.area($0.id) }
        XCTAssertFalse(areas.isEmpty)
        XCTAssertEqual(SidebarItem.items(in: seed), [.today, .calendar, .projects] + areas + [.archive])
    }

    func testOnlyTheRootsChildrenHaveARow() {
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
        let area = tree.add("Spring fair", todo: true, under: rootID)
        XCTAssertTrue(SidebarItem.items(in: tree).contains(.area(area.id)))
        _ = tree.close(area.id, cascade: true)
        XCTAssertFalse(SidebarItem.items(in: tree).contains(.area(area.id)))
    }

    func testAnAreaRowIsItsEmojiAndItsNameAndNothingElse() {
        var tree = Tree()
        let area = tree.add("🚀 Launch", todo: false, under: rootID)
        let plain = tree.add("Garden", todo: false, under: rootID)
        let rows = SidebarItem.areas(in: tree)
        XCTAssertEqual(rows.map(\.emoji), ["🚀", nil])
        XCTAssertEqual(rows.map(\.name), ["Launch", "Garden"])
        XCTAssertEqual(rows.map(\.id), [area.id, plain.id])
        XCTAssertEqual(Mirror(reflecting: rows[0]).children.map(\.label), ["id", "emoji", "name"], "No count and no badge")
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
}
#endif
