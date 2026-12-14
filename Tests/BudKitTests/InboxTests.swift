import XCTest
@testable import BudKit

final class InboxTests: XCTestCase {
    func testCaptureLandsUnderTheInboxAsANoteWithItsSource() throws {
        var t = Tree()
        let first = t.capture("Call about the venue", source: "mac")
        let second = t.capture("Buy seed packets", source: "iphone")
        XCTAssertEqual(first.parent, inboxID)
        XCTAssertNil(first.state, "A capture is a note until it is enriched")
        XCTAssertEqual(first.source, "mac")
        XCTAssertEqual(second.source, "iphone")
        XCTAssertNil(second.order, "No numbers in the Inbox: it sorts by name")
        XCTAssertEqual(t.inbox().map(\.text), ["Buy seed packets", "Call about the venue"])
        XCTAssertNotEqual(inboxID, rootID)
    }

    func testInboxBudsAreNotUnderTheRootOrInAnyLens() throws {
        var t = Tree.seed()
        let before = t.walk(under: rootID).map(\.id)
        let pinned = t.pinned().map(\.id)
        let openCount = t.openTodos().flatMap(\.todos).count
        let today = t.today()
        let todayCount = today.due.count + today.scheduled.count
        let captured = t.capture("Stray thought", source: "tv")
        t.setPinned(captured.id, true)
        t.setDue(captured.id, Date().addingTimeInterval(-86_400))
        XCTAssertEqual(t.walk(under: rootID).map(\.id), before)
        XCTAssertEqual(t.pinned().map(\.id), pinned)
        XCTAssertEqual(t.openTodos().flatMap(\.todos).count, openCount)
        let again = t.today()
        XCTAssertEqual(again.due.count + again.scheduled.count, todayCount)
        XCTAssertFalse(t.children(of: rootID).contains { $0.id == captured.id })
    }

    func testSearchFindsInboxBudsWithTheTrailInbox() throws {
        var t = Tree.seed()
        let captured = t.capture("Zebra idea", source: "ipad")
        let hits = TreeSearcher(tree: t).search("zebra")
        XCTAssertEqual(hits.map(\.id), [captured.id])
        XCTAssertEqual(hits.first?.trail, ["Inbox"])
        XCTAssertEqual(hits.first?.trailText, "Inbox")
    }

    func testMoveTargetsListEverythingAndEveryBudButNotTheBudsOwnBranch() throws {
        var t = Tree()
        let a = t.add("Alpha", todo: false, under: rootID)
        let b = t.add("Beta", todo: false, under: a.id)
        let c = t.add("Gamma", todo: false, under: rootID)
        let captured = t.capture("Captured", source: "mac")
        let all = MoveTargets(tree: t).matching("", for: captured.id)
        XCTAssertEqual(all.map(\.id), [rootID, a.id, b.id, c.id], "Everything first, the inbox is not a home")
        XCTAssertEqual(all.first?.title, "Everything")
        XCTAssertEqual(MoveTargets(tree: t).matching("  GAM ", for: captured.id).map(\.id), [c.id])
        XCTAssertEqual(MoveTargets(tree: t).matching("", for: a.id).map(\.id), [rootID, c.id], "Not itself or its branch")
        XCTAssertEqual(MoveTargets(tree: t).matching("every", for: a.id).map(\.id), [rootID])
    }

    func testMoveReparentsTheWholeBranchAfterTheLastChild() throws {
        var t = Tree()
        let thread = t.add("Thread", todo: false, under: rootID)
        let existing = t.add("Existing", todo: false, under: thread.id)
        let captured = t.capture("Captured", source: "mac")
        let child = t.add("Detail", todo: false, under: captured.id)
        XCTAssertTrue(t.move(captured.id, under: thread.id))
        XCTAssertEqual(t.bud(captured.id)?.parent, thread.id)
        XCTAssertEqual(t.children(of: thread.id).map(\.text), ["Captured", "Existing"], "By name in a level with no numbers")
        XCTAssertNil(t.bud(captured.id)?.order)
        XCTAssertEqual(t.bud(child.id)?.parent, captured.id, "The branch travels with it")
        XCTAssertTrue(t.inbox().isEmpty)
        XCTAssertEqual(t.walk(under: thread.id).map(\.text), ["Captured", "Detail", "Existing"])
        // In a level put in order by hand all through it lands after the last number.
        t.number([existing.id, captured.id], under: thread.id)
        let later = t.capture("Later", source: "mac")
        XCTAssertTrue(t.move(later.id, under: thread.id))
        XCTAssertEqual(t.children(of: thread.id).map(\.text), ["Existing", "Captured", "Later"])
        XCTAssertEqual(t.bud(later.id)?.order, 3)
    }

    func testMoveToTheRootIsAllowed() throws {
        var t = Tree()
        let captured = t.capture("Captured", source: "mac")
        XCTAssertTrue(t.move(captured.id, under: rootID))
        XCTAssertEqual(t.children(of: rootID).map(\.id), [captured.id])
    }

    func testMoveRefusesItselfAndItsOwnDescendants() throws {
        var t = Tree()
        let a = t.add("A", todo: false, under: rootID)
        let b = t.add("B", todo: false, under: a.id)
        let c = t.add("C", todo: false, under: b.id)
        let before = t
        XCTAssertFalse(t.move(a.id, under: a.id), "Under itself")
        XCTAssertFalse(t.move(a.id, under: b.id), "Under its child")
        XCTAssertFalse(t.move(a.id, under: c.id), "Under its descendant")
        XCTAssertEqual(t, before, "A refused move changes nothing")
    }

    func testMoveRefusesAnUnknownBudOrParent() throws {
        var t = Tree()
        let a = t.add("A", todo: false, under: rootID)
        let before = t
        XCTAssertFalse(t.move(UUID(), under: rootID))
        XCTAssertFalse(t.move(a.id, under: UUID()))
        XCTAssertFalse(t.move(rootID, under: a.id))
        XCTAssertEqual(t, before)
    }

    func testOldFilesDecodeWithoutASource() throws {
        let json = """
        {"buds":[{"id":"11111111-1111-1111-1111-111111111111","text":"Old bud","parent":"00000000-0000-0000-0000-000000000000","order":1}]}
        """
        let t = try JSONDecoder().decode(Tree.self, from: Data(json.utf8))
        XCTAssertNil(t.buds.first?.source)
        let captured = Tree().capturing("Fresh", source: "mac")
        let data = try JSONEncoder().encode(captured)
        let again = try JSONDecoder().decode(Tree.self, from: data)
        XCTAssertEqual(again.inbox().first?.source, "mac", "The source survives a save")
    }

    func testTheSeedHoldsTwoCapturesOneOfThemEnrichedYesterday() throws {
        let t = Tree.seed()
        let inbox = t.inbox()
        XCTAssertEqual(inbox.count, 2)
        XCTAssertTrue(inbox.allSatisfy { $0.source != nil && $0.parent == inboxID && !$0.isTodo })
        XCTAssertEqual(inbox.map { t.hasChildren($0.id) }, [true, false], "One capture has something inside already")
        XCTAssertEqual(t.inboxGroups().map(\.label), ["Today", "Yesterday"])
    }

    func testInboxGroupsByDayNewestFirstWithTodayAndYesterday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 9)))
        let day: TimeInterval = 86_400
        var t = Tree()
        let old = t.capture("Printer samples", source: "mac", created: now.addingTimeInterval(-3 * day))
        let early = t.capture("Morning thought", source: "iphone", created: now.addingTimeInterval(-2 * 3600))
        let late = t.capture("Later thought", source: "mac", created: now.addingTimeInterval(-3600))
        let yesterday = t.capture("A recipe", source: "mac", created: now.addingTimeInterval(-1 * day))
        t.add("Paper weights", todo: false, under: old.id)
        let groups = t.inboxGroups(now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.label), ["Today", "Yesterday", "Fri 30 Oct"])
        XCTAssertEqual(groups[0].buds.map(\.id), [late.id, early.id], "Newest first within a day")
        XCTAssertEqual(groups[1].buds.map(\.id), [yesterday.id])
        XCTAssertEqual(groups[2].buds.map(\.id), [old.id], "A capture with something inside stays in its day")
    }
}

private extension Tree {
    func capturing(_ line: String, source: String) -> Tree {
        var copy = self
        copy.capture(line, source: source)
        return copy
    }
}
