import Foundation

/// The days a calendar's events are read over: whole months, from the month before today's
/// through the month after it at first, widened to what the calendar views ask for, never past
/// two years and never without today's month.
public enum EventSpan {
    /// How many years a span may cover at most.
    public static let years = 2

    /// The span a calendar starts with: the first day of the month before today's to the midnight
    /// after the last day of the month after it.
    public static func initial(now: Date, calendar: Calendar = .current) -> DateInterval {
        let month = months(DateInterval(start: now, duration: 0), calendar: calendar)
        return DateInterval(start: adding(-1, .month, to: month.start, calendar), end: adding(1, .month, to: month.end, calendar))
    }

    /// `span` widened to hold `wanted` too, out to month edges. Past two years, the months on the
    /// side away from the ask go, so the ask and today's month stay. An ask that cannot fit in two
    /// years with today's month leaves the span as it is.
    public static func widened(_ span: DateInterval, toCover wanted: DateInterval, now: Date, calendar: Calendar = .current) -> DateInterval {
        let today = months(DateInterval(start: now, duration: 0), calendar: calendar)
        let asked = months(wanted, calendar: calendar)
        // What must stay: the ask and today's month.
        let kept = DateInterval(start: min(asked.start, today.start), end: max(asked.end, today.end))
        guard kept.end <= adding(years, .year, to: kept.start, calendar) else { return span }
        let all = DateInterval(start: min(span.start, kept.start), end: max(span.end, kept.end))
        guard all.end > adding(years, .year, to: all.start, calendar) else { return all }
        if asked.start >= today.start {
            // The ask lies ahead: the earliest months go.
            let end = min(all.end, adding(years, .year, to: kept.start, calendar))
            return DateInterval(start: max(all.start, adding(-years, .year, to: end, calendar)), end: end)
        }
        let start = max(all.start, adding(-years, .year, to: kept.end, calendar))
        return DateInterval(start: start, end: min(all.end, adding(years, .year, to: start, calendar)))
    }

    /// `interval` out to month edges: the midnight its first month starts on to the one after its
    /// last month, a month that starts at its end left out.
    static func months(_ interval: DateInterval, calendar: Calendar) -> DateInterval {
        let start = calendar.dateInterval(of: .month, for: interval.start)?.start ?? interval.start
        guard let last = calendar.dateInterval(of: .month, for: interval.end) else { return interval }
        let end = last.start == interval.end && interval.duration > 0 ? last.start : last.end
        return DateInterval(start: start, end: end)
    }

    private static func adding(_ value: Int, _ component: Calendar.Component, to date: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: component, value: value, to: date) ?? date
    }
}
