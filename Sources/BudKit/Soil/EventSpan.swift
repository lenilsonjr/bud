import Foundation

/// The days a calendar's events are read over: whole months, from the month before today's
/// through the month after it at first, widened to what the calendar views ask for, never past
/// two years and never without today.
public enum EventSpan {
    /// How many years a span may cover at most.
    public static let years = 2

    /// The span a calendar starts with: the first day of the month before today's to the midnight
    /// after the last day of the month after it.
    public static func initial(now: Date, calendar: Calendar = .current) -> DateInterval {
        let month = monthStart(of: now, calendar: calendar)
        let start = calendar.date(byAdding: .month, value: -1, to: month) ?? month
        let end = calendar.date(byAdding: .month, value: 2, to: month) ?? month.addingTimeInterval(62 * 86_400)
        return DateInterval(start: start, end: end)
    }

    /// `span` widened to hold `wanted` too, out to month edges, then bounded.
    public static func widened(_ span: DateInterval, toCover wanted: DateInterval, now: Date, calendar: Calendar = .current) -> DateInterval {
        let start = monthStart(of: min(span.start, wanted.start), calendar: calendar)
        let end = monthEnd(of: max(span.end, wanted.end), calendar: calendar)
        return bounded(DateInterval(start: start, end: max(start, end)), now: now, calendar: calendar)
    }

    /// A span that holds today and is at most two years wide: past that, the end furthest from
    /// today comes in until it fits. One that still could not hold today is the year either side.
    public static func bounded(_ span: DateInterval, now: Date, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.dateInterval(of: .day, for: now) ?? DateInterval(start: now, duration: 86_400)
        var start = min(span.start, today.start), end = max(span.end, today.end)
        guard let limit = calendar.date(byAdding: .year, value: years, to: start), limit < end else {
            return DateInterval(start: start, end: end)
        }
        if now.timeIntervalSince(start) > end.timeIntervalSince(now) {
            start = calendar.date(byAdding: .year, value: -years, to: end) ?? start
        } else {
            end = limit
        }
        guard start <= now, now < end else {
            let month = monthStart(of: now, calendar: calendar)
            let back = calendar.date(byAdding: .year, value: -years / 2, to: month) ?? month
            return DateInterval(start: back, end: calendar.date(byAdding: .year, value: years, to: back) ?? end)
        }
        return DateInterval(start: start, end: end)
    }

    /// The midnight the month holding `date` starts on.
    static func monthStart(of date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// The month edge at or after `end`: `end` itself when a month starts there, else the start of
    /// the next month.
    static func monthEnd(of end: Date, calendar: Calendar) -> Date {
        let start = monthStart(of: end, calendar: calendar)
        if start == end { return end }
        return calendar.date(byAdding: .month, value: 1, to: start) ?? end
    }
}
