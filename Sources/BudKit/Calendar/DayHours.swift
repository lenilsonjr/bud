import Foundation

/// The hours the day and week grids show when nothing falls outside them: from `first` to
/// `last`, the last at least an hour after the first. A block earlier or later still stretches
/// the grid. Pure, so a test reads it on any platform.
public struct DayHours: Hashable, Sendable {
    /// The two choices Settings names.
    public enum Preset: Hashable, Sendable, CaseIterable {
        case usual, whole

        public var label: String {
            switch self {
            case .usual: return "Usual"
            case .whole: return "Whole day"
            }
        }

        public var hours: DayHours {
            switch self {
            case .usual: return .usual
            case .whole: return .whole
            }
        }
    }

    /// Midnight to midnight.
    public static let whole = DayHours(starts: 0, ends: 24)
    /// 07:00 to 21:00, the hours the grids drew before there was a choice.
    public static let usual = DayHours(starts: CalendarDays.firstHourShown, ends: CalendarDays.lastHourShown)

    /// The first hour line, 0 to 23.
    public let first: Int
    /// The last hour line, 1 to 24, always after `first`.
    public let last: Int

    /// The hours from `starts` to `ends`, each kept to the day and put in order: two the wrong
    /// way round swap, two the same keep an hour between them.
    public init(starts: Int, ends: Int) {
        var low = min(starts, ends), high = max(starts, ends)
        low = min(23, max(0, low))
        high = min(24, max(1, high))
        if high <= low { high = low + 1 }
        first = low
        last = high
    }

    public var range: ClosedRange<Int> { first...last }

    /// These hours from `hour`: set past the last, the last moves along to an hour after it.
    public func starting(at hour: Int) -> DayHours {
        DayHours(starts: hour, ends: max(last, hour + 1))
    }

    /// These hours to `hour`: set before the first, the first moves along to an hour before it.
    public func ending(at hour: Int) -> DayHours {
        DayHours(starts: min(first, hour - 1), ends: hour)
    }

    /// The preset these hours are, or nil for any other pair.
    public var preset: Preset? { Preset.allCases.first { $0.hours == self } }

    /// The hour a grid of these hours opens scrolled to: when they start at midnight, the hour
    /// of `nowMinutes` on today, else the usual first hour; nil to open at the top.
    public func opening(nowMinutes: Int?) -> Int? {
        guard first == 0 else { return nil }
        return min(last - 1, nowMinutes.map { $0 / 60 } ?? Self.usual.first)
    }

    // MARK: Kept on the device

    enum Key {
        static let starts = "bud.dayStartsHour"
        static let ends = "bud.dayEndsHour"
    }

    /// The hours kept in `defaults`, the usual ones where none are.
    public static func read(from defaults: UserDefaults) -> DayHours {
        let starts = defaults.object(forKey: Key.starts) as? Int ?? usual.first
        let ends = defaults.object(forKey: Key.ends) as? Int ?? usual.last
        return DayHours(starts: starts, ends: ends)
    }

    /// Keeps the hours in `defaults`.
    public func save(to defaults: UserDefaults) {
        defaults.set(first, forKey: Key.starts)
        defaults.set(last, forKey: Key.ends)
    }
}
