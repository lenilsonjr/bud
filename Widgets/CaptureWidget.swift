import BudKit
import SwiftUI
import WidgetKit

/// One button that opens the Inbox with its add line taking the keyboard.
struct CaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "capture", provider: StillProvider()) { _ in
            CaptureWidgetFace(size: .small)
                .widgetURL(DeepLink.inboxAdd.url)
                .budCaptureBackground()
        }
        .configurationDisplayName("Capture")
        .supportedFamilies([.systemSmall])
    }
}
