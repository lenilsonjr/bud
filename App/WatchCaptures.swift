#if os(iOS)
import Foundation
import UIKit
import WatchConnectivity
import BudKit

/// The iPhone's end of capture from the watch: each line the watch sends lands in the Inbox as
/// an open to-do with no `when`, once. Lines sent while the app was closed wait in the system's
/// queue and arrive once the session is active again.
@MainActor
final class WatchCaptures: NSObject {
    static let shared = WatchCaptures()

    private weak var store: BudStore?
    private let taken = TakenWatchLines()

    /// Starts taking the watch's lines into `store`. Nothing happens on a phone with no watch
    /// support; a phone with no watch paired or no watch app still listens, since the system
    /// may hand over lines queued before either went away.
    func listen(into store: BudStore) {
        self.store = store
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.delegate == nil else { return }
        session.delegate = self
        session.activate()
    }

    fileprivate func receive(_ line: WatchLine) {
        guard let store, taken.take(line.id) else { return }
        store.capture(line, announce: UIApplication.shared.applicationState == .active)
    }
}

extension WatchCaptures: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error { NSLog("Bud: the watch session did not start: \(error)") }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// A session switched away from one watch to another starts again, so the new watch's lines
    /// still come in.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let line = WatchLine(userInfo: userInfo) else { return }
        Task { @MainActor in WatchCaptures.shared.receive(line) }
    }
}
#endif
