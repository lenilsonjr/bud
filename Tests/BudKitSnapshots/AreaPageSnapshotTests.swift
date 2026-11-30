import XCTest
@testable import BudKit

#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// A picture of an area open as a list: its to-dos above, then its folders, projects,
/// documents, a repository and files. Runs only when `BUD_SNAPSHOT_DIR` is set.
@MainActor
final class AreaPageSnapshotTests: XCTestCase {
    func testRendersAnAreaAsAList() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        let now = store.now
        let area = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        store.add("Order the sticker proofs", todo: true, under: area.id)
        let listing = ListingRecord(
            files: [
                FileRecord(path: "Launch the newsletter/Masthead.pdf", name: "Masthead.pdf", fileExtension: "pdf", size: 120_000,
                           modified: now.addingTimeInterval(-20 * 86_400)),
                FileRecord(path: "Launch the newsletter/Cover.png", name: "Cover.png", fileExtension: "png", size: 80_000,
                           modified: now.addingTimeInterval(-3 * 86_400)),
            ],
            repositories: [RepositoryRecord(path: "Launch the newsletter/site", name: "site", branch: "main", modified: now)])
        for scheme in [ColorScheme.light, .dark] {
            let view = AreaPage(id: area.id, store: store, contents: FolderContents(listing: listing))
                .frame(width: 1100, height: 760)
                .background(Theme.canvas)
            let data = try png(stillImage(view, scheme: scheme, scale: 2))
            let file = folder.appendingPathComponent("area-list-\(scheme == .dark ? "dark" : "light").png")
            try data.write(to: file)
            XCTAssertGreaterThan(data.count, 5_000, "\(file.lastPathComponent) looks empty")
        }
    }
}
#endif
