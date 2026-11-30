#if canImport(SwiftUI)
import XCTest
@testable import BudKit

/// A to-do that repeats: its card sets the schedule, and each time it comes round a fresh copy
/// of the to-do, with the to-dos inside it, lands where it lives.
@MainActor
final class RepeatTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private let monday = Trigger.Rule(every: .week, hour: 9, weekday: 2)

    /// The store with a to-do holding two, set to repeat every Monday.
    private func repeating() async throws -> (BudStore, Bud, Bud) {
        let store = BudStore(vault: MemoryVault(tree: Tree.seed()))
        await store.reload()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let todo = try XCTUnwrap(store.add("Send the weekly issue", todo: true, under: thread.id))
        store.add("Draft the intro", todo: true, under: todo.id)
        store.add("Pick the links", todo: true, under: todo.id)
        store.setBody(todo.id, "Goes out before noon.")
        await store.settle()
        store.setRepeat(todo.id, monday)
        await store.settle()
        return (store, thread, todo)
    }

    /// Fires the repeat as a device would at `at`, and the copy it landed for that occurrence.
    private func land(_ store: BudStore, at: Date, under thread: Bud) async throws -> (Bud, Date) {
        store.fireTriggers(now: at, device: "mac", calendar: utc)
        await store.settle()
        let occurrence = try XCTUnwrap(monday.latest(atOrBefore: at, calendar: utc))
        let copy = try XCTUnwrap(store.tree.planted(from: Tree.stampKey("Send the weekly issue", at: occurrence)))
        XCTAssertEqual(copy.parent, thread.id, "a copy lands where the to-do lives")
        return (copy, occurrence)
    }

    func testSettingARepeatKeepsACopyInTheWarehouseAndATriggerIntoTheTodosPlace() async throws {
        let (store, thread, todo) = try await repeating()
        XCTAssertEqual(store.repeatRule(of: todo.id), monday)
        let template = try XCTUnwrap(store.tree.templates().first { $0.text == "Send the weekly issue" })
        XCTAssertEqual(store.tree.children(of: template.id).map(\.text), ["Draft the intro", "Pick the links"])
        let trigger = try XCTUnwrap(store.repeatTrigger(of: todo.id))
        XCTAssertEqual(trigger.into, store.triggerPath(of: thread.id))
        XCTAssertNotNil(trigger.todo)
        XCTAssertEqual(store.tree.children(of: thread.id).filter { $0.text == "Send the weekly issue" }.count, 1, "the to-do is the first copy")
        XCTAssertNil(store.tree.bud(todo.id)?.from)

        await store.reloadTriggers()
        XCTAssertEqual(store.repeatRule(of: todo.id), monday, "the repeat is in the vault")

        let later = Trigger.Rule(every: .month, hour: 8, day: 15)
        store.setRepeat(todo.id, later)
        await store.settle()
        XCTAssertEqual(store.triggers.count, 1, "setting it again changes the one repeat")
        XCTAssertEqual(store.repeatRule(of: todo.id), later)
        XCTAssertEqual(store.tree.templates().filter { $0.text == "Send the weekly issue" }.count, 1)
    }

    func testARepeatingTodoLandsAFreshCopyWithTheTodosInsideOnItsDay() async throws {
        let (store, thread, todo) = try await repeating()
        store.toggle(store.tree.children(of: todo.id)[0].id)
        await store.settle()
        let (copy, occurrence) = try await land(store, at: store.now.addingTimeInterval(8 * 86_400), under: thread)
        XCTAssertEqual(copy.when, occurrence, "it lands on that day, at that time")
        XCTAssertEqual(copy.state, .open)
        XCTAssertEqual(copy.body, "Goes out before noon.")
        let inside = store.tree.children(of: copy.id)
        XCTAssertEqual(inside.map(\.text), ["Draft the intro", "Pick the links"])
        XCTAssertEqual(inside.map(\.state), [.open, .open], "fresh, whatever the first copy has done")
        XCTAssertEqual(store.repeatRule(of: copy.id), monday, "a copy shows the repeat too")
        XCTAssertTrue(copy.repeats, "the Projects view lists it with the repeating ones")
    }

    func testEditingACopyDoesNotChangeTheNextCopy() async throws {
        let (store, thread, todo) = try await repeating()
        let start = store.now.addingTimeInterval(8 * 86_400)
        let (first, _) = try await land(store, at: start, under: thread)
        let step = store.tree.children(of: first.id)[0]
        store.update(step.id, text: "Draft the intro twice", todo: true)
        store.add("Thank the sponsor", todo: true, under: first.id)
        store.setBody(first.id, "Late this week.")
        store.setBody(todo.id, "Changed on the first one.")
        await store.settle()
        let (next, _) = try await land(store, at: start.addingTimeInterval(7 * 86_400), under: thread)
        XCTAssertNotEqual(next.id, first.id)
        XCTAssertEqual(store.tree.children(of: next.id).map(\.text), ["Draft the intro", "Pick the links"])
        XCTAssertEqual(next.body, "Goes out before noon.")
    }

    func testClearingTheRepeatStopsItAndKeepsTheCopies() async throws {
        let (store, thread, todo) = try await repeating()
        let start = store.now.addingTimeInterval(8 * 86_400)
        let (copy, _) = try await land(store, at: start, under: thread)
        store.setRepeat(copy.id, nil)
        await store.settle()
        XCTAssertNil(store.repeatRule(of: todo.id))
        XCTAssertTrue(store.triggers.isEmpty)
        XCTAssertFalse(store.tree.templates().contains { $0.text == "Send the weekly issue" })
        XCTAssertNotNil(store.tree.bud(copy.id), "the copies stay")
        XCTAssertNotNil(store.tree.bud(todo.id))
        store.fireTriggers(now: start.addingTimeInterval(7 * 86_400), device: "mac", calendar: utc)
        await store.settle()
        XCTAssertEqual(store.tree.children(of: thread.id).filter { $0.text == "Send the weekly issue" }.count, 2, "nothing more lands")
    }
}
#endif
