import BudKit
import SwiftUI
import WidgetKit

/// Today's list on the Home Screen: the number and the first titles when small, rows with their
/// boxes when medium or large.
struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: SnapshotProvider()) { entry in
            ListWidgetView(list: .today, entry: entry)
        }
        .configurationDisplayName("Today")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// A list widget's face at the family it is shown at. A tap off the rows opens the list.
struct ListWidgetView: View {
    let list: WidgetList
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        ListWidgetFace(list, snapshot: entry.snapshot, size: WidgetSize(family) ?? .medium, date: entry.date)
            .widgetURL(list.link.url)
            .budWidgetBackground()
    }
}
