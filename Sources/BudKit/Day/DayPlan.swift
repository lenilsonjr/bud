import Foundation

/// What a day page shows, read from the tree once per render. Today: the to-dos whose `when` is
/// today and no other, and Left from, every open to-do whose `when` is before today. A past day:
/// only the to-dos done that day. A future day: the to-dos whose `when` is that day.
public struct DayPlan {
    /// Where the shown day stands against today: what the page offers turns on it.
    public enum Kind: Equatable, Sendable {
        case past, today, future
    }

    public let list: [Bud]
    public let leftFrom: [Bud]
    /// Midnight of the day shown.
    public let day: Date
    public let kind: Kind
    public let now: Date
    public let calendar: Calendar

    /// Today's page.
    public init(_ tree: Tree, now: Date, calendar: Calendar = .current) {
        self.init(tree, day: now, now: now, calendar: calendar)
    }

    /// The page of the day `day` falls on, read at the moment `now`. A to-do still open at the
    /// end of a past day moved on to another, so a past day lists only what was done on it.
    public init(_ tree: Tree, day: Date, now: Date, calendar: Calendar = .current) {
        let kind = Self.kind(of: day, now: now, calendar: calendar)
        let onDay = tree.day(on: day, calendar: calendar)
        switch kind {
        case .past: list = onDay.filter(\.isDone)
        case .today, .future: list = onDay
        }
        leftFrom = kind == .today ? tree.leftFrom(on: now, calendar: calendar) : []
        self.day = calendar.startOfDay(for: day)
        self.kind = kind
        self.now = now
        self.calendar = calendar
    }

    /// The `when` a to-do planned for today carries: midnight, so it has no time of day.
    public static func today(_ now: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: now)
    }

    /// Where `day` stands against the day `now` falls on.
    public static func kind(of day: Date, now: Date, calendar: Calendar = .current) -> Kind {
        let (shown, today) = (calendar.startOfDay(for: day), calendar.startOfDay(for: now))
        return shown < today ? .past : shown > today ? .future : .today
    }

    /// Midnight of the day `offset` days from `day`: the day ← and → step to.
    public static func step(_ day: Date, by offset: Int, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        return calendar.startOfDay(for: calendar.date(byAdding: .day, value: offset, to: start) ?? start)
    }

    /// The small line over the weekday, "30 November 2026", with "Yesterday" or "Tomorrow" after
    /// it on those days; the page draws it in capitals.
    public var dateLine: String { Self.dateLine(day, now: now, calendar: calendar) }

    /// The date line of `day` read on the day `now` falls on.
    public static func dateLine(_ day: Date, now: Date, calendar: Calendar = .current) -> String {
        let date = format("d MMMM yyyy", day, calendar)
        let today = calendar.startOfDay(for: now)
        let shown = calendar.startOfDay(for: day)
        let offset = calendar.dateComponents([.day], from: today, to: shown).day
        switch offset {
        case -1: return "\(date) · Yesterday"
        case 1: return "\(date) · Tomorrow"
        default: return date
        }
    }

    /// The weekday, "Monday".
    public var weekday: String { Self.format("EEEE", day, calendar) }

    /// The add line's placeholder: "Add a to-do" today, "Add a to-do for Tuesday" on a future
    /// day, none on a past one, which takes no new to-do.
    public var addPrompt: String? {
        switch kind {
        case .past: return nil
        case .today: return "Add a to-do"
        case .future: return "Add a to-do for \(weekday)"
        }
    }

    /// The hint under a future day's add line: what Return does, and where else a to-do comes
    /// from. None on the other days.
    public var addHint: (enter: String, pull: String)? {
        kind == .future ? ("↵ to-do on \(weekday)", "or pull something in from the right") : nil
    }

    /// Whether the journal takes a line: today only. A future day says it opens on the day.
    public var journalOpen: Bool { kind == .today }
    public static let journalNotYet = "Opens on the day."

    /// "Left from Sunday" when every line is from yesterday, "Left from earlier" otherwise.
    public var leftFromTitle: String {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let all = !leftFrom.isEmpty && leftFrom.allSatisfy { $0.when.map { calendar.isDate($0, inSameDayAs: yesterday) } ?? false }
        return all ? "Left from \(Self.format("EEEE", yesterday, calendar))" : "Left from earlier"
    }

    /// Where File can put a to-do: the areas only, the open buds at the root, oldest first,
    /// those whose name holds the query.
    public static func areas(in tree: Tree, matching query: String) -> [SearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return tree.children(of: rootID)
            .filter { !$0.isDone && (needle.isEmpty || $0.text.lowercased().contains(needle)) }
            .map { SearchHit(id: $0.id, title: $0.text, trail: []) }
    }

    private static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        DayFormats.shared.string(pattern, date, calendar)
    }
}

/// The page's date formatters, made once per pattern, calendar, zone and locale.
private final class DayFormats: @unchecked Sendable {
    static let shared = DayFormats()
    private let lock = NSLock()
    private var made: [String: DateFormatter] = [:]

    func string(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        let locale = calendar.locale ?? Locale(identifier: "en_US_POSIX")
        let key = [pattern, "\(calendar.identifier)", calendar.timeZone.identifier, locale.identifier].joined(separator: "|")
        lock.lock()
        defer { lock.unlock() }
        if let formatter = made[key] { return formatter.string(from: date) }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateFormat = pattern
        made[key] = formatter
        return formatter.string(from: date)
    }
}
