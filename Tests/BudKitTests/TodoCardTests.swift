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
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private var now: Date { utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))! }

    func testTheRowDrawsOnlyWhatIsSet() {
        let tree = tree()
        let plain = TodoRowParts(review, in: TodoLookup(tree), mixesAreas: false, now: now, calendar: utc)
        XCTAssertFalse(plain.hasNote)
        XCTAssertNil(plain.count)
        XCTAssertNil(plain.host)
        XCTAssertEqual(plain.tags, [])
        XCTAssertNil(plain.shownArea, "a list of one area draws no area")
        XCTAssertEqual(plain.area?.name, "Q4 roadmap", "but the card still has it")
        XCTAssertNil(plain.time)
        XCTAssertNil(plain.deadline)

        let full = TodoRowParts(friday, in: TodoLookup(tree), mixesAreas: true, now: now, calendar: utc)
        XCTAssertTrue(full.hasNote)
        XCTAssertEqual(full.count, "0/1", "a linked to-do counts inside")
        XCTAssertEqual(full.host, "example.org")

        let mixed = TodoRowParts(issue, in: TodoLookup(tree), mixesAreas: true, now: now, calendar: utc)
        XCTAssertEqual(mixed.count, "1/2")
        XCTAssertEqual(mixed.shownArea?.emoji, "🚀")
        XCTAssertEqual(mixed.area?.name, "Launch the newsletter")
        XCTAssertEqual(mixed.tags, ["writing"])
    }

    func testTheCountUnfoldsOneLevelOnly() {
        let lookup = TodoLookup(tree())
        let top = { (id: UUID) in TodoLine.id(id, under: nil) }
        XCTAssertEqual(TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: []).map(\.bud.id), [issue.id, friday.id])
        let unfolded: Set = [top(issue.id), TodoLine.id(sender.id, under: issue.id), top(friday.id)]
        let lines = TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: unfolded)
        XCTAssertEqual(lines.map(\.bud.id), [issue.id, pick.id, sender.id, friday.id, review.id])
        XCTAssertEqual(lines.map(\.depth), [0, 1, 1, 0, 1])
        XCTAssertEqual(lines[2].unfolded, false, "one level down stays folded")
        XCTAssertEqual(TodoRowParts(sender, in: lookup, mixesAreas: false, now: now).count, "0/1", "and still shows its count")
        XCTAssertEqual(Set(lines.map(\.id)).count, lines.count)
        let open = TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: unfolded, open: top(issue.id))
        XCTAssertEqual(open.map(\.bud.id), [issue.id, friday.id, review.id], "the open card shows its own to-dos inside")
    }

    func testOneCardIsOpenAtATimeByLine() {
        let lookup = TodoLookup(tree())
        let lines = TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: [TodoLine.id(friday.id, under: nil)])
        let focus = TodoFocus()
        focus.toggleOpen(lines[0])
        XCTAssertEqual(focus.open, lines[0].id)
        focus.toggleOpen(lines[1])
        XCTAssertEqual(focus.open, lines[1].id)
        XCTAssertEqual(focus.card, friday.id)
        focus.goInside(review.id)
        XCTAssertEqual(focus.card, review.id, "a title in the card goes inside in its place")
        focus.toggleOpen(lines[1])
        XCTAssertNil(focus.open)
        XCTAssertNil(focus.card)
        focus.toggleFold(lines[0].id)
        XCTAssertEqual(focus.unfolded, [lines[0].id])
        focus.toggleFold(lines[0].id)
        XCTAssertEqual(focus.unfolded, [])
    }

    func testTheNoteKeepsEveryLineThatIsNotATodoInside() {
        var tree = tree()
        tree.setBody(friday.id, "Warm.\n- [[Review the onboarding flow]]\n- [[Q4 roadmap]]\n- [[Nowhere]]\n- [[Friday focus]]\n```\n- [[Pick a name]]\n```")
        XCTAssertEqual(TodoLookup(tree).note(of: friday.id), "Warm.\n- [[Q4 roadmap]]\n- [[Nowhere]]\n- [[Friday focus]]\n```\n- [[Pick a name]]\n```")
        tree.setBody(friday.id, "- [[Review the onboarding flow]]\n")
        XCTAssertNil(TodoLookup(tree).note(of: friday.id))
    }

    func testTheCardsRowOfIcons() {
        var tree = tree()
        tree.setWhen(friday.id, utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14))!)
        tree.setLength(friday.id, 60)
        tree.setDue(friday.id, utc.date(from: DateComponents(year: 2026, month: 12, day: 5))!)
        let lookup = TodoLookup(tree)
        let bud = tree.bud(friday.id)!
        let row = TodoRowParts(bud, in: lookup, mixesAreas: false, now: now, calendar: utc)
        let parts = TodoCardPart.parts(for: bud, row: row, now: now, calendar: utc)
        XCTAssertEqual(parts.map(\.kind), [.when, .deadline, .tags, .area, .link, .repeats])
        XCTAssertEqual(parts.map(\.value), ["Today, 14:00, 1h", "Sat 5 Dec", nil, "Friday focus", "example.org", nil])
        let bareRow = TodoRowParts(review, in: lookup, mixesAreas: false, now: now, calendar: utc)
        XCTAssertEqual(TodoCardPart.parts(for: review, row: bareRow, now: now, calendar: utc).map(\.value), [nil, nil, nil, "Q4 roadmap", nil, nil])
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
        var linked = store.tree
        XCTAssertTrue(linked.linkTodo(holder.id, to: target.id))
        store.setBody(holder.id, try XCTUnwrap(linked.bud(holder.id)?.body))
        let line = try XCTUnwrap(TodoLine.lines([holder.id], in: TodoLookup(store.tree), unfolded: [TodoLine.id(holder.id, under: nil)]).first { $0.bud.id == target.id })
        store.toggle(line.bud.id)
        XCTAssertEqual(store.tree.bud(target.id)?.state, .done)
        XCTAssertEqual(store.tree.bud(holder.id)?.state, .open)
    }
}
#endif
