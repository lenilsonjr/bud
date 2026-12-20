import XCTest
@testable import BudKit

#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// Pictures of a project's page, on the seed world. Runs only when `BUD_SNAPSHOT_DIR` is set.
@MainActor
final class ProjectsSnapshotTests: XCTestCase {
    func testRendersAProjectPage() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        let newsletter = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        store.setEmoji(newsletter.id, "🚀")
        let project = try XCTUnwrap(store.tree.projects(on: store.now).first { $0.project.parent != rootID }?.project)
        // A to-do from elsewhere, linked inside, so the page shows one.
        if let other = store.tree.walk(under: rootID).first(where: {
            $0.state == .open && $0.id != project.id && $0.parent != project.id && !store.tree.ancestors(of: $0.id).contains(project.id)
                && !store.tree.ancestors(of: project.id).contains($0.id)
        }) {
            var linked = store.tree
            if linked.linkTodo(project.id, to: other.id), let body = linked.bud(project.id)?.body {
                store.setBody(project.id, "Settle these before the first issue.\n" + body)
            }
        }
        store.setDue(project.id, Calendar.current.date(byAdding: .day, value: 5, to: store.now))
        store.dayFace = true
        store.show(.today)
        store.openProject(project.id)
        for scheme in [ColorScheme.light, .dark] {
            let view = BudRootView(store: store, flags: sidebarFlags()).frame(width: 1280, height: 800)
            let data = try png(stillImage(view, scheme: scheme, scale: 2))
            let file = folder.appendingPathComponent("project-page-\(scheme == .dark ? "dark" : "light").png")
            try data.write(to: file)
            XCTAssertGreaterThan(data.count, 10_000, "\(file.lastPathComponent) looks empty")
        }
    }
}
#endif
