import XCTest
@testable import BudKit

#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// A picture of an area open as a gallery: a folder with its counts, a project with its to-dos,
/// a document's first lines, and files with their thumbnails, or their icon and kind where there
/// is none. Runs only when `BUD_SNAPSHOT_DIR` is set.
@MainActor
final class GallerySnapshotTests: XCTestCase {
    func testRendersAnAreaAsAGallery() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        let now = store.now
        let area = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        store.addFolder("Back issues", under: area.id)
        if let issues = store.tree.children(of: area.id).first(where: { $0.text == "Back issues" }) {
            store.add("Tag the first issue", todo: true, under: issues.id)
            store.add("Fix the broken links", todo: true, under: issues.id)
        }
        if let guide = store.add("Style guide", todo: false, under: area.id) {
            store.setBody(guide.id, "Short sentences. One idea each.\nName the reader, not the product.\nSign off with a question.")
        }
        let listing = ListingRecord(
            files: [
                FileRecord(path: "Launch the newsletter/Masthead.pdf", name: "Masthead.pdf", fileExtension: "pdf", size: 120_000,
                           modified: now.addingTimeInterval(-20 * 86_400)),
                FileRecord(path: "Launch the newsletter/Subscribers.zip", name: "Subscribers.zip", fileExtension: "zip", size: 80_000,
                           modified: now.addingTimeInterval(-3 * 86_400)),
            ],
            repositories: [RepositoryRecord(path: "Launch the newsletter/site", name: "site", branch: "main", modified: now)])
        let suite = "bud.tests.gallery.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let views = ListingViews(defaults: defaults)
        views.set(.gallery, at: store.listingPath(area.id))
        for scheme in [ColorScheme.light, .dark] {
            let view = AreaPage(id: area.id, store: store, contents: FolderContents(listing: listing), views: views)
                .frame(width: 1100, height: 900)
                .background(Theme.canvas)
            let data = try png(stillImage(view, scheme: scheme, scale: 2))
            let file = folder.appendingPathComponent("area-gallery-\(scheme == .dark ? "dark" : "light").png")
            try data.write(to: file)
            XCTAssertGreaterThan(data.count, 5_000, "\(file.lastPathComponent) looks empty")
        }
    }
}
#endif
