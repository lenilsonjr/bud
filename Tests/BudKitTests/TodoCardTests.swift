import XCTest
@testable import BudKit

final class TodoCardTests: XCTestCase {
    private let launch = Bud(text: "🚀 Launch the newsletter", order: 0)
    private let roadmap = Bud(text: "Q4 roadmap", order: 1)
    private lazy var issue = Bud(text: "Ship the first issue", state: .open, parent: launch.id, order: 0, tags: ["writing"])
    private lazy var pick = Bud(text: "Pick a name", state: .done, parent: issue.id, order: 0)
    private lazy var sender = Bud(text: "Set up the sender", state: .open, parent: issue.id, order: 1)
    private lazy var dns = Bud(text: "Check the records", state: .open, parent: sender.id, order: 0)
    private lazy var review = Bud(text: "Review the onboarding flow", state: .open, parent: roadmap.id, order: 0)
    private let friday = Bud(text: "Friday focus", state: .open, order: 2, body: "The block for the week.\n- [[Review the onboarding flow]]\nSee https://example.org/plan")

    private func tree() -> Tree {
        Tree(buds: [launch, roadmap, issue, pick, sender, dns, review, friday])
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private var now: Date { utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))! }

    func testTheRowDrawsOnlyWhatIsSet() {
        let tree = tree()
        let plain = TodoRowParts(review, in: tree, mixesAreas: false, now: now, calendar: utc)
        XCTAssertFalse(plain.hasNote)
        XCTAssertNil(plain.count)
        XCTAssertNil(plain.host)
        XCTAssertEqual(plain.tags, [])
        XCTAssertNil(plain.area, "a list of one area draws no area")
        XCTAssertNil(plain.time)
        XCTAssertNil(plain.deadline)

        let full = TodoRowParts(friday, in: tree, mixesAreas: true, now: now, calendar: utc)
        XCTAssertTrue(full.hasNote)
        XCTAssertEqual(full.count, "0/1", "a linked to-do counts inside")
        XCTAssertEqual(full.host, "example.org")

        let mixed = TodoRowParts(issue, in: tree, mixesAreas: true, now: now, calendar: utc)
        XCTAssertEqual(mixed.count, "1/2")
        XCTAssertEqual(mixed.area?.emoji, "🚀")
        XCTAssertEqual(mixed.area?.name, "Launch the newsletter")
        XCTAssertEqual(mixed.tags, ["writing"])
    }

    func testTheCountUnfoldsOneLevelOnly() {
        let tree = tree()
        XCTAssertEqual(TodoLine.lines([issue.id, friday.id], in: tree, unfolded: []).map(\.bud.id), [issue.id, friday.id])
        let lines = TodoLine.lines([issue.id, friday.id], in: tree, unfolded: [issue.id, sender.id, friday.id])
        XCTAssertEqual(lines.map(\.bud.id), [issue.id, pick.id, sender.id, friday.id, review.id])
        XCTAssertEqual(lines.map(\.depth), [0, 1, 1, 0, 1])
        XCTAssertEqual(lines[2].unfolded, false, "one level down stays folded")
        XCTAssertEqual(TodoRowParts(sender, in: tree, mixesAreas: false, now: now).count, "0/1", "and still shows its count")
        XCTAssertEqual(Set(lines.map(\.id)).count, lines.count)
    }

    func testOneCardIsOpenAtATime() {
        let focus = TodoFocus()
        focus.toggleOpen(issue.id)
        XCTAssertEqual(focus.open, issue.id)
        focus.toggleOpen(friday.id)
        XCTAssertEqual(focus.open, friday.id)
        focus.toggleOpen(friday.id)
        XCTAssertNil(focus.open)
        focus.toggleFold(issue.id)
        XCTAssertEqual(focus.unfolded, [issue.id])
        focus.toggleFold(issue.id)
        XCTAssertEqual(focus.unfolded, [])
    }

    func testTheCardsRowOfIcons() {
        var tree = tree()
        tree.setWhen(friday.id, utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14))!)
        tree.setLength(friday.id, 60)
        tree.setDue(friday.id, utc.date(from: DateComponents(year: 2026, month: 12, day: 5))!)
        let parts = TodoCardPart.parts(for: tree.bud(friday.id)!, in: tree, now: now, calendar: utc)
        XCTAssertEqual(parts.map(\.kind), [.when, .deadline, .tags, .area, .link, .repeats])
        XCTAssertEqual(parts.map(\.value), ["Today, 14:00, 1h", "Sat 5 Dec", nil, "Friday focus", "example.org", nil])
        let bare = TodoCardPart.parts(for: review, in: tree, now: now, calendar: utc)
        XCTAssertEqual(bare.map(\.value), [nil, nil, nil, "Q4 roadmap", nil, nil])
    }
}

#if canImport(SwiftUI)
@MainActor
final class TodoCardStoreTests: XCTestCase {
    func testCheckingALinkedTodoChecksItsTarget() throws {
        let store = BudStore(fileURL: nil)
        let holder = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.state == .open })
        let target = try XCTUnwrap(store.tree.walk(under: rootID).first {
            $0.state == .open && $0.id != holder.id && !store.tree.ancestors(of: $0.id).contains(holder.id)
                && !store.tree.ancestors(of: holder.id).contains($0.id)
        })
        store.setBody(holder.id, "- [[\(BudLinks.target(for: target, in: store.tree))]]")
        let line = try XCTUnwrap(TodoLine.lines([holder.id], in: store.tree, unfolded: [holder.id]).first { $0.bud.id == target.id })
        store.toggle(line.bud.id)
        XCTAssertEqual(store.tree.bud(target.id)?.state, .done)
        XCTAssertEqual(store.tree.bud(holder.id)?.state, .open)
    }
}
#endif
