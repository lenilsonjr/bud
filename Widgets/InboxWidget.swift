import BudKit
import SwiftUI
import WidgetKit

/// The Inbox on the Home Screen, drawn as Today is.
struct InboxWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "inbox", provider: SnapshotProvider()) { entry in
            ListWidgetView(list: .inbox, entry: entry)
        }
        .configurationDisplayName("Inbox")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
