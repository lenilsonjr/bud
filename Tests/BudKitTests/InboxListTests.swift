import XCTest
@testable import BudKit

/// The Inbox on the sidebar's face: what sits right in the Inbox, open, with no `when`, newest
/// first, and the count its row shows.
final class InboxListTests: XCTestCase {
    private let now = Tree.stillNow

    func testTheSeedsCapturesAreInTheInboxNewestFirst() {
        let seed = Tree.seedAsMade(now: now)
        let waiting = seed.inboxWaiting()
        XCTAssertEqual(waiting.map(\.text), ["A recipe to try for the first issue", "Ask the printer about paper samples"])
        XCTAssertTrue(waiting.allSatisfy { !$0.isTodo }, "A capture is a note, and a note counts as open")
        XCTAssertEqual(SidebarItem.count(of: .inbox, in: seed), 2)
    }

    func testOnlyOpenBudsRightInTheInboxWithNoWhenAreListed() {
        var tree = Tree()
        let note = tree.capture("Paper samples", source: "mac", created: now)
        let todo = tree.add("Call the printer", todo: true, under: inboxID, created: now.addingTimeInterval(60))
        let inside = tree.add("Ask for the heavier stock", todo: true, under: todo.id, created: now.addingTimeInterval(120))
        let dated = tree.add("Choose the paper weight", todo: true, under: inboxID, created: now.addingTimeInterval(180))
        tree.setWhen(dated.id, now)
        let done = tree.add("Order envelopes", todo: true, under: inboxID, created: now.addingTimeInterval(240))
        _ = tree.close(done.id, cascade: false)
        let area = tree.add("Newsletter", todo: false, under: rootID, created: now)
        tree.add("Draft the intro", todo: true, under: area.id, created: now.addingTimeInterval(300))
        XCTAssertEqual(tree.inboxWaiting().map(\.id), [todo.id, note.id], "Newest first; not the one inside, the dated, the done or an area's")
        XCTAssertFalse(tree.inboxWaiting().contains { $0.id == inside.id })
        XCTAssertEqual(SidebarItem.count(of: .inbox, in: tree), 2)
    }

    func testADayAnAreaDoneOrTheTrashTakesABudOut() {
        var tree = Tree()
        let area = tree.add("Newsletter", todo: false, under: rootID, created: now)
        let today = tree.add("Plan today", todo: true, under: inboxID, created: now)
        let filed = tree.add("File away", todo: true, under: inboxID, created: now)
        let finished = tree.add("Finish", todo: true, under: inboxID, created: now)
        let dropped = tree.capture("Drop", source: "mac", created: now)
        XCTAssertEqual(tree.inboxWaiting().count, 4)
        tree.setWhen(today.id, now)
        XCTAssertTrue(tree.move(filed.id, under: area.id))
        _ = tree.close(finished.id, cascade: false)
        _ = tree.trash(dropped.id, at: now)
        XCTAssertEqual(tree.inboxWaiting(), [])
        XCTAssertNil(SidebarItem.count(of: .inbox, in: tree), "No count at zero")
    }

    func testAToDoTypedOnTodayIsNotInTheInbox() {
        var tree = Tree()
        // Today's add line: a to-do in the Inbox whose `when` is today.
        let typed = tree.add("Choose the paper weight", todo: true, under: inboxID, created: now)
        tree.setWhen(typed.id, Calendar.current.startOfDay(for: now))
        XCTAssertEqual(tree.inboxWaiting(), [])
        XCTAssertEqual(tree.day(on: now).map(\.id), [typed.id], "It is on Today")
    }

    func testANoteStaysInTheInboxWhateverItsWhen() {
        var tree = Tree()
        let note = tree.capture("Paper samples", source: "mac", created: now)
        tree.setWhen(note.id, now)
        XCTAssertEqual(tree.inboxWaiting().map(\.id), [note.id], "A note has no day to go to")
        XCTAssertEqual(tree.inboxWaitingCount(), 1)
        XCTAssertEqual(tree.day(on: now), [], "And no day lists it")
    }

    func testTheCountMatchesTheList() {
        var tree = Tree.seedAsMade(now: now)
        let todo = tree.add("Call the printer", todo: true, under: inboxID, created: now)
        tree.add("Choose the paper weight", todo: true, under: inboxID, created: now)
        _ = tree.close(todo.id, cascade: false)
        XCTAssertEqual(tree.inboxWaitingCount(), tree.inboxWaiting().count)
        XCTAssertEqual(tree.inboxWaitingCount(), 3)
    }

    func testANotesCardShowsNoDayParts() throws {
        var tree = Tree()
        let note = tree.capture("Paper samples", source: "mac", created: now)
        let todo = tree.add("Call the printer", todo: true, under: inboxID, created: now)
        let lookup = TodoLookup(tree)
        let kinds = { (bud: Bud) in
            TodoCardPart.parts(for: bud, row: TodoRowParts(bud, in: lookup, mixesAreas: false, now: self.now), now: self.now).map(\.kind)
        }
        XCTAssertEqual(kinds(note), [.tags, .area, .link], "No When, Deadline or repeat on a note")
        XCTAssertEqual(kinds(todo), TodoCardPart.Kind.allCases)
        XCTAssertFalse(TodoRowParts(note, in: lookup, mixesAreas: false, now: now).todo, "Its row draws no box")
    }

    func testOnlyTheInboxRowCarriesACount() {
        let seed = Tree.seedAsMade(now: now)
        for item in SidebarItem.items(in: seed) where item != .inbox {
            XCTAssertNil(SidebarItem.count(of: item, in: seed), "\(item)")
        }
    }
}

#if canImport(SwiftUI)
@MainActor
final class InboxListStoreTests: XCTestCase {
    private func sidebarStore() -> BudStore {
        let tree = Tree.seed()
        let store = BudStore(vault: MemoryVault(tree: tree, fileURL: nil), tree: tree)
        store.dayFace = true
        return store
    }

    func testACaptureIsInTheInboxAndTodayTakesItOut() throws {
        let store = sidebarStore()
        let before = store.inboxList.count
        let captured = try XCTUnwrap(store.capture("Ask about the spring fair"))
        XCTAssertEqual(store.inboxList.first?.id, captured.id)
        XCTAssertEqual(SidebarItem.count(of: .inbox, in: store.tree), before + 1)
        store.makeTodo(captured.id)
        XCTAssertTrue(store.land(captured.id, on: .today))
        XCTAssertFalse(store.inboxList.contains { $0.id == captured.id })
        XCTAssertTrue(store.todayPage.list.contains { $0.id == captured.id }, "It shows on Today")
    }

    func testAToDoAddedOnTheInboxPageHasNoWhenAndStays() throws {
        let store = sidebarStore()
        store.show(.inbox)
        let added = try XCTUnwrap(store.addToInbox("Call the printer"))
        XCTAssertTrue(added.isTodo)
        XCTAssertNil(store.tree.bud(added.id)?.when)
        XCTAssertEqual(store.tree.bud(added.id)?.parent, inboxID)
        XCTAssertEqual(store.inboxList.first?.id, added.id)
        XCTAssertEqual(store.toasts.current?.action.message, "Added to the Inbox")
        XCTAssertNil(store.addToInbox("   "), "A blank line adds nothing")
    }

    func testADropOnTheInboxRowMovesABudInAndTakesItsDayOff() throws {
        let store = sidebarStore()
        let area = try XCTUnwrap(SidebarItem.areas(in: store.tree).first).id
        let todo = try XCTUnwrap(store.add("Order the sticker proofs", todo: true, under: area))
        store.planToday(todo.id)
        XCTAssertTrue(store.fileInInbox(todo.id))
        XCTAssertEqual(store.tree.bud(todo.id)?.parent, inboxID)
        XCTAssertNil(store.tree.bud(todo.id)?.when)
        XCTAssertEqual(store.inboxList.first?.id, todo.id)
        XCTAssertEqual(store.toasts.current?.action.message, "Moved to the Inbox")
        XCTAssertFalse(store.fileInInbox(todo.id), "Already there with no day")
    }

    func testMoveToTakesABudOut() throws {
        let store = sidebarStore()
        let area = try XCTUnwrap(SidebarItem.areas(in: store.tree).first).id
        let added = try XCTUnwrap(store.addToInbox("Call the printer"))
        XCTAssertTrue(store.move(added.id, under: area))
        XCTAssertFalse(store.inboxList.contains { $0.id == added.id })
    }
}
#endif
