import XCTest
@testable import BudKit

#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// Pictures of the to-do row in its states, the count unfolded one level, and a to-do open in
/// place. Runs only when `BUD_SNAPSHOT_DIR` is set.
@MainActor
final class TodoRowSnapshotTests: XCTestCase {
    func testRendersTheRowsAndAnOpenCard() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        let now = store.now
        let calendar = Calendar.current
        let todos = store.tree.walk(under: rootID).filter { $0.state == .open }
        let holder = try XCTUnwrap(todos.first { store.tree.todosInside($0.id).count >= 2 })
        let others = todos.filter { $0.id != holder.id && $0.parent != holder.id }
        XCTAssertGreaterThanOrEqual(others.count, 5)
        let timed = others[0], noted = others[1], dueToday = others[2], late = others[3], linked = others[4]

        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
        store.setWhen(timed.id, morning)
        store.setLength(timed.id, 90)
        store.setBody(noted.id, "Three issues are missing from the archive. Check the drafts first.")
        store.addTag(noted.id, "writing")
        store.addTag(noted.id, "admin")
        store.setDue(noted.id, calendar.date(byAdding: .day, value: 5, to: now))
        store.setDue(dueToday.id, now)
        store.setDue(late.id, calendar.date(byAdding: .day, value: -1, to: now))
        store.setBody(linked.id, "The draft lives at https://www.example.org/drafts/7")
        if let first = store.tree.todosInside(holder.id).first { store.toggle(first.id) }

        let ids = [holder.id, timed.id, noted.id, dueToday.id, late.id, linked.id]
        for name in ["rows", "open"] {
            let focus = TodoFocus()
            focus.toggleFold(TodoLine.id(holder.id, under: nil))
            if name == "open" { focus.toggleOpen(TodoLine(bud: try XCTUnwrap(store.tree.bud(noted.id)), depth: 0, under: nil, unfolded: false)) }
            for scheme in [ColorScheme.light, .dark] {
                let view = TodoList(store: store, focus: focus, ids: ids, mixesAreas: true)
                    .padding(24)
                    .frame(width: 760)
                    .background(Theme.canvas)
                let data = try png(stillImage(view, scheme: scheme, scale: 2))
                let file = folder.appendingPathComponent("todo-\(name)-\(scheme == .dark ? "dark" : "light").png")
                try data.write(to: file)
                XCTAssertGreaterThan(data.count, 5_000, "\(file.lastPathComponent) looks empty")
            }
        }
    }
    /// Linked items beside a plain link: each service's mark and id in place of the host.
    func testRendersLinkedItems() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        let todos = store.tree.walk(under: rootID).filter { $0.state == .open && store.tree.todosInside($0.id).isEmpty }
        XCTAssertGreaterThanOrEqual(todos.count, 5)
        let links = [
            "https://github.com/fieldnotes/press/pull/482",
            "https://github.com/fieldnotes/press/issues/17",
            "https://linear.app/fieldnotes/issue/ABC-123/fix-the-welcome-email",
            "https://app.clickup.com/t/86b1xq7rd",
            "https://www.example.org/drafts/7",
        ]
        let ids = zip(todos, links).map { bud, link in
            store.setLink(bud.id, URL(string: link))
            return bud.id
        }
        for scheme in [ColorScheme.light, .dark] {
            let view = TodoList(store: store, focus: TodoFocus(), ids: ids)
                .padding(24)
                .frame(width: 760)
                .background(Theme.canvas)
            let data = try png(stillImage(view, scheme: scheme, scale: 2))
            let file = folder.appendingPathComponent("todo-linked-\(scheme == .dark ? "dark" : "light").png")
            try data.write(to: file)
            XCTAssertGreaterThan(data.count, 5_000, "\(file.lastPathComponent) looks empty")
        }
    }

    /// The card's pickers drawn open, each on the raised panel a popover gives it, since a
    /// picture cannot draw a popover.
    func testRendersTheCardsPickers() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        let now = store.now
        let calendar = Calendar.current
        let afternoon = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: now)!
        try Catalog.sidebarWorld(store)
        let areas = SidebarItem.areas(in: store.tree)
        let counts = store.tree.tagCounts()
        let pickers: [(String, AnyView)] = [
            ("when", AnyView(TodoWhenPicker(when: now, length: nil, now: now) { _ in })),
            ("when-time", AnyView(TodoWhenPicker(when: afternoon, length: 60, now: now, timing: true) { _ in })),
            ("deadline", AnyView(TodoDeadlinePicker(due: calendar.date(byAdding: .day, value: 5, to: now), now: now) { _ in })),
            ("tags", AnyView(TodoTagsPicker(carried: Array(counts.prefix(2).map(\.tag)), counts: counts) { _ in })),
            ("tags-typed", AnyView(TodoTagsPicker(carried: [], counts: counts, query: "ad") { _ in })),
            ("area", AnyView(TodoAreaPicker(areas: areas, current: areas.first?.id) { _ in })),
            ("link", AnyView(TodoLinkPicker(link: URL(string: "https://www.example.org/drafts/7")) { _ in })),
        ]
        for (name, picker) in pickers {
            for scheme in [ColorScheme.light, .dark] {
                let view = picker
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                    .padding(24)
                    .background(Theme.canvas)
                let data = try png(stillImage(view, scheme: scheme, scale: 2))
                let file = folder.appendingPathComponent("todo-picker-\(name)-\(scheme == .dark ? "dark" : "light").png")
                try data.write(to: file)
                XCTAssertGreaterThan(data.count, 3_000, "\(file.lastPathComponent) looks empty")
            }
        }
    }
}
#endif
