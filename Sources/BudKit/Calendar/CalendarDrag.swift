import Foundation

/// One of a bud's two days, by its front matter key: what a drag on the calendar moves.
public enum DateKey: String, CaseIterable, Sendable {
    /// The day the bud is scheduled for: a bar's leading edge, the arrow.
    case when
    /// The day it is due: a bar's trailing edge, the flag.
    case due

    /// The date `date` moved onto `day`, keeping its time of day: whole days are added, so a
    /// morning stays a morning across the move.
    public func moved(_ date: Date, toDay day: Date, calendar: Calendar) -> Date {
        let from = calendar.startOfDay(for: date)
        let to = calendar.startOfDay(for: day)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        return calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    /// The symbol the day draws with: the arrow for when, the flag for due.
    public var symbol: String { self == .when ? "arrow.right" : "flag" }
}

/// A bar's end or an item in hand: which bud, which of its days, where the pointer is in the
/// grid, and the day under it, nil off the grid. A still picture sets one to show the move.
public struct CalendarDrag: Equatable, Sendable {
    public var entry: UUID
    public var key: DateKey
    public var point: CGPoint
    public var over: Date?

    public init(entry: UUID, key: DateKey, point: CGPoint, over: Date? = nil) {
        self.entry = entry
        self.key = key
        self.point = point
        self.over = over
    }
}

extension CalendarEntry {
    /// The entry with one of its days moved onto `day`, at midnight as the grid holds its days;
    /// the other day as it was. What the grid draws while the end is in hand.
    public func moved(_ key: DateKey, toDay day: Date, calendar: Calendar) -> CalendarEntry {
        let midnight = calendar.startOfDay(for: day)
        return CalendarEntry(
            id: id, title: title, thread: thread, tone: tone,
            when: key == .when ? midnight : when, due: key == .due ? midnight : due,
            whenAt: key == .when ? midnight : whenAt, dueAt: key == .due ? midnight : dueAt,
            isDone: isDone, isRoutine: isRoutine
        )
    }
}

extension CalendarMonth {
    /// The day under a point in the grid of `size`: six rows of seven cells, each the same
    /// size. Nil outside the grid.
    public func day(under point: CGPoint, in size: CGSize) -> Date? {
        guard size.width > 0, size.height > 0, point.x >= 0, point.y >= 0, point.x < size.width, point.y < size.height else { return nil }
        let column = Int(point.x / (size.width / CGFloat(Self.columns)))
        let row = Int(point.y / (size.height / CGFloat(Self.rows)))
        guard weeks.indices.contains(row), weeks[row].indices.contains(column) else { return nil }
        return weeks[row][column].date
    }
}

extension Array where Element == CalendarEntry {
    /// The entries as they stand with the drag applied: the bud in hand has its day on the one
    /// under the pointer, or nothing moves while the pointer is off the grid.
    public func moving(_ drag: CalendarDrag?, calendar: Calendar) -> [CalendarEntry] {
        guard let drag, let over = drag.over else { return self }
        return map { $0.id == drag.entry ? $0.moved(drag.key, toDay: over, calendar: calendar) : $0 }
    }
}

/// A place in the hours a to-do is dropped on: the day, the minute it starts, how long it runs.
/// Starts snap to the quarter hour; a to-do with no length of its own takes an hour.
public struct HourSlot: Hashable, Sendable {
    /// Midnight at the start of the day, in the calendar's zone.
    public var day: Date
    /// Minutes from midnight.
    public var start: Int
    /// Minutes.
    public var length: Int

    /// What a start snaps to, and the shortest length an edge can pull a block to.
    public static let step = 15
    /// What a to-do with no length of its own takes.
    public static let defaultLength = 60

    public init(day: Date, start: Int, length: Int) {
        self.day = day
        self.start = start
        self.length = length
    }

    /// The minute the slot starts, as a `when`.
    public func when(calendar: Calendar) -> Date {
        calendar.date(byAdding: .minute, value: start, to: calendar.startOfDay(for: day)) ?? day
    }

    /// Minutes rounded to the nearest quarter hour.
    public static func snapped(_ minutes: Int) -> Int {
        Int((Double(minutes) / Double(step)).rounded()) * step
    }

    /// A to-do dropped at `minutes` into `day`: the start snapped and kept inside the day, its
    /// own length kept, or an hour when it has none.
    public static func drop(on day: Date, at minutes: Int, length: Int?, calendar: Calendar) -> HourSlot {
        let start = min(max(0, snapped(minutes)), 24 * 60 - step)
        return HourSlot(day: calendar.startOfDay(for: day), start: start, length: length ?? defaultLength)
    }

    /// A to-do dropped `fraction` of the way down hours that run from `firstHour` to `lastHour`.
    /// Nil above or below them.
    public static func drop(
        on day: Date, atFraction fraction: Double, firstHour: Int, lastHour: Int, length: Int?, calendar: Calendar
    ) -> HourSlot? {
        guard fraction >= 0, fraction <= 1 else { return nil }
        let minutes = firstHour * 60 + Int((fraction * Double((lastHour - firstHour) * 60)).rounded())
        return drop(on: day, at: minutes, length: length, calendar: calendar)
    }

    /// The due a to-do keeps when it is dropped into the slot: a due with a time on the slot's
    /// day would end the block there whatever its length, so it keeps its day and loses its
    /// time; any other due is kept as it is.
    public func due(keeping due: Date?, calendar: Calendar) -> Date? {
        guard let due, calendar.isDate(due, inSameDayAs: day), CalendarDays.isTimed(due, calendar: calendar) else { return due }
        return calendar.startOfDay(for: due)
    }

    /// The length a block's bottom edge pulled by `minutes` gives: snapped to the quarter hour,
    /// never under one.
    public static func stretched(_ length: Int, by minutes: Int) -> Int {
        max(step, snapped(length + minutes))
    }
}

extension Bud {
    /// Whether its block's bottom edge sets its length: a to-do with a time on its `when` and
    /// no due with a time that day ending the block instead.
    public func stretches(calendar: Calendar) -> Bool {
        guard isTodo, let when, CalendarDays.isTimed(when, calendar: calendar) else { return false }
        guard let due else { return true }
        return !(calendar.isDate(due, inSameDayAs: when) && CalendarDays.isTimed(due, calendar: calendar))
    }
}

extension CalendarDays {
    /// The slot under a point in the hours: `x` past the labels' column across `width`, `y` as
    /// a fraction of the hours drawn. Nil off the columns or outside the hours.
    public func slot(atX x: CGFloat, width: CGFloat, fraction: Double, length: Int?) -> HourSlot? {
        guard width > 0, x >= 0, x < width, !days.isEmpty else { return nil }
        let column = min(days.count - 1, Int(x / (width / CGFloat(days.count))))
        return HourSlot.drop(
            on: days[column].date, atFraction: fraction, firstHour: firstHour, lastHour: lastHour, length: length, calendar: calendar
        )
    }
}
