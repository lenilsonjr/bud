import XCTest
@testable import BudKit

final class LinkedTodoTests: XCTestCase {
    private let launch = Bud(text: "Launch the newsletter", state: .open)
    private lazy var pick = Bud(text: "Pick a name", state: .open, parent: launch.id)
    private lazy var sender = Bud(text: "Set up the sender", state: .done, parent: launch.id)
    private lazy var notes = Bud(text: "Design notes", parent: launch.id, body: "Warm, not corporate.")
    private let roadmap = Bud(text: "Q4 roadmap")
    private lazy var review = Bud(text: "Review the onboarding flow", state: .open, parent: roadmap.id)
    private let focus = Bud(text: "Friday focus", state: .open, body: "The block for the week.")

    private func vault() -> MemoryVault {
        MemoryVault(tree: Tree(buds: [launch, pick, sender, notes, roadmap, review, focus]))
    }

    func testLinkingWritesAListLineAndMovesNothing() async throws {
        let vault = vault()
        try await vault.linkTodo(focus.id.uuidString, to: review.id.uuidString)
        try await vault.linkTodo(focus.id.uuidString, to: review.id.uuidString)
        let tree = await vault.tree
        XCTAssertEqual(tree.bud(focus.id)?.body, "The block for the week.\n- [[Review the onboarding flow]]\n")
        XCTAssertEqual(tree.bud(review.id)?.parent, roadmap.id, "the linked to-do stays in its area")
        let linked = try await vault.linkedTodos(focus.id.uuidString)
        XCTAssertEqual(linked.map(\.path), [review.id.uuidString])
        XCTAssertEqual(linked.map(\.state), [.open])
    }

    func testOnlyListLinesToTodosCount() {
        var tree = Tree(buds: [launch, pick, notes, roadmap, review, focus])
        tree.setBody(focus.id, "About [[Pick a name]] in prose.\n- [[Design notes]]\n* [[review the onboarding flow]]\n- [[Nowhere]]\n- [[Friday focus]]\n+ [[Review the onboarding flow]] again\n```\n- [[Pick a name]]\n```")
        XCTAssertEqual(tree.linkedTodos(of: focus.id).map(\.id), [review.id])
    }

    func testOnlyTodosLink() async throws {
        let vault = vault()
        for (from, to) in [(focus, notes), (notes, focus), (focus, focus)] {
            do {
                try await vault.linkTodo(from.id.uuidString, to: to.id.uuidString)
                XCTFail("\(from.text) to \(to.text) should be refused")
            } catch {}
        }
    }

    func testCheckingALinkChecksTheTodoItPointsTo() async throws {
        let vault = vault()
        try await vault.linkTodo(focus.id.uuidString, to: review.id.uuidString)
        let before = await vault.tree.bud(focus.id)?.body
        try await vault.checkLinked(focus.id.uuidString, review.id.uuidString, .done)
        var tree = await vault.tree
        XCTAssertEqual(tree.bud(review.id)?.state, .done)
        XCTAssertEqual(tree.bud(focus.id)?.body, before, "nothing is copied into the holder")
        XCTAssertEqual(tree.bud(focus.id)?.state, .open)
        try await vault.checkLinked(focus.id.uuidString, review.id.uuidString, .open)
        tree = await vault.tree
        XCTAssertEqual(tree.bud(review.id)?.state, .open)
        do {
            try await vault.checkLinked(focus.id.uuidString, pick.id.uuidString, .done)
            XCTFail("a to-do that is not linked is not checked through the link")
        } catch {}
        let unchanged = await vault.tree.bud(pick.id)?.state
        XCTAssertEqual(unchanged, .open)
    }

    func testUnlinkingTakesOutTheLineAndLeavesTheTodo() async throws {
        let vault = vault()
        try await vault.linkTodo(focus.id.uuidString, to: review.id.uuidString)
        try await vault.linkTodo(focus.id.uuidString, to: pick.id.uuidString)
        try await vault.unlinkTodo(focus.id.uuidString, from: review.id.uuidString)
        let tree = await vault.tree
        XCTAssertEqual(tree.bud(focus.id)?.body, "The block for the week.\n- [[Pick a name]]\n")
        XCTAssertNotNil(tree.bud(review.id))
    }

    func testProgressCountsChildrenAndLinkedTodosOnce() async throws {
        let vault = vault()
        var progress = try await vault.progress(launch.id.uuidString)
        XCTAssertEqual(progress, ProgressRecord(done: 1, total: 2), "a note among the children is not a to-do")
        try await vault.linkTodo(launch.id.uuidString, to: review.id.uuidString)
        try await vault.linkTodo(launch.id.uuidString, to: pick.id.uuidString)
        progress = try await vault.progress(launch.id.uuidString)
        XCTAssertEqual(progress, ProgressRecord(done: 1, total: 3))
        let state = await vault.tree.bud(launch.id)?.state
        XCTAssertEqual(state, .open, "a to-do with open to-dos inside stays open")
    }

    func testAShortTitleSharedByTwoTodosLinksByPathOnce() {
        let water = Bud(text: "Water", state: .open)
        let kitchen = Bud(text: "Kitchen")
        let other = Bud(text: "Water", state: .open, parent: kitchen.id)
        var tree = Tree(buds: [focus, water, kitchen, other])
        XCTAssertTrue(tree.linkTodo(focus.id, to: water.id))
        XCTAssertTrue(tree.linkTodo(focus.id, to: water.id))
        XCTAssertEqual(tree.bud(focus.id)?.body, "The block for the week.\n- [[Water.md]]\n")
        XCTAssertEqual(tree.linkedTodos(of: focus.id).map(\.id), [water.id])
    }

    func testATitleNoLinkCanNameIsRefused() {
        let hash = Bud(text: "Fix bug #12", state: .open)
        let plain = Bud(text: "Fix bug", state: .open)
        var tree = Tree(buds: [focus, hash, plain])
        XCTAssertFalse(tree.linkTodo(focus.id, to: hash.id))
        XCTAssertEqual(tree.bud(focus.id)?.body, focus.body)
    }

    func testAnOpenFenceIsClosedBeforeTheLink() {
        var tree = Tree(buds: [focus, roadmap, review])
        tree.setBody(focus.id, "~~~~\nsome code")
        XCTAssertTrue(tree.linkTodo(focus.id, to: review.id))
        XCTAssertEqual(tree.bud(focus.id)?.body, "~~~~\nsome code\n~~~~\n- [[Review the onboarding flow]]\n")
        XCTAssertEqual(tree.linkedTodos(of: focus.id).map(\.id), [review.id])
    }

    func testUnlinkingKeepsTheRestOfALineAndItsEndings() {
        let ten = Bud(text: "Ten minutes a day", state: .done)
        var tree = Tree(buds: [focus, roadmap, review, ten])
        tree.setBody(focus.id, "- [ ] [[Review the onboarding flow]]\r\n- [[Review the onboarding flow]] before lunch\r\n- [[Ten minutes a day]] and [[Review the onboarding flow]]\r\nEnd.\r\n")
        tree.unlinkTodo(focus.id, from: review.id)
        XCTAssertEqual(tree.bud(focus.id)?.body, "-  before lunch\r\n- [[Ten minutes a day]] and \r\nEnd.\r\n")
        XCTAssertEqual(tree.linkedTodos(of: focus.id).map(\.id), [ten.id])
    }
}
