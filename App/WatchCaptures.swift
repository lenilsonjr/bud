#if os(iOS)
import Foundation
import UIKit
import WatchConnectivity
import BudKit

/// The iPhone's end of capture from the watch: each line the watch sends lands in the Inbox as
/// an open to-do with no `when`, once. Lines sent while the app was closed wait in the system's
/// queue and arrive once the session is active again. The ids taken go back to the watch in
/// the application context, so it marks a line even when it never heard its transfer finish.
@MainActor
final class WatchCaptures: NSObject {
    static let shared = WatchCaptures()

    private weak var store: BudStore?
    private let taken = TakenWatchLines()

    /// Starts taking the watch's lines into `store`. Nothing happens on a phone with no watch
    /// support. The session activates even with no watch paired or no watch app, since the
    /// system may still hand over lines queued before either went away.
    func listen(into store: BudStore) {
        self.store = store
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.delegate == nil else { return }
        session.delegate = self
        session.activate()
    }

    /// Adds a line once. Its id counts as taken only when the vault has it: a line the vault
    /// refuses stays untaken, and the watch sends it again. The bud carries the line's id, so a
    /// line that comes twice while its write is on the way finds it in the tree and lands once.
    fileprivate func receive(_ line: WatchLine) {
        guard let store else { return }
        if taken.contains(line.id) {
            tellWatch()
            return
        }
        guard store.tree.bud(line.id) == nil else { return }
        store.capture(line, announce: UIApplication.shared.applicationState == .active) { [weak self] in
            self?.taken.take(line.id)
            self?.tellWatch()
        }
    }

    /// Hands the watch the ids taken, when there is a watch with the app to hand them to.
    fileprivate func tellWatch() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            try session.updateApplicationContext(taken.context)
        } catch {
            NSLog("Bud: the watch was not told which lines came in: \(error)")
        }
    }
}

extension WatchCaptures: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error { NSLog("Bud: the watch session did not start: \(error)") }
        guard state == .activated else { return }
        Task { @MainActor in WatchCaptures.shared.tellWatch() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// A session switched away from one watch to another starts again, so the new watch's lines
    /// still come in.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in WatchCaptures.shared.tellWatch() }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let line = WatchLine(userInfo: userInfo) else { return }
        Task { @MainActor in WatchCaptures.shared.receive(line) }
    }
}
#endif
