import XCTest
@testable import BudKit

/// The name an area's page renames it to.
final class AreaNameTests: XCTestCase {
    func testAnEmptyOrUnchangedNameRenamesNothing() {
        let bud = Bud(text: "Routines")
        XCTAssertNil(AreaRow.text(of: bud, named: ""))
        XCTAssertNil(AreaRow.text(of: bud, named: "  \n"))
        XCTAssertNil(AreaRow.text(of: bud, named: " Routines "))
        XCTAssertEqual(AreaRow.text(of: bud, named: " Habits "), "Habits")
    }

    func testAnEmojiTheNameStartsWithStaysInFront() {
        XCTAssertEqual(AreaRow.text(of: Bud(text: "🌱 Routines"), named: "Habits"), "🌱 Habits")
        XCTAssertNil(AreaRow.text(of: Bud(text: "🌱 Routines"), named: "Routines"))
        var own = Bud(text: "Routines")
        own.emoji = "🌿"
        XCTAssertEqual(AreaRow.text(of: own, named: "Habits"), "Habits")
    }
}

#if canImport(SwiftUI)
/// Renaming an area or a folder from its page, the name field a new area opens with, and the
/// emoji before its name.
@MainActor
final class AreaPageTests: XCTestCase {
    private func loaded() async -> (BudStore, MemoryVault) {
        let vault = MemoryVault(tree: Tree.seed())
        let store = BudStore(vault: vault)
        await store.reload()
        return (store, vault)
    }

    private func area(_ text: String, in store: BudStore) throws -> Bud {
        try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == text })
    }

    private func settled(_ store: BudStore, until done: @escaping @MainActor () -> Bool) async {
        for _ in 0..<100 where !done() { await Task.yield() }
        await store.settle()
    }

    func testRenamingAnAreaReachesTheVaultAndUndoTakesItBack() async throws {
        let (store, vault) = await loaded()
        let routines = try area("Routines", in: store)
        XCTAssertTrue(store.rename(routines.id, to: "Habits"))
        XCTAssertEqual(store.tree.bud(routines.id)?.text, "Habits")
        await store.settle()
        let records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == routines.id.uuidString }?.title, "Habits")
        XCTAssertEqual(store.toasts.current?.action.message, "Renamed to “Habits”")
        store.toasts.undo()
        await settled(store) { store.tree.bud(routines.id)?.text == "Routines" }
        XCTAssertEqual(store.tree.bud(routines.id)?.text, "Routines")
    }

    func testAFolderInsideAnAreaRenamesTheSameWay() async throws {
        let (store, _) = await loaded()
        let newsletter = try area("Launch the newsletter", in: store)
        let design = try XCTUnwrap(store.tree.children(of: newsletter.id).first { $0.text == "Design notes" })
        XCTAssertTrue(store.rename(design.id, to: "Voice notes"))
        await store.settle()
        XCTAssertEqual(store.tree.bud(design.id)?.text, "Voice notes")
    }

    func testAnEmptyOrUnchangedNameDoesNothing() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        XCTAssertFalse(store.rename(routines.id, to: "   "))
        XCTAssertFalse(store.rename(routines.id, to: "Routines"))
        XCTAssertEqual(store.tree.bud(routines.id)?.text, "Routines")
        XCTAssertNil(store.toasts.current)
    }

    func testANameABudBesideItHasIsRefusedWithAToast() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        XCTAssertFalse(store.rename(routines.id, to: "gift ideas"))
        await store.settle()
        XCTAssertEqual(store.tree.bud(routines.id)?.text, "Routines")
        XCTAssertEqual(store.toasts.current?.action.message, "“gift ideas” is already there")
    }

    func testARenameTheVaultRefusesKeepsTheOldNameAndSaysSo() async throws {
        let (store, vault) = await loaded()
        let routines = try area("Routines", in: store)
        // A bud the store has not read yet holds the name in the vault.
        _ = try await vault.create(parent: nil, title: "Habits", kind: .note, source: nil, preferredPath: nil)
        XCTAssertTrue(store.rename(routines.id, to: "Habits"))
        await store.settle()
        XCTAssertEqual(store.tree.bud(routines.id)?.text, "Routines")
        XCTAssertEqual(store.toasts.current?.action.message, "Could not rename “Routines”")
        XCTAssertNil(store.toasts.current?.action.undo)
    }

    func testNewAreaOpensItsPageWithTheNameFieldAsked() async throws {
        let (store, _) = await loaded()
        let area = try XCTUnwrap(store.addArea())
        XCTAssertEqual(store.tree.bud(area.id)?.text, "New area")
        XCTAssertEqual(store.tree.parent(of: area.id), rootID)
        XCTAssertEqual(store.opened, .area(area.id))
        XCTAssertEqual(store.page, area.id)
        XCTAssertEqual(store.naming, area.id)
    }

    func testRenameFromTheMenuOpensThePageWithTheNameFieldAsked() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        store.rename(area: routines.id)
        XCTAssertEqual(store.opened, .area(routines.id))
        XCTAssertEqual(store.naming, routines.id)
    }

    func testTheEmojiSlotSetsAndClearsOneEmoji() async throws {
        let (store, vault) = await loaded()
        let routines = try area("Routines", in: store)
        store.pickEmoji(routines.id, "🌿")
        await store.settle()
        XCTAssertEqual(store.tree.bud(routines.id).map(AreaRow.init)?.emoji, "🌿")
        let records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == routines.id.uuidString }?.emoji, "🌿")
        store.pickEmoji(routines.id, "two words")
        await store.settle()
        XCTAssertEqual(store.tree.bud(routines.id)?.emoji, "🌿")
        store.pickEmoji(routines.id, nil)
        await store.settle()
        XCTAssertNil(store.tree.bud(routines.id).map(AreaRow.init)?.emoji)
    }

    func testClearingAnEmojiTheNameStartsWithTakesItOutOfTheName() async throws {
        let (store, _) = await loaded()
        let routines = try area("Routines", in: store)
        store.update(routines.id, text: "🌱 Routines", todo: false)
        await store.settle()
        XCTAssertEqual(store.tree.bud(routines.id).map(AreaRow.init)?.emoji, "🌱")
        store.pickEmoji(routines.id, nil)
        await store.settle()
        XCTAssertEqual(store.tree.bud(routines.id)?.text, "Routines")
        XCTAssertNil(store.tree.bud(routines.id).map(AreaRow.init)?.emoji)
    }
}
#endif
