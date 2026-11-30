import XCTest
@testable import BudKit

/// What a capture makes on today's page: a journal line, or a to-do when asked or typed as one.
final class CaptureTests: XCTestCase {
    func testPlainTextIsAJournalLineAndABoxOrTheToggleAToDo() {
        XCTAssertEqual(CaptureRelay.Line(text: " Slept well. ").today.text, "Slept well.")
        XCTAssertFalse(CaptureRelay.Line(text: "Slept well.").today.todo)
        let typed = CaptureRelay.Line(text: "[] Call the printer").today
        XCTAssertEqual(typed.text, "Call the printer")
        XCTAssertTrue(typed.todo)
        let toggled = CaptureRelay.Line(text: "Call the printer", todo: true).today
        XCTAssertEqual(toggled.text, "Call the printer")
        XCTAssertTrue(toggled.todo)
        XCTAssertFalse(CaptureRelay.Line(text: "[]Call the printer").today.todo, "the box needs its space")
        XCTAssertEqual(CaptureRelay.Line(text: " [] ").today.text, "", "a box alone captures nothing")
    }
}

#if canImport(SwiftUI)
/// A capture through the store over a memory vault lands on today's page.
@MainActor
final class CaptureStoreVaultTests: XCTestCase {
    private func loaded() async throws -> (BudStore, MemoryVault) {
        let clock: @Sendable () -> Date = { Tree.stillNow }
        let devices = DeviceStore(peers: MemoryPeers(now: clock), now: clock)
        let tree = Tree.seed(now: Tree.stillNow)
        let vault = MemoryVault(tree: tree)
        let store = BudStore(vault: vault, tree: tree, devices: devices, defaults: try freshDefaults())
        await store.reload()
        return (store, vault)
    }

    func testPlainTextBecomesAJournalLine() async throws {
        let (store, vault) = try await loaded()
        let before = store.tree.inbox().count
        XCTAssertNil(store.capture(CaptureRelay.Line(text: "Slept well.", from: "Safari")))
        XCTAssertEqual(store.toasts.current?.action.message, "Added to today's journal")
        await store.settle()
        XCTAssertEqual(store.tree.inbox().count, before)
        let lines = try await vault.journal(store.now)
        XCTAssertEqual(lines, [JournalLine(time: JournalLine.time(store.now), text: "Slept well. (from Safari)")])
        XCTAssertEqual(store.journal, lines)

        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        XCTAssertEqual(store.journal, [])
        let after = try await vault.journal(store.now)
        XCTAssertEqual(after, [])
    }

    func testABoxAloneCapturesNothing() async throws {
        let (store, vault) = try await loaded()
        let before = store.tree
        XCTAssertNil(store.capture(CaptureRelay.Line(text: "[]")))
        await store.settle()
        XCTAssertEqual(store.tree, before)
        let lines = try await vault.journal(store.now)
        XCTAssertEqual(lines, [])
        XCTAssertNil(store.toasts.current)
    }

    func testABoxOrTheToggleMakesAToDoForToday() async throws {
        let (store, vault) = try await loaded()
        let typed = try XCTUnwrap(store.capture(CaptureRelay.Line(text: "[] Call the printer")))
        let toggled = try XCTUnwrap(store.capture(CaptureRelay.Line(text: "Order paper", todo: true, from: "Mail")))
        for bud in [typed, toggled] {
            XCTAssertEqual(bud.parent, inboxID)
            XCTAssertTrue(bud.isTodo)
            XCTAssertEqual(bud.when, store.today)
            XCTAssertTrue(store.todayPage.list.contains { $0.id == bud.id })
        }
        XCTAssertEqual(typed.text, "Call the printer")
        XCTAssertEqual(store.toasts.current?.action.message, "Captured to today's page")
        XCTAssertEqual(toggled.body, "from Mail")
        await store.settle()
        let saved = try await vault.snapshot()
        XCTAssertEqual(saved.first { $0.title == "Call the printer" }?.when, store.today)
        XCTAssertEqual(saved.first { $0.title == "Order paper" }?.state, .open)
        let lines = try await vault.journal(store.now)
        XCTAssertEqual(lines, [])
    }
}
#endif
