import BudKit
import SwiftUI
import WidgetKit

/// Today on the Lock Screen: the number in a ring, the title with the first two titles, or one
/// line. Each opens Today.
struct LockTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lock-today", provider: SnapshotProvider()) { entry in
            LockTodayView(entry: entry)
        }
        .configurationDisplayName("Today")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct LockTodayView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        LockTodayFace(snapshot: entry.snapshot, size: WidgetSize(family) ?? .rectangular, date: entry.date)
            .widgetURL(DeepLink.today.url)
            .containerBackground(for: .widget) {
                if family == .accessoryCircular { AccessoryWidgetBackground() }
            }
    }
}

/// Capture on the Lock Screen: the plus in a circle.
struct LockCaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lock-capture", provider: StillProvider()) { _ in
            CaptureWidgetFace(size: .circular)
                .widgetURL(DeepLink.inboxAdd.url)
                .containerBackground(for: .widget) { AccessoryWidgetBackground() }
        }
        .configurationDisplayName("Capture")
        .supportedFamilies([.accessoryCircular])
    }
}
