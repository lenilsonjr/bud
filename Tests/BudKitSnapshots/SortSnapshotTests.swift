import XCTest
@testable import BudKit

#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// Pictures of arranging: an area's page with its Sort menu open, and the sidebar with the line
/// an area dragged between two others would land on. Runs only when `BUD_SNAPSHOT_DIR` is set.
@MainActor
final class SortSnapshotTests: XCTestCase {
    func testRendersTheSortMenuOpen() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        let area = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        for scheme in [ColorScheme.light, .dark] {
            let view = AreaPage(id: area.id, store: store, sortShown: true)
                .frame(width: 1100, height: 760)
                .background(Theme.canvas)
            let data = try png(stillImage(view, scheme: scheme, scale: 2))
            let file = folder.appendingPathComponent("area.sort-menu-mac-\(scheme == .dark ? "dark" : "light").png")
            try data.write(to: file)
            XCTAssertGreaterThan(data.count, 5_000, "\(file.lastPathComponent) looks empty")
        }
    }

    func testRendersTheDropLineBetweenTwoAreas() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        store.dayFace = true
        try Catalog.sidebarWorld(store)
        let areas = SidebarItem.areas(in: store.tree).map(\.id)
        XCTAssertGreaterThanOrEqual(areas.count, 2)
        for scheme in [ColorScheme.light, .dark] {
            let view = DaySidebar(store: store)
                .environment(\.stillDropLine, StillDropLine(row: areas[1], edge: .above))
                .frame(width: DaySidebar.width, height: 760)
            let data = try png(stillImage(view, scheme: scheme, scale: 2))
            let file = folder.appendingPathComponent("sidebar.drag-mac-\(scheme == .dark ? "dark" : "light").png")
            try data.write(to: file)
            XCTAssertGreaterThan(data.count, 5_000, "\(file.lastPathComponent) looks empty")
        }
    }
}
#endif
