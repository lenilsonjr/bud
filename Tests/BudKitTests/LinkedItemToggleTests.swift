import XCTest
@testable import BudKit

/// Checking a linked item checks it in Bud only: the state changes and the link stays as it was.
final class LinkedItemToggleTests: XCTestCase {
    private let linked = Bud(text: "Review the archive pull request", state: .open, order: 0, body: "https://github.com/fieldnotes/press/pull/482")

    func testCheckingALinkedItemChangesOnlyItsState() {
        var tree = Tree(buds: [linked])
        tree.toggle(linked.id)
        let done = tree.bud(linked.id)!
        XCTAssertEqual(done.state, .done)
        XCTAssertEqual(done.body, linked.body, "the link stays on the to-do")
        XCTAssertEqual(TodoRowParts(done, in: TodoLookup(tree), mixesAreas: false, now: Date()).linked?.shown, "PR #482")
        tree.toggle(linked.id)
        XCTAssertEqual(tree.bud(linked.id)?.state, .open)
    }

    #if canImport(SwiftUI)
    @MainActor
    func testTheStoresCheckboxWritesOnlyTheState() async throws {
        let vault = MemoryVault(tree: Tree(buds: [linked]))
        let store = BudStore(vault: vault)
        await store.reload()
        store.toggle(linked.id)
        await store.settle()
        XCTAssertEqual(store.tree.bud(linked.id)?.state, .done)
        XCTAssertEqual(store.tree.bud(linked.id)?.body, linked.body)
    }
    #endif
}
