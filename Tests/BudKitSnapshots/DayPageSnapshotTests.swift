import XCTest
@testable import BudKit

#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// Pictures of today's page: a blank morning with Left from, and the page in use with its list,
/// a to-do whose time has passed (drawn plain, never late), the journal and the day's calendar,
/// then the same page with Pull from open, and yesterday's and tomorrow's pages.
/// Runs only when `BUD_SNAPSHOT_DIR` is set.
@MainActor
final class DayPageSnapshotTests: XCTestCase {
    func testRendersABlankMorningAndAPageInUse() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        // The store keeps the choice on the still suite every picture shares: start closed, leave it closed.
        store.pullFromShown = false
        defer { store.pullFromShown = false }
        let calendar = store.calendar
        let today = store.today
        for bud in store.tree.buds where bud.when != nil { store.setWhen(bud.id, nil) }
        let todos = store.tree.walk(under: rootID).filter { $0.state == .open && store.tree.children(of: $0.id).isEmpty }
        XCTAssertGreaterThanOrEqual(todos.count, 6)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        store.setWhen(todos[0].id, yesterday)
        store.setWhen(todos[1].id, yesterday)
        XCTAssertTrue(store.todayPage.list.isEmpty)
        try render(store, folder: folder, name: "morning")

        store.planToday(todos[0].id)
        store.trash(todos[1].id)
        let hour = calendar.component(.hour, from: store.now)
        let passed = try XCTUnwrap(calendar.date(byAdding: .hour, value: max(hour - 2, 1), to: today))
        store.setWhen(todos[2].id, passed)
        store.setLength(todos[2].id, 60)
        store.setWhen(todos[3].id, today)
        store.setDue(todos[3].id, calendar.date(byAdding: .day, value: 3, to: today))
        store.setWhen(todos[4].id, today)
        store.toggle(todos[4].id)
        store.addToday("Choose the paper weight")
        store.addJournalLine("Slept well. Proofreading before lunch.")
        store.addJournalLine("Idea: a reader letters column every month.")
        let at = { (hour: Int) in calendar.date(byAdding: .hour, value: hour, to: today)! }
        store.sources = [SourceAccount(id: "cal", kind: .calendar, name: "Home calendar", items: [
            SourceItem(id: "standup", title: "Writers standup", date: at(10), end: at(11)),
            SourceItem(id: "sync", title: "Sponsor sync", date: at(16), end: at(17)),
        ], calendars: 1)]
        XCTAssertEqual(store.todayPage.list.count, 5)
        XCTAssertTrue(store.todayPage.leftFrom.isEmpty)
        try render(store, folder: folder, name: "in-use")

        let area = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.setBody(area.id, "Drafts live at https://example.com/drafts")
        store.setDue(todos[5].id, calendar.date(byAdding: .day, value: 2, to: today))
        store.pullFromShown = true
        XCTAssertFalse(store.pullFrom.groups.isEmpty)
        try render(store, folder: folder, name: "pull-from")
        // The iPhone's width: neither the calendar nor Pull from beside the list.
        try render(store, folder: folder, name: "compact", size: CGSize(width: 393, height: 852), compact: true)

        // Yesterday: only what was done that day, read only, with no add line and no Pull from.
        store.setWhen(todos[5].id, yesterday)
        store.toggle(todos[5].id)
        store.stepDay(by: -1)
        defer { store.showToday() }
        XCTAssertEqual(store.shownPage.list.map(\.id), [todos[5].id])
        XCTAssertNil(store.shownPage.addPrompt)
        try render(store, folder: folder, name: "yesterday")

        // Tomorrow: its to-dos, the line that adds one for it, and Pull from beside them.
        store.setWhen(todos[3].id, calendar.date(byAdding: .day, value: 1, to: today))
        store.stepDay(by: 2)
        XCTAssertEqual(store.shownPage.list.map(\.id), [todos[3].id])
        try render(store, folder: folder, name: "tomorrow", size: CGSize(width: 1440, height: 860))
    }

    private func render(
        _ store: BudStore, folder: URL, name: String, size: CGSize = CGSize(width: 1240, height: 860), compact: Bool = false
    ) throws {
        for scheme in [ColorScheme.light, .dark] {
            let view = DayPage(store: store)
                .environment(\.compact, compact)
                .frame(width: size.width, height: size.height)
                .background(Theme.canvas)
            let data = try png(stillImage(view, scheme: scheme, scale: 1))
            let file = folder.appendingPathComponent("day-\(name)-\(scheme == .dark ? "dark" : "light").png")
            try data.write(to: file)
            XCTAssertGreaterThan(data.count, 5_000, "\(file.lastPathComponent) looks empty")
        }
    }
}
#endif
