import XCTest
@testable import BudKit

/// The title and emoji an area's page renames it to, and the name it may not take.
final class AreaNameTests: XCTestCase {
    private func bud(_ text: String, emoji: String? = nil) -> Bud {
        var bud = Bud(text: text)
        bud.emoji = emoji
        return bud
    }

    func testAnEmptyOrUnchangedNameRenamesNothing() {
        let routines = bud("Routines")
        XCTAssertNil(AreaRow.renamed(routines, to: ""))
        XCTAssertNil(AreaRow.renamed(routines, to: "  \n"))
        XCTAssertNil(AreaRow.renamed(routines, to: " Routines "))
        XCTAssertNil(AreaRow.renamed(bud("Routines", emoji: "🌿"), to: "Routines"))
        XCTAssertNil(AreaRow.renamed(bud("🌱 Routines"), to: "Routines"))
        XCTAssertEqual(AreaRow.renamed(routines, to: " Habits ")?.text, "Habits")
        XCTAssertNil(AreaRow.renamed(routines, to: "Habits")?.emoji)
    }

    func testTheEmojiAreaShowsBecomesItsOwnAndTheTitleCarriesNone() {
        let renamed = AreaRow.renamed(bud("🌱 Routines"), to: "Habits")
        XCTAssertEqual(renamed?.text, "Habits")
        XCTAssertEqual(renamed?.emoji, "🌱")
        let own = AreaRow.renamed(bud("Routines", emoji: "🌿"), to: "Habits")
        XCTAssertEqual(own?.text, "Habits")
        XCTAssertEqual(own?.emoji, "🌿")
    }

    func testANameTypedWithAnEmojiSetsThatEmojiOnce() {
        let typed = AreaRow.renamed(bud("Routines", emoji: "🌿"), to: "🌻 Routines")
        XCTAssertEqual(typed?.text, "Routines")
        XCTAssertEqual(typed?.emoji, "🌻")
        XCTAssertNil(AreaRow.renamed(bud("Routines", emoji: "🌻"), to: "🌻 Routines"))
    }

    func testPickingAnEmojiSetsItsOwnAndTakesOneOutOfTheTitle() {
        let picked = AreaRow.picking("🌿", on: bud("🌱 Routines"))
        XCTAssertEqual(picked?.text, "Routines")
        XCTAssertEqual(picked?.emoji, "🌿")
        let set = AreaRow.picking("🌿", on: bud("Routines"))
        XCTAssertEqual(set?.text, "Routines")
        XCTAssertEqual(set?.emoji, "🌿")
        XCTAssertNil(AreaRow.picking("🌿", on: bud("Routines", emoji: "🌿")))
        XCTAssertNil(AreaRow.picking("two words", on: bud("Routines")))
    }

    func testRemovingTheEmojiClearsBothPlaces() {
        let cleared = AreaRow.picking(nil, on: bud("🌱 Routines", emoji: "🌿"))
        XCTAssertEqual(cleared?.text, "Routines")
        XCTAssertNil(cleared?.emoji)
        XCTAssertEqual(AreaRow.picking("", on: bud("🌱 Routines"))?.text, "Routines")
        XCTAssertNil(AreaRow.picking(nil, on: bud("Routines")))
    }

    func testASiblingByTheSameNameButForCaseIsTaken() throws {
        let tree = Tree.seedAsMade()
        let routines = try XCTUnwrap(tree.children(of: rootID).first { $0.text == "Routines" })
        XCTAssertEqual(tree.sibling(of: routines.id, named: "gift IDEAS")?.text, "Gift ideas")
        XCTAssertNil(tree.sibling(of: routines.id, named: "routines"))
        XCTAssertNil(tree.sibling(of: routines.id, named: "Design notes"))
        XCTAssertNil(tree.sibling(of: UUID(), named: "Gift ideas"))
    }
}

#if canImport(SwiftUI)
/// Renaming an area or a folder from its page, the name field a new area opens with, and the
/// emoji before its name.
@MainActor
final class AreaPageTests: XCTestCase {
    private func loaded() async -> (BudStore, MemoryVault) {
        let vault = MemoryVault(tree: Tree.seedAsMade())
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
        store.rename(page: routines.id)
        XCTAssertEqual(store.opened, .area(routines.id))
        XCTAssertEqual(store.naming, routines.id)
        store.show(.today)
        XCTAssertNil(store.naming)
        store.rename(page: routines.id)
        XCTAssertEqual(store.naming, routines.id)
    }

    func testPickingAnEmojiOnANameThatStartsWithOneWritesBothAtOnce() async throws {
        let (store, vault) = await loaded()
        let routines = try area("Routines", in: store)
        store.update(routines.id, text: "🌱 Routines", todo: false)
        await store.settle()
        store.pickEmoji(routines.id, "🌿")
        XCTAssertEqual(store.tree.bud(routines.id)?.text, "Routines")
        XCTAssertEqual(store.tree.bud(routines.id)?.emoji, "🌿")
        await store.settle()
        let record = try await vault.snapshot().first { $0.path == routines.id.uuidString }
        XCTAssertEqual(record?.title, "Routines")
        XCTAssertEqual(record?.emoji, "🌿")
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

    func testUseTheFolderIconClearsTheEmojiThroughPickEmoji() async throws {
        let (store, vault) = await loaded()
        let routines = try area("Routines", in: store)
        store.pickEmoji(routines.id, "🌿")
        await store.settle()
        // The picker's last row chooses nil, which the page hands to pickEmoji.
        store.pickEmoji(routines.id, nil)
        await store.settle()
        XCTAssertNil(store.tree.bud(routines.id)?.emoji)
        XCTAssertEqual(store.tree.bud(routines.id)?.text, "Routines")
        let record = try await vault.snapshot().first { $0.path == routines.id.uuidString }
        XCTAssertNil(record?.emoji)
    }
}
#endif
