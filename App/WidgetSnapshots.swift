#if os(iOS)
import AppIntents
import BudKit
import Combine
import Foundation
import UIKit
import WidgetKit

/// The iPhone app's side of the widgets: it writes what they show into the folder it shares
/// with them after every change to the tree, one write a second at most, and checks the to-dos
/// checked from a widget, at launch once the tree is read, when the app comes to the front, and
/// at once while it runs, when a widget says so.
@MainActor
enum WidgetSnapshots {
    private static weak var store: BudStore?
    private static var folder: URL?
    private static var watching: Set<AnyCancellable> = []

    /// Starts following `store`. Without the shared folder, as in a build with no app group,
    /// the widgets stay empty and nothing here runs.
    static func follow(_ store: BudStore) {
        guard self.store == nil, let folder = WidgetGroup.folder() else { return }
        self.store = store
        self.folder = folder
        store.$tree
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { write($0) }
            .store(in: &watching)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { _ in Task { @MainActor in takeChecks() } }
            .store(in: &watching)
        listenForChecks()
        // A check waits for the tree the vault holds, or a to-do not read yet would be skipped.
        Task {
            await store.started()
            takeChecks()
        }
    }

    /// Writes the snapshot of `tree` off the main thread and has the widgets draw it again.
    private static func write(_ tree: Tree) {
        guard let folder else { return }
        Task.detached(priority: .utility) {
            do {
                try WidgetSnapshot.make(from: tree, on: Date()).write(to: folder)
            } catch {
                NSLog("Bud: the widgets' snapshot could not be written: \(error)")
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Checks every to-do a widget checked that is still open, then clears the file and writes
    /// a fresh snapshot. One done already or gone is skipped.
    static func takeChecks() {
        guard let store, let folder else { return }
        let ids = PendingChecks(folder: folder).take()
        guard !ids.isEmpty else { return }
        for id in PendingChecks.applicable(ids, in: store.tree) { store.toggle(id) }
        write(store.tree)
    }

    /// Hears the note a widget posts after a check, for as long as the app runs.
    private static func listenForChecks() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let name = WidgetGroup.checksNotification(forBundle: bundleID) as CFString
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), nil,
            { _, _, _, _, _ in Task { @MainActor in WidgetSnapshots.takeChecks() } },
            name, nil, .deliverImmediately)
    }
}

/// The intents BudKit carries, the widgets' check among them, named so the system finds them in
/// the app as well.
struct BudAppIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [BudKitIntents.self] }
}
#endif
