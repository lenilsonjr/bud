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
}
#endif
