import XCTest
@testable import BudKit

/// What the widgets read: Today's rows and tomorrow's, Left from, the Inbox, the inside counts,
/// the file's round trip, the turn at midnight, and what each size draws.
final class WidgetSnapshotTests: XCTestCase {
    private let now = Tree.stillNow
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Three to-dos on Today, one done and one holding two inside with one of them done, a to-do
    /// left from yesterday, one for tomorrow, and the seed's two captures in the Inbox with a
    /// to-do typed there.
    private func sample() -> (tree: Tree, today: [Bud], inboxTodo: Bud, tomorrow: Bud) {
        var tree = Tree.seedAsMade(now: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
        let tomorrowDay = calendar.date(byAdding: .day, value: 1, to: now)!
        let name = tree.walk(under: rootID).first { $0.text == "Pick a name" }!
        let verify = tree.walk(under: rootID).first { $0.text == "Verify the address" }!
        let tenMinutes = tree.walk(under: rootID).first { $0.text == "Ten minutes a day" }!
        let review = tree.walk(under: rootID).first { $0.text == "Review the onboarding flow" }!
        let walk = tree.walk(under: rootID).first { $0.text == "A walk before the first meeting" }!
        tree.setWhen(walk.id, yesterday)
        for bud in [name, verify, tenMinutes] { tree.setWhen(bud.id, calendar.startOfDay(for: now)) }
        tree.toggle(tenMinutes.id)
        let shortlist = tree.children(of: name.id).first { $0.text == "Shortlist three candidates" }!
        tree.toggle(shortlist.id)
        tree.setWhen(review.id, tomorrowDay)
        let typed = tree.add("Call the framer about the cover print", todo: true, under: inboxID, created: now.addingTimeInterval(30))
        return (tree, [name, verify, tenMinutes], typed, review)
    }

    func testTodaysRowsCarryTheDoneFlagAndTheCountsInside() throws {
        let (tree, today, _, tomorrow) = sample()
        let snapshot = WidgetSnapshot.make(from: tree, on: now, calendar: calendar)
        XCTAssertEqual(snapshot.day, calendar.startOfDay(for: now))
        XCTAssertEqual(Set(snapshot.today.map(\.id)), Set(today.map(\.id)))
        let name = try XCTUnwrap(snapshot.today.first { $0.id == today[0].id })
        XCTAssertEqual(name.title, "Pick a name")
        XCTAssertFalse(name.done)
        XCTAssertFalse(name.note)
        XCTAssertEqual(name.inside, 2)
        XCTAssertEqual(name.insideDone, 1)
        XCTAssertEqual(name.progress, "1 of 2")
        let done = try XCTUnwrap(snapshot.today.first { $0.id == today[2].id })
        XCTAssertTrue(done.done)
        XCTAssertNil(done.progress)
        XCTAssertEqual(snapshot.page(at: now, calendar: calendar).count, 2, "Open to-dos only")
        XCTAssertEqual(snapshot.leftFrom, 1)
        XCTAssertEqual(snapshot.tomorrow.map(\.id), [tomorrow.id])
    }

    func testTheInboxRowsAreTheInboxPagesWithItsCount() {
        let (tree, _, typed, _) = sample()
        let snapshot = WidgetSnapshot.make(from: tree, on: now, calendar: calendar)
        XCTAssertEqual(snapshot.inbox.map(\.id), tree.inboxWaiting().map(\.id))
        XCTAssertEqual(snapshot.inbox.first?.id, typed.id, "Newest first")
        XCTAssertEqual(snapshot.inbox.map(\.note), [false, true, true])
        XCTAssertEqual(snapshot.inboxCount, 3)
        XCTAssertEqual(snapshot.inboxOpen, 3)
    }

    func testTheInboxKeepsTenRowsAndCountsThemAll() {
        var tree = Tree()
        for n in 0..<14 { tree.add("Line \(n)", todo: true, under: inboxID, created: now.addingTimeInterval(Double(n))) }
        let snapshot = WidgetSnapshot.make(from: tree, on: now, calendar: calendar)
        XCTAssertEqual(snapshot.inbox.count, 10)
        XCTAssertEqual(snapshot.inboxCount, 14)
        let large = WidgetLines(.inbox, snapshot, at: now, size: .large, calendar: calendar)
        XCTAssertEqual(large.rows.count, 10)
        XCTAssertEqual(large.moreLine, "and 4 more")
    }

    func testTheFileRoundTrips() throws {
        let snapshot = WidgetSnapshot.make(from: sample().tree, on: now, calendar: calendar)
        XCTAssertEqual(WidgetSnapshot.decoded(try snapshot.encoded()), snapshot)
        let folder = try temporaryFolder()
        XCTAssertNil(WidgetSnapshot.read(from: folder), "No file yet")
        try snapshot.write(to: folder)
        XCTAssertEqual(WidgetSnapshot.read(from: folder), snapshot)
        try Data("not a snapshot".utf8).write(to: folder.appendingPathComponent(WidgetSnapshot.fileName))
        XCTAssertNil(WidgetSnapshot.read(from: folder), "An unreadable file is no snapshot")
    }

    func testTheTimelineTurnsAtTheNextMidnight() {
        let midnight = WidgetSnapshot.nextMidnight(after: now, calendar: calendar)
        XCTAssertEqual(midnight, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)))
        XCTAssertGreaterThan(midnight, now)
        XCTAssertEqual(WidgetSnapshot.nextMidnight(after: calendar.startOfDay(for: now), calendar: calendar), midnight)
    }

    func testAfterMidnightTodayIsTomorrowsListAndWhatWasLeftOpenMovesToLeftFrom() {
        let (tree, _, _, tomorrow) = sample()
        let snapshot = WidgetSnapshot.make(from: tree, on: now, calendar: calendar)
        let next = snapshot.page(at: WidgetSnapshot.nextMidnight(after: now, calendar: calendar), calendar: calendar)
        XCTAssertEqual(next.rows.map(\.id), [tomorrow.id])
        XCTAssertEqual(next.count, 1)
        XCTAssertEqual(next.leftFrom, 3, "Yesterday's one and today's two still open")
        let later = snapshot.page(at: calendar.date(byAdding: .day, value: 3, to: now)!, calendar: calendar)
        XCTAssertTrue(later.rows.isEmpty)
        XCTAssertEqual(later.leftFrom, 4)
    }

    func testACheckFromAWidgetShowsDoneAtOnce() {
        let (tree, today, typed, _) = sample()
        let snapshot = WidgetSnapshot.make(from: tree, on: now, calendar: calendar)
        let note = snapshot.inbox.first { $0.note }!.id
        let checked = snapshot.checking([today[1].id, typed.id, note, UUID()])
        XCTAssertTrue(checked.today.first { $0.id == today[1].id }!.done)
        XCTAssertEqual(checked.page(at: now, calendar: calendar).count, 1)
        XCTAssertTrue(checked.inbox.first { $0.id == typed.id }!.done)
        XCTAssertFalse(checked.inbox.first { $0.id == note }!.done, "A note has no box")
        XCTAssertEqual(checked.inboxOpen, 2)
    }

    func testEachSizeDrawsWhatFitsAndSaysHowManyMore() {
        var tree = Tree()
        for n in 0..<6 {
            let bud = tree.add("To-do \(n)", todo: true, under: inboxID, created: now.addingTimeInterval(Double(n)))
            tree.setWhen(bud.id, calendar.startOfDay(for: now))
        }
        let snapshot = WidgetSnapshot.make(from: tree, on: now, calendar: calendar)
        let medium = WidgetLines(.today, snapshot, at: now, size: .medium, calendar: calendar)
        XCTAssertEqual(medium.rows.count, 4)
        XCTAssertEqual(medium.moreLine, "and 2 more")
        let large = WidgetLines(.today, snapshot, at: now, size: .large, calendar: calendar)
        XCTAssertEqual(large.rows.count, 6)
        XCTAssertNil(large.moreLine)
        let small = WidgetLines(.today, snapshot, at: now, size: .small, calendar: calendar)
        XCTAssertEqual(small.rows.count, 2)
        XCTAssertEqual(small.moreLine, "and 4 more")
        XCTAssertEqual(small.count, 6)
        XCTAssertEqual(small.inline, "6 for today")
    }

    func testAnEmptySnapshotDrawsNoRows() {
        let empty = WidgetSnapshot.empty(on: now, calendar: calendar)
        let lines = WidgetLines(.today, empty, at: now, size: .large, calendar: calendar)
        XCTAssertTrue(lines.rows.isEmpty)
        XCTAssertEqual(lines.count, 0)
        XCTAssertNil(lines.moreLine)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("widgets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
}
