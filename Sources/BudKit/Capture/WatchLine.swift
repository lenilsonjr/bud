import Foundation

// Foundation only: the watch app compiles this file into its own target, so the watch and the
// iPhone read and write one format.

/// One line said or typed on the watch, on its way to the iPhone's Inbox: its id, which keeps a
/// line from landing twice, the text, and the instant it was made.
public struct WatchLine: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let text: String
    public let at: Date

    /// The word a watch capture carries in the vault, as "iphone" or "mac" do.
    public static let source = "watch"

    /// A line with its text trimmed; nil for a blank one, which is never sent.
    public init?(id: UUID = UUID(), text: String, at: Date = Date()) {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        self.id = id
        self.text = line
        self.at = at
    }

    /// What goes through the watch's transfer queue: strings only, the instant in ISO 8601.
    public var userInfo: [String: Any] {
        ["id": id.uuidString, "text": text, "at": Self.instant.string(from: at)]
    }

    /// A line read back from a transfer; nil when a key is missing or malformed, or the text is
    /// blank.
    public init?(userInfo: [String: Any]) {
        guard let id = (userInfo["id"] as? String).flatMap(UUID.init(uuidString:)),
              let text = userInfo["text"] as? String,
              let at = (userInfo["at"] as? String).flatMap(Self.instant.date(from:))
        else { return nil }
        self.init(id: id, text: text, at: at)
    }

    /// Whole seconds in UTC, as the transfer carries them. One for every line: a resend reads
    /// back every transfer still queued.
    private static let instant = ISO8601DateFormatter()
}

/// The ids of the lines the iPhone has taken, the newest last, so a line the watch sends again is
/// not added twice. Keeps the last `limit`; older ones fall off. Kept in UserDefaults across
/// launches.
public struct TakenWatchLines {
    public static let limit = 50
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "bud.watch.taken") {
        self.defaults = defaults
        self.key = key
    }

    /// The ids kept, oldest first.
    public var ids: [UUID] {
        (defaults.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:))
    }

    /// Whether `id` was taken before.
    public func contains(_ id: UUID) -> Bool { ids.contains(id) }

    /// The context the iPhone hands the watch: the ids it took, so a line whose transfer the
    /// watch never heard back about still gets its mark and is not sent again.
    public var context: [String: Any] { Self.context(ids) }

    public static func context(_ ids: [UUID]) -> [String: Any] { ["taken": ids.map(\.uuidString)] }

    /// The ids a context names; none when it names none or cannot be read.
    public static func ids(in context: [String: Any]) -> Set<UUID> {
        Set(((context["taken"] as? [String]) ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// Records `id` as taken. False, and nothing changes, when it was taken before.
    @discardableResult
    public func take(_ id: UUID) -> Bool {
        var kept = ids
        guard !kept.contains(id) else { return false }
        kept.append(id)
        if kept.count > Self.limit { kept.removeFirst(kept.count - Self.limit) }
        defaults.set(kept.map(\.uuidString), forKey: key)
        return true
    }
}

/// The lines sent from this watch, newest first, each marked once the iPhone has taken it. Keeps
/// the last `limit`. Kept in the watch's UserDefaults, so a relaunch shows them.
public struct SentWatchLines: Equatable {
    public static let limit = 20

    public struct Entry: Codable, Equatable, Identifiable {
        public let line: WatchLine
        public var taken: Bool
        public var id: UUID { line.id }
    }

    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = Array(entries.prefix(Self.limit))
    }

    /// Puts a line just sent on top, untaken.
    public mutating func sent(_ line: WatchLine) {
        entries.removeAll { $0.id == line.id }
        entries.insert(Entry(line: line, taken: false), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    /// Marks a line as taken by the iPhone.
    public mutating func taken(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].taken = true
    }

    /// Marks every line the iPhone says it took. True when a mark changed.
    @discardableResult
    public mutating func taken(_ ids: Set<UUID>) -> Bool {
        var changed = false
        for i in entries.indices where !entries[i].taken && ids.contains(entries[i].id) {
            entries[i].taken = true
            changed = true
        }
        return changed
    }

    /// The lines the iPhone has not taken yet, oldest first: the ones to send again.
    public var untaken: [WatchLine] {
        entries.filter { !$0.taken }.reversed().map(\.line)
    }

    /// The list read back from `defaults`; empty when nothing was kept or it cannot be read.
    public static func load(from defaults: UserDefaults, key: String = "bud.watch.sent") -> SentWatchLines {
        guard let data = defaults.data(forKey: key),
              let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return SentWatchLines() }
        return SentWatchLines(entries: entries)
    }

    public func save(to defaults: UserDefaults, key: String = "bud.watch.sent") {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: key)
    }
}
