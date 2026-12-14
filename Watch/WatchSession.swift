import Foundation
import WatchConnectivity

/// The watch's end of capture: sends each line to the iPhone through the transfer queue, which
/// holds it until the iPhone takes it even when the Bud app there is closed, and keeps the lines
/// sent, marked once taken, in the watch's own defaults. A line is marked when its transfer
/// finishes, or when the iPhone's application context names it among the lines it took.
@MainActor
final class WatchSession: NSObject, ObservableObject {
    @Published private(set) var sent: SentWatchLines
    /// Whether the iPhone has no Bud app to take the lines yet. They still queue.
    @Published private(set) var needsPhoneApp = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sent = SentWatchLines.load(from: defaults)
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Sends a line and lists it on top, untaken. A blank line sends nothing.
    func send(_ text: String) {
        guard let line = WatchLine(text: text) else { return }
        sent.sent(line)
        sent.save(to: defaults)
        transfer(line)
    }

    /// Sends again every line the iPhone has not taken and the queue no longer holds, as after a
    /// transfer that failed. Called once the session is up and when the app comes to the front.
    func resend() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let session = WCSession.default
        markTaken(TakenWatchLines.ids(in: session.receivedApplicationContext))
        let queued = Set(session.outstandingUserInfoTransfers.compactMap { WatchLine(userInfo: $0.userInfo)?.id })
        sent.untaken.filter { !queued.contains($0.id) }.forEach(transfer)
        refreshNeedsPhoneApp()
    }

    private func transfer(_ line: WatchLine) {
        guard WCSession.isSupported() else { return }
        WCSession.default.transferUserInfo(line.userInfo)
        refreshNeedsPhoneApp()
    }

    /// The one rule for the note under the field: the session is up and says the iPhone has no
    /// Bud app. Before the session is up nothing is known, so the note stays away.
    fileprivate func refreshNeedsPhoneApp() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        needsPhoneApp = session.activationState == .activated && !session.isCompanionAppInstalled
    }

    fileprivate func finished(_ id: UUID, error: Error?) {
        if let error {
            NSLog("Bud: a line did not reach the iPhone: \(error)")
            return
        }
        markTaken([id])
    }

    fileprivate func markTaken(_ ids: Set<UUID>) {
        guard sent.taken(ids) else { return }
        sent.save(to: defaults)
    }
}

extension WatchSession: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.refreshNeedsPhoneApp()
            if state == .activated { self.resend() }
        }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let id = WatchLine(userInfo: userInfoTransfer.userInfo)?.id else { return }
        Task { @MainActor in self.finished(id, error: error) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let ids = TakenWatchLines.ids(in: applicationContext)
        Task { @MainActor in self.markTaken(ids) }
    }

    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        Task { @MainActor in self.refreshNeedsPhoneApp() }
    }
}
