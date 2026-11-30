import XCTest
@testable import BudKit

#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// The devices start once with the window, whichever face it shows: the day face has no bar to
/// start them, and the classic views' bar no longer does.
@MainActor
final class DayFaceSyncTests: XCTestCase {
    func testTheDayFaceStartsSync() throws {
        XCTAssertEqual(try starts(sidebarFlags()), 1)
    }

    func testTheClassicViewsStartSyncOnce() throws {
        XCTAssertEqual(try starts(classicFlags()), 1)
    }

    /// How many times the devices started once a window of the root view settled.
    private func starts(_ flags: Flags) throws -> Int {
        let devices = stillDevices()
        let store = stillStore(devices: devices)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: BudRootView(store: store, flags: flags))
        defer { window.close() }
        let deadline = Date(timeIntervalSinceNow: 3)
        while devices.starts == 0, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        return devices.starts
    }
}
#endif
