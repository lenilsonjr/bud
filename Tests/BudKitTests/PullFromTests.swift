import XCTest
@testable import BudKit

/// Pull from as the tree answers it: Due soon, each area with its next to-do and its saved web
/// address, and Find over every open to-do, by words and `#tags`.
final class PullFromTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// 30 November 2026, a Monday, at 14:32.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14, minute: 32))!
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    /// The seed with no `when` or `due` anywhere.
    private func plain() -> Tree {
        var tree = Tree.seedAsMade(now: now)
        for bud in tree.buds {
            tree.setWhen(bud.id, nil)
            tree.setDue(bud.id, nil)
        }
        return tree
    }

    func testDueSoonHoldsOpenToDosDueWithinSevenDays() throws {
        var tree = plain()
        let area = try XCTUnwrap(tree.children(of: rootID).first)
        let soon = tree.add("Proofread the first issue", todo: true, under: area.id, created: now)
        let week = tree.add("Mail the subscribers", todo: true, under: inboxID, created: now)
        let later = tree.add("Reprint the flyers", todo: true, under: area.id, created: now)
        let done = tree.add("Order paper", todo: true, under: area.id, created: now)
        tree.setDue(soon.id, day(2))
        tree.setDue(week.id, day(7))
        tree.setDue(later.id, day(9))
        tree.setDue(done.id, day(1))
        tree.toggle(done.id)
        let pull = PullFrom(tree, now: now, calendar: calendar)
        XCTAssertEqual(pull.dueSoon.map(\.id), [soon.id, week.id])
    }

    func testEachAreaWithOpenToDosShowsItsNextToDoAndItsWebAddress() throws {
        var tree = plain()
        let area = try XCTUnwrap(tree.children(of: rootID).first)
        tree.setEmoji(area.id, "📰")
        tree.setBody(area.id, "Drafts live at https://example.com/drafts. Ask before sharing.")
        let empty = tree.add("Garden", todo: false, under: rootID, created: now)
        let pull = PullFrom(tree, now: now, calendar: calendar)
        let group = try XCTUnwrap(pull.groups.first { $0.id == area.id })
        XCTAssertEqual(group.area.emoji, "📰")
        XCTAssertEqual(group.area.name, area.text)
        XCTAssertEqual(group.next.state, .open)
        XCTAssertTrue(tree.ancestors(of: group.next.id).contains(area.id))
        XCTAssertEqual(group.link?.absoluteString, "https://example.com/drafts")
        XCTAssertFalse(pull.groups.contains { $0.id == empty.id }, "an area with no open to-do is left out")
        XCTAssertEqual(Set(pull.groups.map(\.id)), Set(tree.areaNextSteps().map(\.area.id)))
    }

    func testFindSearchesEveryOpenToDoByWordsAndTags() throws {
        var tree = plain()
        let area = try XCTUnwrap(tree.children(of: rootID).first)
        let deep = try XCTUnwrap(tree.walk(under: area.id).last { $0.state == .open })
        let flyers = tree.add("Reprint the flyers", todo: true, under: deep.id, created: now)
        tree.setBody(flyers.id, "#print/local")
        let inbox = tree.add("Call the printer about flyers", todo: true, under: inboxID, created: now)
        tree.setBody(inbox.id, "#Print")
        let done = tree.add("Fold the flyers", todo: true, under: area.id, created: now)
        tree.setBody(done.id, "#print")
        tree.toggle(done.id)

        XCTAssertEqual(PullFrom.find("FLYERS", in: tree).map(\.id), [flyers.id, inbox.id])
        XCTAssertEqual(PullFrom.find("#print", in: tree).map(\.id), [flyers.id, inbox.id], "nested tags count")
        XCTAssertEqual(PullFrom.find("#print/local", in: tree).map(\.id), [flyers.id])
        XCTAssertEqual(PullFrom.find("call #print", in: tree).map(\.id), [inbox.id])
        XCTAssertEqual(PullFrom.find("reprint printer", in: tree).map(\.id), [])
        XCTAssertEqual(PullFrom.find("  ", in: tree).map(\.id), [])
        XCTAssertEqual(PullFrom.find("call #", in: tree).map(\.id), [inbox.id], "a lone # filters nothing yet")
        XCTAssertEqual(PullFrom.find("#", in: tree).map(\.id), [])
        XCTAssertEqual(PullFrom.find("flyers #1", in: tree).map(\.id), [], "a # part that is not a tag matches nothing")
    }
}

#if canImport(SwiftUI)
/// Pulling sets `when` to today and leaves the file where it is; the column's choice is kept.
@MainActor
final class PullFromStoreTests: XCTestCase {
    func testPullingSetsWhenToTodayAndKeepsTheFileInItsArea() async throws {
        let tree = Tree.seedAsMade(now: Tree.stillNow)
        let vault = MemoryVault(tree: tree)
        let store = BudStore(vault: vault, tree: tree, defaults: try freshDefaults())
        await store.reload()
        let area = try XCTUnwrap(store.tree.children(of: rootID).first)
        let bud = try XCTUnwrap(store.add("Proofread the first issue", todo: true, under: area.id))
        await store.settle()
        let before = try await vault.snapshot().first { $0.title == bud.text }

        store.planToday(bud.id)
        await store.settle()
        XCTAssertEqual(store.tree.bud(bud.id)?.parent, area.id)
        XCTAssertTrue(store.todayPage.list.contains { $0.id == bud.id })
        let saved = try await vault.snapshot()
        let after = try XCTUnwrap(saved.first { $0.title == bud.text })
        XCTAssertEqual(after.when, store.today)
        XCTAssertEqual(after.path, before?.path)
        XCTAssertEqual(after.parent, before?.parent)
    }

    func testPullFromAndFindAreMadeAgainWhenTheTreeChanges() async throws {
        let tree = Tree.seedAsMade(now: Tree.stillNow)
        let store = BudStore(vault: MemoryVault(tree: tree), tree: tree, defaults: try freshDefaults())
        XCTAssertEqual(store.pullFromFind("masthead"), [])
        let bud = try XCTUnwrap(store.add("Pick the masthead font", todo: true, under: inboxID))
        XCTAssertEqual(store.pullFromFind("masthead").map(\.id), [bud.id])
        store.setDue(bud.id, store.today)
        XCTAssertTrue(store.pullFrom.dueSoon.contains { $0.id == bud.id })
    }

    func testPullFromCanBeHiddenAndTheChoiceIsKept() throws {
        let defaults = try freshDefaults()
        let tree = Tree.seedAsMade()
        let store = BudStore(vault: MemoryVault(tree: tree), tree: tree, defaults: defaults)
        store.pullFromShown = true
        store.pullFromShown = false
        XCTAssertFalse(BudStore(vault: MemoryVault(tree: tree), tree: tree, defaults: defaults).pullFromShown)
        store.pullFromShown = true
        XCTAssertTrue(BudStore(vault: MemoryVault(tree: tree), tree: tree, defaults: defaults).pullFromShown)
    }
}
#endif
