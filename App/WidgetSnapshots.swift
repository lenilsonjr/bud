#if os(iOS)
import AppIntents
import BudKit
import Combine
import Foundation
import UIKit
import WidgetKit

/// The iPhone app's side of the widgets: it writes what they show into the folder it shares
/// with them when the tree changes, one write a second at most and none when nothing they show
/// changed, and checks the to-dos checked from a widget: once the tree is read at launch, when
/// the app comes to the front, and at once while it runs, when a widget says so.
@MainActor
enum WidgetSnapshots {
    private static weak var store: BudStore?
    private static var folder: URL?
    private static var watching: Set<AnyCancellable> = []
    /// Whether the followed store has read its tree, so a check finds its to-do.
    private static var ready = false
    /// The snapshot last written, so an unchanged one spends none of the widgets' reloads.
    private static var written: WidgetSnapshot?
    /// Whether the note a widget posts after a check is heard: once for the process, whatever
    /// store is followed.
    private static var listening = false

    /// Starts following `store`, and stops following the one before it. Without the shared
    /// folder, as in a build with no app group, the widgets stay empty and nothing here runs.
    static func follow(_ store: BudStore) {
        guard store !== self.store, let folder = WidgetGroup.folder() else { return }
        watching.removeAll()
        self.store = store
        self.folder = folder
        ready = false
        written = WidgetSnapshot.read(from: folder)
        store.$tree
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { write($0) }
            .store(in: &watching)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { _ in Task { @MainActor in takeChecks() } }
            .store(in: &watching)
        listenForChecks()
        Task {
            await store.started()
            guard store === self.store else { return }
            ready = true
            takeChecks()
        }
    }

    /// Makes the snapshot of `tree` off the main thread, on the store's clock and calendar, and
    /// writes it and has the widgets draw it again only when it changed.
    private static func write(_ tree: Tree) {
        guard let store else { return }
        let now = store.now, calendar = store.calendar
        Task.detached(priority: .utility) {
            let snapshot = WidgetSnapshot.make(from: tree, on: now, calendar: calendar)
            await publish(snapshot)
        }
    }

    private static func publish(_ snapshot: WidgetSnapshot) {
        guard let folder, snapshot != written else { return }
        do {
            try snapshot.write(to: folder)
            written = snapshot
        } catch {
            NSLog("Bud: the widgets' snapshot could not be written: \(error)")
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Checks every to-do a widget checked that is still open, once the tree is read; before
    /// that the checks stay in their file. The tree's change writes the fresh snapshot. One done
    /// already or gone is skipped.
    static func takeChecks() {
        guard ready, let store, let folder else { return }
        let ids = PendingChecks(folder: folder).take()
        for id in PendingChecks.applicable(ids, in: store.tree) { store.toggle(id) }
    }

    /// Hears the note a widget posts after a check, for as long as the app runs.
    private static func listenForChecks() {
        guard !listening, let bundleID = Bundle.main.bundleIdentifier else { return }
        listening = true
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
