import Foundation

/// A press and drag across empty hours or days that makes an event or a to-do: the slot or the
/// days it spans while the pointer moves, and what it makes when it lets go. The views draw it
/// and open the sheet; the arithmetic is here, so a test reads it on any platform.
public enum DragCreate {
    /// How far, in points, the pointer moves before a press becomes a drag that draws.
    public static let threshold: CGFloat = 4

    /// Hours drawn down a stretch: the days side by side across `width`, `firstHour` at `top`
    /// and `perMinute` points a minute down to `lastHour`.
    public struct Hours: Equatable, Sendable {
        /// Each column's day, midnight in the calendar's zone, left to right.
        public var days: [Date]
        public var width: CGFloat
        public var top: CGFloat
        public var perMinute: CGFloat
        public var firstHour: Int
        public var lastHour: Int

        public init(days: [Date], width: CGFloat, top: CGFloat, perMinute: CGFloat, firstHour: Int, lastHour: Int) {
            self.days = days
            self.width = width
            self.top = top
            self.perMinute = perMinute
            self.firstHour = firstHour
            self.lastHour = lastHour
        }

        /// How wide one day's column is.
        public var columnWidth: CGFloat { days.isEmpty ? 0 : width / CGFloat(days.count) }

        /// The column under `x`, kept to the columns drawn. Nil with no days.
        public func column(atX x: CGFloat) -> Int? {
            guard !days.isEmpty, columnWidth > 0 else { return nil }
            return min(days.count - 1, max(0, Int(x / columnWidth)))
        }

        /// The minute of the day at `y`, kept to the hours drawn.
        public func minutes(atY y: CGFloat) -> Int {
            let raw = firstHour * 60 + Int(((y - top) / max(perMinute, .leastNonzeroMagnitude)).rounded())
            return min(lastHour * 60, max(firstHour * 60, raw))
        }

        /// Where the minute `minutes` of the day sits down the stretch.
        public func y(ofMinutes minutes: Int) -> CGFloat {
            top + CGFloat(minutes - firstHour * 60) * perMinute
        }

        /// The slot a drag pressed at `press` spans with the pointer at `current`: on the column
        /// the press was in, from the earlier of the two minutes snapped to the quarter hour to
        /// the later rounded up to the next quarter, kept inside the hours drawn. Dragging up past
        /// the press moves the start, the end staying where the press was. What the ghost draws
        /// and what letting go makes are this one slot. Nil with no days, before the pointer has
        /// moved `threshold` up or down, or while the span snaps to under one step.
        public func slot(from press: CGPoint, to current: CGPoint) -> HourSlot? {
            guard let column = column(atX: press.x), perMinute > 0 else { return nil }
            guard abs(current.y - press.y) >= DragCreate.threshold else { return nil }
            let (pressed, now) = (minutes(atY: press.y), minutes(atY: current.y))
            let (low, high) = (min(pressed, now), max(pressed, now))
            let last = min(24, lastHour) * 60
            let start = max(firstHour * 60, min(HourSlot.snapped(low), last - HourSlot.step))
            let end = min(last, (high + HourSlot.step - 1) / HourSlot.step * HourSlot.step)
            guard end - start >= HourSlot.step else { return nil }
            return HourSlot(day: days[column], start: start, length: end - start)
        }
    }

    /// The days a drag over a grid spans, pressed on `press` and now on `current`, each a
    /// cell's own midnight: first to last, whichever way it went. Nil while it stays on one day.
    public static func days(from press: Date, to current: Date) -> ClosedRange<Date>? {
        guard press != current else { return nil }
        return min(press, current)...max(press, current)
    }

    /// The spot a span of days opens on: its first day through its last.
    public static func here(_ days: ClosedRange<Date>) -> NewTodoHere {
        NewTodoHere(day: days.lowerBound, lastDay: days.upperBound)
    }

    /// The time range a slot draws with: "10:00–11:30".
    public static func line(_ slot: HourSlot) -> String {
        "\(CalendarDays.time(slot.start))–\(CalendarDays.time(slot.start + slot.length))"
    }
}
