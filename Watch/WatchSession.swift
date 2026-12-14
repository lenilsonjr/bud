import Foundation
import WatchConnectivity

/// The watch's end of capture: sends each line to the iPhone through the transfer queue, which
/// holds it until the iPhone takes it even when the Bud app there is closed, and keeps the lines
/// sent, marked once taken, in the watch's own defaults.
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
    /// transfer that failed. Called when the app comes to the front.
    func resend() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        let queued = Set(
            WCSession.default.outstandingUserInfoTransfers.compactMap { WatchLine(userInfo: $0.userInfo)?.id }
        )
        sent.untaken.filter { !queued.contains($0.id) }.forEach(transfer)
        needsPhoneApp = !WCSession.default.isCompanionAppInstalled
    }

    private func transfer(_ line: WatchLine) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        needsPhoneApp = session.activationState == .activated && !session.isCompanionAppInstalled
        session.transferUserInfo(line.userInfo)
    }

    fileprivate func finished(_ id: UUID, error: Error?) {
        if let error {
            NSLog("Bud: a line did not reach the iPhone: \(error)")
            return
        }
        sent.taken(id)
        sent.save(to: defaults)
    }

    fileprivate func activated() {
        resend()
    }
}

extension WatchSession: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        Task { @MainActor in self.activated() }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        guard let id = WatchLine(userInfo: userInfoTransfer.userInfo)?.id else { return }
        Task { @MainActor in self.finished(id, error: error) }
    }

    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        Task { @MainActor in self.needsPhoneApp = !WCSession.default.isCompanionAppInstalled }
    }
}
