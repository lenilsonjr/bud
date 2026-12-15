import Foundation

/// The bridge from a capture made outside the window (the ⌥Space panel) to a store. Lines sent
/// before anything listens wait in order and land when something does.
@MainActor
public final class CaptureRelay {
    public static let shared = CaptureRelay()

    /// Where a captured line lands: an open to-do in the Inbox with no day, a to-do on Today, or
    /// a line in today's journal.
    public enum Landing: String, CaseIterable, Sendable {
        case inbox, today, journal

        /// The word the capture choice shows.
        public var title: String {
            switch self {
            case .inbox: return "Inbox"
            case .today: return "Today"
            case .journal: return "Note"
            }
        }

        /// What the toast says once a line has landed.
        public var message: String {
            switch self {
            case .inbox: return "Added to the Inbox"
            case .today: return "Added to Today"
            case .journal: return "Added to today's journal"
            }
        }
    }

    /// One captured line: the text, where it was asked to land, the app it was captured over,
    /// and the device word the Inbox shows.
    public struct Line: Equatable, Sendable {
        public let text: String
        public let landing: Landing
        public let from: String?
        public let source: String

        public init(text: String, landing: Landing = .inbox, from: String? = nil, source: String = "desktop") {
            self.text = text
            self.landing = landing
            self.from = from
            self.source = source
        }

        /// "from Safari": the words naming the app a line was captured over; nil when unknown.
        public static func origin(_ app: String?) -> String? { app.map { "from \($0)" } }

        /// The body a capture carries: where it came from, when that is known.
        public var body: String { Self.origin(from) ?? "" }

        /// Where the line lands and the text it lands with: where `landing` says, except that a
        /// line left on the Inbox that starts with "[] " is a to-do on Today, the box left out of
        /// its title. A box with nothing after it on the Inbox leaves no text, which captures
        /// nothing. On Today or Note a box is plain text.
        public var resolved: (text: String, landing: Landing) {
            let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard landing == .inbox else { return (line, landing) }
            if line == "[]" { return ("", .today) }
            guard line.hasPrefix("[] ") else { return (line, landing) }
            return (line.dropFirst(3).trimmingCharacters(in: .whitespacesAndNewlines), .today)
        }
    }

    private var queue: [Line] = []
    /// The listeners, newest last. A line goes to the newest one only, so it lands once.
    private var sinks: [(id: UUID, sink: (Line) -> Void)] = []

    public init() {}

    public func send(_ line: Line) {
        if let sink = sinks.last?.sink { sink(line) } else { queue.append(line) }
    }

    /// Starts delivering to one more listener, beginning with whatever waited. Keep the answer
    /// to stop that listener alone.
    @discardableResult
    public func listen(_ sink: @escaping (Line) -> Void) -> UUID {
        let id = UUID()
        sinks.append((id, sink))
        let waiting = queue
        queue = []
        waiting.forEach(sink)
        return id
    }

    /// Stops one listener; the others keep listening.
    public func stopListening(_ id: UUID) { sinks.removeAll { $0.id == id } }

    /// How many lines wait for a listener.
    public var waiting: Int { queue.count }
}
