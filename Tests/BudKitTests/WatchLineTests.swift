import XCTest
@testable import BudKit

/// A line from the watch: the format both sides share, the ids the iPhone has taken, the list
/// the watch keeps, and where the line lands.
final class WatchLineTests: XCTestCase {
    private let moment = Date(timeIntervalSince1970: 1_796_000_000)

    func testALineGoesThroughTheTransferAndComesBackTheSame() throws {
        let line = try XCTUnwrap(WatchLine(text: "  Call the printer about the proofs \n", at: moment))
        XCTAssertEqual(line.text, "Call the printer about the proofs")
        let info = line.userInfo
        XCTAssertEqual(info["id"] as? String, line.id.uuidString)
        XCTAssertEqual(info["text"] as? String, "Call the printer about the proofs")
        XCTAssertEqual(info["at"] as? String, "2026-11-30T00:53:20Z")
        XCTAssertEqual(WatchLine(userInfo: info), line)
    }

    func testABlankLineIsRefusedEitherWay() {
        XCTAssertNil(WatchLine(text: "   \n"))
        XCTAssertNil(WatchLine(userInfo: ["id": UUID().uuidString, "text": "  ", "at": "2026-11-30T00:53:20Z"]))
    }

    func testATransferWithAMissingOrMalformedKeyIsRefused() {
        let id = UUID().uuidString
        XCTAssertNil(WatchLine(userInfo: ["text": "Proofs", "at": "2026-11-30T00:53:20Z"]))
        XCTAssertNil(WatchLine(userInfo: ["id": "not an id", "text": "Proofs", "at": "2026-11-30T00:53:20Z"]))
        XCTAssertNil(WatchLine(userInfo: ["id": id, "text": "Proofs", "at": "yesterday"]))
        XCTAssertNil(WatchLine(userInfo: ["id": id, "at": "2026-11-30T00:53:20Z"]))
    }

    func testATakenLineIsNotTakenTwiceAcrossARelaunch() throws {
        let defaults = try freshDefaults()
        let id = UUID()
        XCTAssertTrue(TakenWatchLines(defaults: defaults).take(id))
        XCTAssertFalse(TakenWatchLines(defaults: defaults).take(id), "a second ring over the same defaults remembers")
        XCTAssertEqual(TakenWatchLines(defaults: defaults).ids, [id])
    }

    func testTheTakenRingKeepsTheLastFifty() throws {
        let defaults = try freshDefaults()
        let taken = TakenWatchLines(defaults: defaults)
        let ids = (0..<60).map { _ in UUID() }
        ids.forEach { taken.take($0) }
        XCTAssertEqual(taken.ids, Array(ids.suffix(50)))
        XCTAssertTrue(taken.take(ids[0]), "the oldest fell off")
        XCTAssertFalse(taken.take(ids[59]))
    }

    func testTheWatchKeepsTwentyNewestFirstAndMarksWhatThePhoneTook() throws {
        let defaults = try freshDefaults()
        var sent = SentWatchLines()
        let lines = try (0..<22).map { try XCTUnwrap(WatchLine(text: "Line \($0)", at: moment)) }
        lines.forEach { sent.sent($0) }
        XCTAssertEqual(sent.entries.count, 20)
        XCTAssertEqual(sent.entries.first?.line.text, "Line 21")
        XCTAssertEqual(sent.entries.last?.line.text, "Line 2")
        sent.taken(lines[21].id)
        XCTAssertTrue(sent.entries[0].taken)
        XCTAssertFalse(sent.entries[1].taken)
        XCTAssertEqual(sent.untaken.first?.text, "Line 2", "sent again oldest first")
        XCTAssertFalse(sent.untaken.contains { $0.id == lines[21].id })
        sent.save(to: defaults)
        XCTAssertEqual(SentWatchLines.load(from: defaults), sent)
    }

    func testAWatchLineLandsInTheInboxAsAnOpenToDoWithNoWhen() async throws {
        let vault = MemoryVault(tree: Tree())
        let line = try XCTUnwrap(WatchLine(text: "Book the venue", at: moment))
        let path = try await vault.create(
            parent: vault.inboxPath, title: line.text, kind: .todo, source: WatchLine.source, preferredPath: line.id.uuidString
        )
        let tree = await vault.tree
        let bud = try XCTUnwrap(tree.bud(line.id))
        XCTAssertEqual(path, line.id.uuidString)
        XCTAssertEqual(bud.parent, inboxID)
        XCTAssertEqual(bud.state, .open)
        XCTAssertNil(bud.when)
        XCTAssertEqual(bud.source, "watch")
        XCTAssertEqual(tree.inboxWaiting().map(\.id), [line.id])
    }
}

#if canImport(SwiftUI)
@MainActor
final class WatchCaptureStoreTests: XCTestCase {
    func testAWatchLineLandsInTheInboxOpenWithNoWhenAndItsWord() throws {
        let store = BudStore(fileURL: nil)
        let at = store.now.addingTimeInterval(-90)
        let line = try XCTUnwrap(WatchLine(text: "Book the venue", at: at))
        let bud = try XCTUnwrap(store.capture(line, announce: true))
        let kept = try XCTUnwrap(store.tree.bud(bud.id))
        XCTAssertEqual(kept.parent, inboxID)
        XCTAssertEqual(kept.state, .open)
        XCTAssertTrue(kept.isTodo)
        XCTAssertNil(kept.when)
        XCTAssertEqual(kept.source, "watch")
        XCTAssertEqual(kept.created, at)
        XCTAssertTrue(store.tree.inboxWaiting().contains { $0.id == bud.id })
        XCTAssertEqual(store.toasts.current?.action.message, "Added to the Inbox")
    }

    func testAWatchLineTakenInTheBackgroundShowsNoToast() throws {
        let store = BudStore(fileURL: nil)
        let line = try XCTUnwrap(WatchLine(text: "Book the venue"))
        XCTAssertNotNil(store.capture(line, announce: false))
        XCTAssertNil(store.toasts.current)
    }
}
#endif
