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

    /// The store with a to-do holding two, set to repeat every Monday, and its repeat.
    private func repeating() async throws -> (BudStore, Bud, Bud, Trigger) {
        let store = BudStore(vault: MemoryVault(tree: Tree.seedAsMade()))
        await store.reload()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let todo = try XCTUnwrap(store.add("Send the weekly issue", todo: true, under: thread.id))
        store.add("Draft the intro", todo: true, under: todo.id)
        store.add("Pick the links", todo: true, under: todo.id)
        store.setBody(todo.id, "Goes out before noon.")
        await store.settle()
        store.setRepeat(todo.id, monday)
        await store.settle()
        return (store, thread, todo, try XCTUnwrap(store.repeatTrigger(of: todo.id)))
    }

    /// Fires the repeat as a device would at `at`, and the copy it landed for that occurrence.
    private func land(_ store: BudStore, _ trigger: Trigger, at: Date, under thread: Bud) async throws -> (Bud, Date) {
        store.fireTriggers(now: at, device: BudStore.deviceID, calendar: utc)
        await store.settle()
        let occurrence = try XCTUnwrap(monday.latest(atOrBefore: at, calendar: utc))
        let copy = try XCTUnwrap(store.tree.planted(from: trigger.stampKey(at: occurrence)))
        XCTAssertEqual(copy.parent, thread.id, "a copy lands where the to-do lives")
        return (copy, occurrence)
    }

    func testSettingARepeatKeepsACopyInTheWarehouseAndATriggerHeldHere() async throws {
        let (store, thread, todo, trigger) = try await repeating()
        XCTAssertEqual(store.repeatRule(of: todo.id), monday)
        XCTAssertEqual(trigger.todo, todo.id.uuidString)
        XCTAssertEqual(trigger.holder, BudStore.deviceID, "only this device fires the first one")
        XCTAssertEqual(trigger.into, store.triggerPath(of: thread.id))
        let template = try XCTUnwrap(store.tree.planted(from: trigger.templateKey))
        XCTAssertEqual(template.parent, warehouseID)
        XCTAssertEqual(store.tree.children(of: template.id).map(\.text), ["Draft the intro", "Pick the links"])
        XCTAssertEqual(store.tree.children(of: thread.id).filter { $0.text == "Send the weekly issue" }.count, 1, "the to-do is the first copy")
        XCTAssertTrue(try XCTUnwrap(store.tree.projects(on: store.today, calendar: store.calendar, repeating: store.repeatIndex.todos).first { $0.project.id == todo.id }).repeats, "and lists with the repeating ones")

        await store.reloadTriggers()
        XCTAssertEqual(store.repeatRule(of: todo.id), monday, "the repeat is in the vault")

        let later = Trigger.Rule(every: .month, hour: 8, day: 15)
        store.setRepeat(todo.id, later)
        await store.settle()
        XCTAssertEqual(store.triggers.map(\.id), [trigger.id], "changing it changes the one repeat")
        XCTAssertEqual(store.repeatRule(of: todo.id), later)
        XCTAssertEqual(store.tree.planted(from: trigger.templateKey)?.id, template.id, "and keeps its copy")

        var paused = try XCTUnwrap(store.triggers.first)
        paused.enabled = false
        store.save(paused)
        XCTAssertNil(store.repeatRule(of: todo.id), "a paused repeat shows none")
    }

    func testARepeatingTodoLandsAFreshCopyWithTheTodosInsideOnItsDay() async throws {
        let (store, thread, todo, trigger) = try await repeating()
        store.toggle(store.tree.children(of: todo.id)[0].id)
        await store.settle()
        let (copy, occurrence) = try await land(store, trigger, at: store.now.addingTimeInterval(8 * 86_400), under: thread)
        XCTAssertEqual(copy.when, occurrence, "it lands on that day, at that time")
        XCTAssertEqual(copy.state, .open)
        XCTAssertEqual(copy.body, "Goes out before noon.")
        let inside = store.tree.children(of: copy.id)
        XCTAssertEqual(inside.map(\.text), ["Draft the intro", "Pick the links"])
        XCTAssertEqual(inside.map(\.state), [.open, .open], "fresh, whatever the first copy has done")
        XCTAssertEqual(store.repeatRule(of: copy.id), monday, "a copy shows the repeat too")
        XCTAssertTrue(copy.repeats)
    }

    func testACopyLandsWhereTheTodoLivesNow() async throws {
        let (store, _, todo, trigger) = try await repeating()
        let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" }.map(AreaRow.init))
        XCTAssertTrue(store.move(todo.id, under: roadmap.id))
        store.update(todo.id, text: "Send the issue", todo: true)
        await store.settle()
        XCTAssertEqual(store.repeatRule(of: todo.id), monday, "a rename or a move keeps the repeat")
        let roadmapBud = try XCTUnwrap(store.tree.bud(roadmap.id))
        _ = try await land(store, trigger, at: store.now.addingTimeInterval(8 * 86_400), under: roadmapBud)
    }

    func testEditingACopyDoesNotChangeTheNextCopy() async throws {
        let (store, thread, todo, trigger) = try await repeating()
        let start = store.now.addingTimeInterval(8 * 86_400)
        let (first, _) = try await land(store, trigger, at: start, under: thread)
        let step = store.tree.children(of: first.id)[0]
        store.update(step.id, text: "Draft the intro twice", todo: true)
        store.add("Thank the sponsor", todo: true, under: first.id)
        store.setBody(first.id, "Late this week.")
        store.setBody(todo.id, "Changed on the first one.")
        await store.settle()
        let (next, _) = try await land(store, trigger, at: start.addingTimeInterval(7 * 86_400), under: thread)
        XCTAssertNotEqual(next.id, first.id)
        XCTAssertEqual(store.tree.children(of: next.id).map(\.text), ["Draft the intro", "Pick the links"])
        XCTAssertEqual(next.body, "Goes out before noon.")
    }

    func testALibraryTemplateOfTheSameNameIsNeverTheRepeats() async throws {
        let (store, thread, _, trigger) = try await repeating()
        let library = try XCTUnwrap(store.add("Send the weekly issue", todo: true, under: thread.id))
        XCTAssertTrue(store.keepAsTemplate(library.id))
        await store.settle()
        let stamped = try XCTUnwrap(store.stamp(library.id, into: thread.id, at: store.now))
        XCTAssertNil(store.repeatRule(of: stamped.id), "a Library copy does not show the repeat")
        store.deleteTrigger(trigger.id)
        await store.settle()
        XCTAssertNil(store.tree.planted(from: trigger.templateKey), "deleting the repeat takes its own copy")
        XCTAssertEqual(store.tree.bud(library.id)?.parent, warehouseID, "and leaves the Library template")
    }

    func testClearingTheRepeatStopsItKeepsTheCopiesAndUndoes() async throws {
        let (store, thread, todo, trigger) = try await repeating()
        let start = store.now.addingTimeInterval(8 * 86_400)
        let (copy, _) = try await land(store, trigger, at: start, under: thread)
        store.setRepeat(copy.id, nil)
        await store.settle()
        XCTAssertNil(store.repeatRule(of: todo.id))
        XCTAssertTrue(store.triggers.isEmpty)
        XCTAssertNil(store.tree.planted(from: trigger.templateKey), "its Warehouse copy goes to the Trash")
        XCTAssertEqual(store.toasts.current?.action.message, "Stopped repeating Send the weekly issue")
        XCTAssertNotNil(store.tree.bud(copy.id), "the copies stay")
        XCTAssertNotNil(store.tree.bud(todo.id))
        store.fireTriggers(now: start.addingTimeInterval(7 * 86_400), device: BudStore.deviceID, calendar: utc)
        await store.settle()
        XCTAssertEqual(store.tree.children(of: thread.id).filter { $0.text == "Send the weekly issue" }.count, 2, "nothing more lands")

        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        XCTAssertEqual(store.repeatRule(of: todo.id), monday, "undo puts the repeat back")
        XCTAssertNotNil(store.tree.planted(from: trigger.templateKey))
    }
}
#endif
