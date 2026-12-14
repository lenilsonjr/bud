import XCTest
@testable import BudKit

/// The checks a widget leaves for the app, and the folder they share.
final class PendingChecksTests: XCTestCase {
    func testChecksAppendReadAndClear() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("checks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let checks = PendingChecks(folder: folder)
        XCTAssertEqual(checks.read(), [], "No file holds none")
        let (a, b) = (UUID(), UUID())
        try checks.append(a)
        try checks.append(b)
        try checks.append(a)
        XCTAssertEqual(PendingChecks(folder: folder).read(), [a, b], "In order, each once")
        XCTAssertEqual(checks.take(), [a, b])
        XCTAssertEqual(checks.read(), [])
        try checks.append(b)
        checks.clear()
        XCTAssertEqual(checks.read(), [])
        try Data("[".utf8).write(to: checks.file)
        XCTAssertEqual(checks.read(), [], "An unreadable file holds none")
    }

    func testOnlyOpenTodosStillThereAreChecked() {
        var tree = Tree()
        let open = tree.add("Call the printer", todo: true, under: inboxID)
        let done = tree.add("Order envelopes", todo: true, under: inboxID)
        tree.toggle(done.id)
        let note = tree.capture("Paper samples", source: "iphone")
        let gone = UUID()
        XCTAssertEqual(PendingChecks.applicable([open.id, done.id, note.id, gone, open.id], in: tree), [open.id])
    }

    func testTheAppAndTheWidgetsShareOneGroup() {
        XCTAssertEqual(WidgetGroup.identifier(forBundle: "com.example.bud"), "group.com.example.bud")
        XCTAssertEqual(WidgetGroup.identifier(forBundle: "com.example.bud.widgets"), "group.com.example.bud")
        XCTAssertEqual(
            WidgetGroup.checksNotification(forBundle: "com.example.bud.widgets"),
            WidgetGroup.checksNotification(forBundle: "com.example.bud"))
    }
}
