import Foundation

/// The to-dos checked from a widget that the app has not taken yet, kept as a list of ids in
/// `checks.json` in the folder the app and the widgets share. A widget appends; the app reads
/// them, checks each through the store and clears the file.
public struct PendingChecks: Sendable {
    public static let fileName = "checks.json"

    public let file: URL

    public init(folder: URL) {
        file = folder.appendingPathComponent(Self.fileName)
    }

    /// The ids waiting, oldest first, each once. A missing or unreadable file holds none.
    public func read() -> [UUID] {
        Self.ids(in: file)
    }

    /// The ids in `file`, oldest first, each once.
    private static func ids(in file: URL) -> [UUID] {
        guard let data = try? Data(contentsOf: file),
              let ids = try? JSONDecoder().decode([UUID].self, from: data) else { return [] }
        var seen: Set<UUID> = []
        return ids.filter { seen.insert($0).inserted }
    }

    /// Adds `id` to the ids waiting; one already there stays once.
    public func append(_ id: UUID) throws {
        var ids = read()
        guard !ids.contains(id) else { return }
        ids.append(id)
        try JSONEncoder().encode(ids).write(to: file, options: .atomic)
    }

    /// Forgets every id waiting.
    public func clear() {
        try? FileManager.default.removeItem(at: file)
    }

    /// The ids waiting, and the file cleared. The file is first moved aside in one step, so a
    /// check a widget appends meanwhile lands in a fresh file for the next take. An append that
    /// read the old file just before the move writes its ids back with the new one; the app
    /// skips those the second time, as they are done by then.
    public func take() -> [UUID] {
        let taking = file.deletingLastPathComponent().appendingPathComponent("checks-taking-\(UUID().uuidString).json")
        guard (try? FileManager.default.moveItem(at: file, to: taking)) != nil else { return [] }
        defer { try? FileManager.default.removeItem(at: taking) }
        return Self.ids(in: taking)
    }

    /// Of the ids checked from a widget, each once as `read` and `take` give them, the ones the
    /// app checks: open to-dos still in the tree. One already done, a note, or one gone is
    /// skipped.
    public static func applicable(_ ids: [UUID], in tree: Tree) -> [UUID] {
        ids.filter { tree.bud($0)?.state == .open }
    }
}

/// The folder the iPhone app and its widgets share: the app group named for the app's bundle
/// id, which the widgets' own id extends.
public enum WidgetGroup {
    /// The widgets' bundle id is the app's with this after it.
    public static let extensionSuffix = ".widgets"

    /// The app group of the app or the widgets whose bundle id is `bundleID`.
    public static func identifier(forBundle bundleID: String) -> String {
        let app = bundleID.hasSuffix(extensionSuffix) ? String(bundleID.dropLast(extensionSuffix.count)) : bundleID
        return "group.\(app)"
    }

    /// The name of the notification a widget posts after a check, which the running app hears.
    public static func checksNotification(forBundle bundleID: String) -> String {
        "\(identifier(forBundle: bundleID)).checks"
    }

    #if canImport(Darwin)
    /// This process's shared folder, or nil when the group is not granted to it.
    public static func folder(bundleID: String? = Bundle.main.bundleIdentifier) -> URL? {
        guard let bundleID else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier(forBundle: bundleID))
    }

    /// Tells the app, when it runs, that a widget checked a to-do.
    public static func postChecks(bundleID: String? = Bundle.main.bundleIdentifier) {
        guard let bundleID else { return }
        let name = CFNotificationName(checksNotification(forBundle: bundleID) as CFString)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, nil, nil, true)
    }
    #endif
}
