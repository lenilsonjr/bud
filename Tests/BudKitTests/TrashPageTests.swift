import XCTest
@testable import BudKit

/// The Trash page's buttons: Restore puts a branch back where it was without asking; Delete…
/// and Empty Trash… ask once.
final class TrashPageTests: XCTestCase {
    private func world() -> (Tree, folder: Bud, draft: Bud) {
        var t = Tree()
        let newsletter = t.add("Launch the newsletter", todo: false, under: rootID)
        let issues = t.add("Issues", todo: false, under: newsletter.id)
        t.add("Pick a name", todo: true, under: newsletter.id)
        let draft = t.add("Draft the welcome issue", todo: true, under: issues.id)
        t.add("Write the intro", todo: true, under: draft.id)
        t.add("Interview a reader", todo: true, under: issues.id)
        return (t, issues, draft)
    }

    func testRestorePutsTheBranchBackWhereItWasWithoutAsking() throws {
        var (t, _, draft) = world()
        let before = t
        t.trash(draft.id)
        XCTAssertNil(t.bud(draft.id))
        let action = TrashAction.restore(draft.id)
        XCTAssertFalse(action.asks)
        action.apply(to: &t)
        XCTAssertEqual(Set(t.buds), Set(before.buds), "Same parent, same order, same buds inside")
        XCTAssertEqual(t.children(of: draft.parent).map(\.id), before.children(of: draft.parent).map(\.id))
        XCTAssertTrue(t.trashed.isEmpty)
    }

    func testDeleteAsksOnceAndDropsOneBranch() {
        var (t, folder, draft) = world()
        t.trash(draft.id)
        t.trash(folder.id)
        let action = TrashAction.delete(draft.id)
        XCTAssertTrue(action.asks)
        XCTAssertEqual(action.branch, draft.id, "The dialog names the branch")
        XCTAssertEqual(action.title, "Delete…")
        action.apply(to: &t)
        XCTAssertEqual(t.trashed.map(\.id), [folder.id])
    }

    func testEmptyTrashAsksOnceAndTakesEverything() {
        var (t, folder, draft) = world()
        t.trash(draft.id)
        t.trash(folder.id)
        let action = TrashAction.emptyTrash
        XCTAssertTrue(action.asks)
        XCTAssertNil(action.branch, "The dialog names the whole Trash")
        XCTAssertEqual(action.title, "Empty Trash…")
        action.apply(to: &t)
        XCTAssertTrue(t.trashed.isEmpty)
    }
}

#if canImport(SwiftUI)
@MainActor
final class TrashPageStoreTests: XCTestCase {
    func testRestoreFromTheStorePutsTheBranchBackUnderItsParent() throws {
        let store = BudStore(fileURL: nil)
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        let child = try XCTUnwrap(store.tree.children(of: thread.id).first)
        let siblings = store.tree.children(of: thread.id).map(\.id)
        store.trash(child.id)
        store.restore(child.id)
        XCTAssertEqual(store.tree.bud(child.id)?.parent, thread.id)
        XCTAssertEqual(store.tree.children(of: thread.id).map(\.id), siblings)
        XCTAssertNil(store.modal, "Restore asks nothing")
    }

    func testDeleteForeverAndEmptyTrashFromTheStore() throws {
        let store = BudStore(fileURL: nil)
        let threads = store.tree.children(of: rootID)
        store.trash(threads[0].id)
        store.trash(threads[1].id)
        store.deleteForever(threads[0].id)
        XCTAssertEqual(store.tree.trashed.map(\.id), [threads[1].id])
        store.emptyTrash()
        XCTAssertTrue(store.tree.trashed.isEmpty)
    }
}
#endif
