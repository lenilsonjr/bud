import XCTest
@testable import BudKit

/// Where a capture lands: the Inbox unless Today or Note is picked, Today when typed after "[] "
/// on the Inbox.
final class CaptureTests: XCTestCase {
    func testAPlainLineLandsInTheInboxByDefault() {
        let line = CaptureRelay.Line(text: " Ask about the spring fair ")
        XCTAssertEqual(line.landing, .inbox)
        XCTAssertEqual(line.resolved.text, "Ask about the spring fair")
        XCTAssertEqual(line.resolved.landing, .inbox)
    }

    func testAPickedLandingIsKept() {
        XCTAssertEqual(CaptureRelay.Line(text: "Order paper", landing: .today).resolved.landing, .today)
        XCTAssertEqual(CaptureRelay.Line(text: "Slept well.", landing: .journal).resolved.landing, .journal)
    }

    func testABoxOnTheInboxLandsOnToday() {
        let typed = CaptureRelay.Line(text: "[] Call the printer").resolved
        XCTAssertEqual(typed.text, "Call the printer")
        XCTAssertEqual(typed.landing, .today)
        for landing in [CaptureRelay.Landing.today, .journal] {
            let picked = CaptureRelay.Line(text: "[] Call the printer", landing: landing).resolved
            XCTAssertEqual(picked.text, "[] Call the printer", "On Today or Note a box is plain text")
            XCTAssertEqual(picked.landing, landing)
        }
        let squeezed = CaptureRelay.Line(text: "[]Call the printer").resolved
        XCTAssertEqual(squeezed.landing, .inbox, "the box needs its space")
        XCTAssertEqual(squeezed.text, "[]Call the printer")
    }

    func testABoxAloneLeavesNoText() {
        XCTAssertEqual(CaptureRelay.Line(text: " [] ").resolved.text, "", "a box alone captures nothing")
        XCTAssertEqual(CaptureRelay.Line(text: "[]", landing: .journal).resolved.text, "[]", "On Note it is plain text")
    }

    func testTheOriginNamesTheApp() {
        XCTAssertEqual(CaptureRelay.Line.origin("Safari"), "from Safari")
        XCTAssertNil(CaptureRelay.Line.origin(nil))
    }

    func testEachLandingSaysWhereItWent() {
        XCTAssertEqual(CaptureRelay.Landing.allCases.map(\.title), ["Inbox", "Today", "Note"])
        XCTAssertEqual(CaptureRelay.Landing.allCases.map(\.message), ["Added to the Inbox", "Added to Today", "Added to today's journal"])
    }
}

#if canImport(SwiftUI)
/// A capture through the store over a memory vault lands where it asked to.
@MainActor
final class CaptureStoreVaultTests: XCTestCase {
    private func loaded() async throws -> (BudStore, MemoryVault) {
        let clock: @Sendable () -> Date = { Tree.stillNow }
        let devices = DeviceStore(peers: MemoryPeers(now: clock), now: clock)
        let tree = Tree.seedAsMade(now: Tree.stillNow)
        let vault = MemoryVault(tree: tree)
        let store = BudStore(vault: vault, tree: tree, devices: devices, defaults: try freshDefaults())
        await store.reload()
        return (store, vault)
    }

    func testAPlainLineIsAnOpenToDoInTheInboxWithNoDay() async throws {
        let (store, vault) = try await loaded()
        let before = SidebarItem.count(of: .inbox, in: store.tree) ?? 0
        let bud = try XCTUnwrap(store.capture(CaptureRelay.Line(text: "Ask about the spring fair", from: "Safari", source: "mac")))
        XCTAssertEqual(bud.parent, inboxID)
        XCTAssertTrue(bud.isTodo)
        XCTAssertEqual(bud.state, .open)
        XCTAssertNil(bud.when)
        XCTAssertEqual(bud.source, "mac")
        XCTAssertEqual(bud.body, "from Safari")
        XCTAssertEqual(SidebarItem.count(of: .inbox, in: store.tree), before + 1)
        XCTAssertTrue(store.inboxList.contains { $0.id == bud.id })
        XCTAssertFalse(store.todayPage.list.contains { $0.id == bud.id })
        XCTAssertEqual(store.toasts.current?.action.message, "Added to the Inbox")
        await store.settle()
        let saved = try await vault.snapshot()
        let written = try XCTUnwrap(saved.first { $0.title == "Ask about the spring fair" })
        XCTAssertEqual(written.state, .open)
        XCTAssertNil(written.when)
        XCTAssertEqual(written.body, "from Safari")
        let lines = try await vault.journal(store.now)
        XCTAssertEqual(lines, [])

        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        XCTAssertNil(store.tree.bud(bud.id), "One undo takes it back")

        // The phone's sheet: its own device word and no app, so no body.
        let sheet = try XCTUnwrap(store.capture(CaptureRelay.Line(text: "Water the ferns", source: "iphone")))
        XCTAssertEqual(sheet.parent, inboxID)
        XCTAssertTrue(sheet.isTodo)
        XCTAssertNil(sheet.when)
        XCTAssertEqual(sheet.source, "iphone")
        XCTAssertEqual(sheet.body, "")
    }

    func testNoteBecomesAJournalLine() async throws {
        let (store, vault) = try await loaded()
        let before = store.tree.inbox().count
        XCTAssertNil(store.capture(CaptureRelay.Line(text: "Slept well.", landing: .journal, from: "Safari")))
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

    func testABoxOrTodayMakesAToDoForToday() async throws {
        let (store, vault) = try await loaded()
        let typed = try XCTUnwrap(store.capture(CaptureRelay.Line(text: "[] Call the printer")))
        let toggled = try XCTUnwrap(store.capture(CaptureRelay.Line(text: "Order paper", landing: .today, from: "Mail")))
        for bud in [typed, toggled] {
            XCTAssertEqual(bud.parent, inboxID)
            XCTAssertTrue(bud.isTodo)
            XCTAssertEqual(bud.when, store.today)
            XCTAssertTrue(store.todayPage.list.contains { $0.id == bud.id })
        }
        XCTAssertEqual(typed.text, "Call the printer")
        XCTAssertEqual(store.toasts.current?.action.message, "Added to Today")
        XCTAssertEqual(toggled.body, "from Mail")
        await store.settle()
        let saved = try await vault.snapshot()
        XCTAssertEqual(saved.first { $0.title == "Call the printer" }?.when, store.today)
        XCTAssertEqual(saved.first { $0.title == "Order paper" }?.state, .open)
        XCTAssertEqual(saved.first { $0.title == "Order paper" }?.body, "from Mail")
        let lines = try await vault.journal(store.now)
        XCTAssertEqual(lines, [])
    }
}
#endif
