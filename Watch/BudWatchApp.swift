import SwiftUI

/// Bud on the wrist: one screen that takes a line and sends it to the iPhone's Inbox.
@main
struct BudWatchApp: App {
    @StateObject private var session = WatchSession()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            CaptureFace(session: session)
                // A line whose transfer failed goes again when the app comes to the front.
                .onChange(of: phase) { _, now in
                    if now == .active { session.resend() }
                }
        }
    }
}
