import XCTest
@testable import BudKit

#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// The Inbox page at the iPhone's width, light and dark, as `Catalog.inbox` fills it: the Mac
/// cannot draw the iPhone's pushed page, so the page alone stands in for it beside the
/// catalog's. Runs only when `BUD_SNAPSHOT_DIR` is set.
@MainActor
final class InboxPageSnapshotTests: XCTestCase {
    func testRendersTheInboxAtThePhonesWidth() throws {
        let folder = try pictureFolder()
        let store = stillStore()
        try Catalog.inbox(store)
        let size = Catalog.Window.phone.size
        for scheme in [ColorScheme.light, .dark] {
            let view = InboxDayPage(store: store)
                .environment(\.compact, true)
                .frame(width: size.width, height: size.height)
                .background(Theme.canvas)
            let data = try png(stillImage(view, scheme: scheme, scale: 1))
            let file = folder.appendingPathComponent("day.inbox-phone-\(scheme == .dark ? "dark" : "light").png")
            try data.write(to: file)
            XCTAssertGreaterThan(data.count, 5_000, "\(file.lastPathComponent) looks empty")
        }
    }
}
#endif
