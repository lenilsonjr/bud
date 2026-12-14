#if canImport(AppIntents) && canImport(WidgetKit) && os(iOS)
import AppIntents
import Foundation
import WidgetKit

/// Checks a to-do from a widget's box. The check waits in the shared folder for the app, which
/// takes it when it next runs or at once when it is running; the widgets draw it done at once.
/// Built into the app and the widgets alike, through BudKit.
public struct CheckTodo: AppIntent {
    public static let title: LocalizedStringResource = "Check a to-do"
    public static let isDiscoverable = false

    @Parameter(title: "To-do")
    public var id: String

    public init() {}

    public init(id: UUID) {
        self.id = id.uuidString
    }

    public func perform() async throws -> some IntentResult {
        guard let todo = UUID(uuidString: id), let folder = WidgetGroup.folder() else { return .result() }
        try? PendingChecks(folder: folder).append(todo)
        WidgetGroup.postChecks()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// BudKit's intents, which the app and the widgets each name so the system finds them.
public struct BudKitIntents: AppIntentsPackage {}
#endif
