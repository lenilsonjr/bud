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

    func testThePhoneTellsTheWatchWhatItTookAndTheWatchMarksIt() throws {
        let defaults = try freshDefaults()
        let taken = TakenWatchLines(defaults: defaults)
        let lines = try (0..<3).map { try XCTUnwrap(WatchLine(text: "Line \($0)", at: moment)) }
        taken.take(lines[0].id)
        taken.take(lines[2].id)
        XCTAssertTrue(taken.contains(lines[0].id))
        XCTAssertFalse(taken.contains(lines[1].id))
        let told = TakenWatchLines.ids(in: taken.context)
        XCTAssertEqual(told, [lines[0].id, lines[2].id])
        XCTAssertEqual(TakenWatchLines.ids(in: ["taken": 3]), [])
        var sent = SentWatchLines()
        lines.forEach { sent.sent($0) }
        XCTAssertTrue(sent.taken(told))
        XCTAssertFalse(sent.taken(told), "nothing more to mark")
        XCTAssertEqual(sent.untaken.map(\.id), [lines[1].id], "a line the phone took is not sent again")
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
            parent: vault.inboxPath, title: line.text, kind: .todo, source: WatchLine.source, created: line.at,
            preferredPath: line.id.uuidString
        )
        let tree = await vault.tree
        let bud = try XCTUnwrap(tree.bud(line.id))
        XCTAssertEqual(path, line.id.uuidString)
        XCTAssertEqual(bud.parent, inboxID)
        XCTAssertEqual(bud.state, .open)
        XCTAssertNil(bud.when)
        XCTAssertEqual(bud.source, "watch")
        XCTAssertEqual(bud.created, moment, "the moment it was said, not the moment it arrived")
        XCTAssertEqual(tree.inboxWaiting().map(\.id), [line.id])
    }
}

#if canImport(SwiftUI)
@MainActor
final class WatchCaptureStoreTests: XCTestCase {
    func testAWatchLineLandsInTheInboxOpenWithNoWhenAndItsWord() async throws {
        let store = BudStore(fileURL: nil)
        let at = Date(timeIntervalSince1970: (store.now.timeIntervalSince1970 - 90).rounded(.down))
        let line = try XCTUnwrap(WatchLine(text: "Book the venue", at: at))
        var landed = false
        let bud = try XCTUnwrap(store.capture(line, announce: true) { landed = true })
        await store.settle()
        XCTAssertTrue(landed)
        XCTAssertEqual(bud.id, line.id, "the bud carries the line's id")
        XCTAssertNil(store.capture(line, announce: true), "the same line again while the tree holds it")
        let kept = try XCTUnwrap(store.tree.bud(bud.id))
        XCTAssertEqual(kept.parent, inboxID)
        XCTAssertEqual(kept.state, .open)
        XCTAssertTrue(kept.isTodo)
        XCTAssertNil(kept.when)
        XCTAssertEqual(kept.source, "watch")
        XCTAssertEqual(kept.created, at, "the moment it was said, after the reload from the vault")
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
