import AppIntents
import BudKit
import SwiftUI
import WidgetKit

/// The iPhone's widgets: Today, the Inbox and Capture on the Home Screen, and Today and Capture
/// on the Lock Screen. Each wraps a face BudKit draws; this target only gives them their
/// configurations and timelines.
@main
struct BudWidgets: WidgetBundle {
    init() {
        WidgetFaces.registerFonts()
    }

    var body: some Widget {
        TodayWidget()
        InboxWidget()
        CaptureWidget()
        LockTodayWidget()
        LockCaptureWidget()
    }
}

/// BudKit's intents, the check among them, named so the system finds them in the widgets.
struct BudWidgetIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [BudKitIntents.self] }
}

extension WidgetSize {
    /// The face's size for a WidgetKit family; nil for one no widget here offers.
    init?(_ family: WidgetFamily) {
        switch family {
        case .systemSmall: self = .small
        case .systemMedium: self = .medium
        case .systemLarge: self = .large
        case .accessoryCircular: self = .circular
        case .accessoryRectangular: self = .rectangular
        case .accessoryInline: self = .inline
        default: return nil
        }
    }
}
