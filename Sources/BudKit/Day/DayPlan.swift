import Foundation

/// What today's page shows, read from the tree once per render: the to-dos whose `when` is
/// today and no other, and Left from, every open to-do whose `when` is before today.
public struct DayPlan {
    public let list: [Bud]
    public let leftFrom: [Bud]
    public let now: Date
    public let calendar: Calendar

    public init(_ tree: Tree, now: Date, calendar: Calendar = .current) {
        list = tree.day(on: now, calendar: calendar)
        leftFrom = tree.leftFrom(on: now, calendar: calendar)
        self.now = now
        self.calendar = calendar
    }

    /// The `when` a to-do planned for today carries: midnight, so it has no time of day.
    public static func today(_ now: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: now)
    }

    /// The small line over the weekday, "30 November 2026"; the page draws it in capitals.
    public var dateLine: String { Self.format("d MMMM yyyy", now, calendar) }

    /// The weekday, "Monday".
    public var weekday: String { Self.format("EEEE", now, calendar) }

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
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
