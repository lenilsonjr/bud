import Foundation

/// A choice in the When picker of an open to-do, and what it writes to the to-do's `when` and
/// `length`.
public enum TodoWhen: Hashable, Sendable {
    case today
    case tomorrow
    /// A day with no time.
    case day(Date)
    /// A moment on a day, taking `minutes`; no length when it is 0.
    case time(Date, minutes: Int)
    /// No date: clears the day, the time and the length.
    case none

    public struct Write: Hashable, Sendable {
        public var when: Date?
        public var length: Int?

        public init(when: Date?, length: Int?) {
            self.when = when
            self.length = length
        }
    }

    /// A day alone is midnight with no length; a time keeps its minute and takes the length.
    public func write(now: Date, calendar: Calendar = .current) -> Write {
        switch self {
        case .today: return Write(when: calendar.startOfDay(for: now), length: nil)
        case .tomorrow:
            let today = calendar.startOfDay(for: now)
            return Write(when: calendar.date(byAdding: .day, value: 1, to: today) ?? today, length: nil)
        case .day(let date): return Write(when: calendar.startOfDay(for: date), length: nil)
        case .time(let date, let minutes): return Write(when: date, length: minutes > 0 ? minutes : nil)
        case .none: return Write(when: nil, length: nil)
        }
    }
}

/// The time and length the When picker is setting, stepped a quarter of an hour at a time.
public struct TodoTimeDraft: Hashable, Sendable {
    public static let step = 15

    /// Minutes after midnight.
    public private(set) var start: Int
    /// Minutes, 0 for no length.
    public private(set) var length: Int

    public init(start: Int, length: Int) {
        self.start = min(max(0, start), 24 * 60 - Self.step)
        self.length = min(max(0, length), 24 * 60)
    }

    /// The to-do's own time and length, else the next whole hour after `now` for an hour.
    public init(when: Date?, length: Int?, now: Date, calendar: Calendar = .current) {
        if let when, TodoText.clock(when, calendar: calendar) != nil {
            let parts = calendar.dateComponents([.hour, .minute], from: when)
            self.init(start: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), length: length ?? 60)
        } else {
            let hour = calendar.component(.hour, from: now)
            self.init(start: min(hour + 1, 23) * 60, length: length ?? 60)
        }
    }

    public mutating func moveStart(by steps: Int) { self = TodoTimeDraft(start: start + steps * Self.step, length: length) }

    public mutating func moveLength(by steps: Int) { self = TodoTimeDraft(start: start, length: length + steps * Self.step) }

    /// "14:00, 1h", or the time alone with no length.
    public var text: String {
        let clock = String(format: "%02d:%02d", start / 60, start % 60)
        return length > 0 ? "\(clock), \(TodoText.length(length))" : clock
    }

    /// The choice this draft makes on the day holding `day`.
    public func choice(on day: Date, calendar: Calendar = .current) -> TodoWhen {
        let midnight = calendar.startOfDay(for: day)
        return .time(calendar.date(byAdding: .minute, value: start, to: midnight) ?? midnight, minutes: length)
    }
}

/// One line of the tag picker on an open to-do: a tag in use with its count, ticked when the
/// to-do carries it, or creating the tag typed.
public enum TodoTagLine: Hashable, Sendable {
    case tag(TagCount, carried: Bool)
    case create(String)

    /// Every tag in use whose name holds what is typed, the ones the to-do carries first, then
    /// creating what is typed when no bud uses it yet.
    public static func lines(for query: String, in counts: [TagCount], carried: [String]) -> [TodoTagLine] {
        let typed = String(query.trimmingCharacters(in: .whitespaces).drop { $0 == "#" })
        let wanted = BudTags.key(typed)
        let has = Set(carried.map(BudTags.key))
        let found = TagChoices.matching(counts, wanted, tag: \.tag)
        let ticked = found.filter { has.contains(BudTags.key($0.tag)) }
        let rest = found.filter { !has.contains(BudTags.key($0.tag)) }
        var lines = ticked.map { TodoTagLine.tag($0, carried: true) } + rest.map { TodoTagLine.tag($0, carried: false) }
        let taken = counts.contains { BudTags.key($0.tag) == wanted } || has.contains(wanted)
        if let tag = BudTags.clean(typed), !taken { lines.append(.create(tag)) }
        return lines
    }
}

/// The link an open to-do holds, kept as the first web address in its body, where the row
/// reads it.
public enum TodoLink {
    /// What is typed as a web address: with its scheme, or https when it has none. Nil when it
    /// is not one.
    public static func url(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        let full = text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://") ? text : "https://\(text)"
        guard let range = TodoText.firstURLRange(in: full), full[range] == Substring(full) else { return nil }
        return URL(string: full)
    }

    /// The body with its first web address replaced by `url`, or `url` on a line of its own at
    /// the end when it has none. Nil takes the first address out, and its line when nothing else
    /// is on it.
    public static func body(_ body: String, setting url: URL?) -> String {
        guard let range = TodoText.firstURLRange(in: body) else {
            guard let url else { return body }
            if body.isEmpty { return url.absoluteString }
            return body + (body.hasSuffix("\n") ? "" : "\n") + url.absoluteString
        }
        if let url { return body.replacingCharacters(in: range, with: url.absoluteString) }
        let line = body.lineRange(for: range)
        var rest = body
        if body[line].trimmingCharacters(in: .whitespacesAndNewlines) == String(body[range]) {
            rest.removeSubrange(line)
        } else {
            rest.removeSubrange(range)
        }
        return rest.hasSuffix("\n") && !body.hasSuffix("\n") ? String(rest.dropLast()) : rest
    }
}
