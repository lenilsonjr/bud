import BudKit
import Foundation
import WidgetKit

/// One moment of a list widget: the snapshot the app wrote, with the checks made from a widget
/// since drawn done, read at the entry's date.
struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

/// Reads the app's snapshot from the shared folder: one entry now and one at the next midnight,
/// so Today turns over without the app. A missing or unreadable file is the empty widget.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .empty(on: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: Self.current(at: Date())))
    }

    func getTimeline(in context: Context, completion: @escaping (WidgetKit.Timeline<SnapshotEntry>) -> Void) {
        let now = Date()
        let snapshot = Self.current(at: now)
        let midnight = WidgetSnapshot.nextMidnight(after: now)
        let entries = [SnapshotEntry(date: now, snapshot: snapshot), SnapshotEntry(date: midnight, snapshot: snapshot)]
        completion(WidgetKit.Timeline(entries: entries, policy: .after(midnight)))
    }

    /// What the app last wrote, with the checks it has not taken yet drawn done.
    static func current(at now: Date) -> WidgetSnapshot {
        guard let folder = WidgetGroup.folder(), let written = WidgetSnapshot.read(from: folder) else {
            return .empty(on: now)
        }
        return written.checking(Set(PendingChecks(folder: folder).read()))
    }
}

/// A widget that only links into the app: one entry, never changing.
struct StillProvider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date: Date
    }

    func placeholder(in context: Context) -> Entry { Entry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (WidgetKit.Timeline<Entry>) -> Void) {
        completion(WidgetKit.Timeline(entries: [Entry(date: Date())], policy: .never))
    }
}
