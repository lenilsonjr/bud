import Foundation

/// A run of days with their hours, as the Day and Week views draw them: one day, or the seven
/// of a week. The all-day row on top holds the buds with no time of day and the bars of buds
/// that span days; the hours below hold the buds with a time of day, from 07:00 or the hour
/// Settings chose, with the now line where the clock is. Pure, so a test reads it on any platform.
///
/// A moment counts as timed when it is not midnight in the calendar's zone: a day picked in a
/// vault file (`when: 2026-11-09`) is all-day, a calendar event's start is timed. A bud whose
/// scheduled and due moments fall on the same day is one block from the first to the second;
/// one with a moment only, or a due moment with no time, takes half an hour. A bud whose two
/// moments fall on different days is a bar in the all-day row whatever their times: a span
/// is read by the day, and its hours are not drawn. A bud with a scheduled time and a length
/// ends its block that many minutes on.
///
/// Calendar events from the connected calendars sit beside the buds, read only: a timed one is
/// a block in the hours of each day it touches, an all-day one a bar in the all-day row. Only a
/// passed due moment is late; a passed scheduled one is not.
public struct CalendarDays: Equatable, Sendable {
    public struct Day: Hashable, Sendable {
        /// Midnight at the start of the day, in the calendar's zone.
        public let date: Date
        public let number: Int
        /// "MON".
        public let weekday: String
        public let isToday: Bool
        public let isWeekend: Bool
    }

    /// A bud in the all-day row: a span across columns, or one day with no time.
    public struct Bar: Hashable, Identifiable, Sendable {
        public let entry: UUID
        public let title: String
        /// What the bar reads: "Apartment hunt · day 1 of 22, due 30 Nov" over one day,
        /// "Apartment hunt → 30 Nov" when it runs past the week, "Ship v1.2 · due 4 Dec" when it
        /// ends in it, the title alone for one day with no time.
        public let label: String
        public let tone: ThreadTone
        /// The first and last column it covers, inclusive.
        public let from: Int
        public let to: Int
        /// Which lane of the row it takes, 0 at the top.
        public let lane: Int
        /// True where the bud's scheduled day is in the run: the bar draws an arrow.
        public let starts: Bool
        /// True where the due day is in the run: the bar draws a flag.
        public let ends: Bool
        public let isDone: Bool
        /// True when the due day has passed with the bud open.
        public var isLate = false
        /// The calendar event it stands for, which `entry` does not name; nil for a bud.
        public var event: String? = nil
        /// The event's calendar colour, which tints it; nil draws it in the neutral tone.
        public var color: String? = nil

        public var id: String { event.map { "event-\($0)" } ?? entry.uuidString }
        public var columns: Int { to - from + 1 }
    }

    /// A bud in the hours: its column, its minutes from midnight, and its share of the column
    /// where blocks overlap.
    public struct Block: Hashable, Identifiable, Sendable {
        public let entry: UUID
        public let title: String
        public let tone: ThreadTone
        public let column: Int
        /// Minutes from midnight where the block starts and ends.
        public let start: Int
        public let end: Int
        /// "07:00–07:45" when the bud has both moments on the day; "15:00" when it has one.
        public let time: String
        /// Which of `lanes` side by side it takes, 0 at the left, where blocks overlap.
        public let lane: Int
        public let lanes: Int
        public let isDone: Bool
        /// True when the moment placed is the due one, false for the scheduled one.
        public let isDue: Bool
        /// True when the due moment placed has passed with the bud open.
        public var isLate = false
        /// The calendar event it stands for, which `entry` does not name; nil for a bud.
        public var event: String? = nil
        /// The event's calendar colour, which tints it; nil draws it in the neutral tone.
        public var color: String? = nil

        public var id: String { event.map { "event-\($0)-\(column)" } ?? "\(entry)-\(isDue ? "due" : "when")" }
    }

    /// Where the clock is: today's column and the minutes from midnight.
    public struct NowMark: Hashable, Sendable {
        public let column: Int
        public let minutes: Int
    }

    /// The hours shown when nothing falls outside them and Settings chose no others: 07:00 to
    /// 21:00, `DayHours.usual`.
    public static let firstHourShown = 7
    public static let lastHourShown = 21
    /// What a block with no end takes, in minutes.
    public static let blockLength = 30

    public let days: [Day]
    public let bars: [Bar]
    /// How many lanes the all-day row takes.
    public let lanes: Int
    public let blocks: [Block]
    /// The hours drawn, `firstHour` to `lastHour`: the hours asked, 07:00 to 21:00 unless
    /// Settings chose others, stretched to hold a block earlier or later.
    public let firstHour: Int
    public let lastHour: Int
    /// The hours asked for, before any stretch.
    public let hoursAsked: DayHours
    /// The now line, when the clock is on one of the days and within the hours.
    public let now: NowMark?
    public let calendar: Calendar

    /// What an event block's entry holds: no bud has it.
    public static let noBud = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// The day holding `date`.
    public static func day(
        containing date: Date, now: Date, entries: [CalendarEntry], state: CalendarState, events: [CalendarEvent] = [],
        hours: DayHours = .usual, calendar: Calendar = .current
    ) -> CalendarDays {
        CalendarDays(
            from: calendar.startOfDay(for: date), days: 1, now: now, entries: entries, state: state, events: events, hours: hours, calendar: calendar
        )
    }

    /// The week holding `date`, from the calendar's first weekday.
    public static func week(
        containing date: Date, now: Date, entries: [CalendarEntry], state: CalendarState, events: [CalendarEvent] = [],
        hours: DayHours = .usual, calendar: Calendar = .current
    ) -> CalendarDays {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return CalendarDays(
            from: calendar.startOfDay(for: start), days: 7, now: now, entries: entries, state: state, events: events, hours: hours, calendar: calendar
        )
    }

    /// `count` days from the one holding `start`, at least one, with nothing placed: the heads
    /// of a run of days.
    public static func days(from start: Date, count: Int, now: Date, calendar: Calendar = .current) -> [Day] {
        let first = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: now)
        let symbols = calendar.shortWeekdaySymbols
        return (0..<max(1, count)).map { index in
            let date = calendar.date(byAdding: .day, value: index, to: first) ?? first
            return Day(
                date: date,
                number: calendar.component(.day, from: date),
                weekday: symbols[calendar.component(.weekday, from: date) - 1].uppercased(),
                isToday: date == today,
                isWeekend: calendar.isDateInWeekend(date)
            )
        }
    }

    /// The seven days of the week holding `date`, from the calendar's first weekday, with nothing
    /// placed: the phone's week strip, which draws only their heads.
    public static func weekDays(containing date: Date, now: Date, calendar: Calendar = .current) -> [Day] {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return days(from: start, count: 7, now: now, calendar: calendar)
    }

    /// `count` days from the one holding `start`, with the entries the state shows placed and
    /// the events beside them, in `hours` or wider to hold them.
    public init(
        from start: Date, days count: Int, now: Date, entries: [CalendarEntry], state: CalendarState, events: [CalendarEvent] = [],
        hours: DayHours = .usual, calendar: Calendar = .current
    ) {
        self.calendar = calendar
        let asked = hours
        hoursAsked = asked
        let count = max(1, count)
        let first = calendar.startOfDay(for: start)
        let days = Self.days(from: first, count: count, now: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        self.days = days
        let last = days[count - 1].date
        func column(of day: Date) -> Int? {
            guard day >= first, day <= last else { return nil }
            return calendar.dateComponents([.day], from: first, to: day).day
        }
        func daysBetween(_ a: Date, _ b: Date) -> Int { calendar.dateComponents([.day], from: a, to: b).day ?? 0 }

        // The all-day row: the spans first, longest first, so the long ones keep the top lanes;
        // then the one-day buds with no time, by day and title. The rest go to the hours.
        let shown = entries.filter(state.shows)
        let spans = CalendarSpan.list(in: shown, state: state)
        let spanned = Set(spans.map(\.entry.id))
        var lying: [CalendarSpan] = spans
        var oneDay: [CalendarSpan] = []
        var timed: [Block] = []
        for entry in shown where !spanned.contains(entry.id) {
            // One day, or both moments on it: the due day wins the flag; the scheduled moment
            // places the block, the due moment ends it, or places it when there is none.
            guard let day = state.dates(of: entry).first else { continue }
            let whenAt = state.shows(.when) ? entry.whenAt : nil
            let dueAt = state.shows(.due) ? entry.dueAt : nil
            let timedWhen = whenAt.flatMap { Self.isTimed($0, calendar: calendar) ? $0 : nil }
            let timedDue = dueAt.flatMap { Self.isTimed($0, calendar: calendar) ? $0 : nil }
            guard let startAt = timedWhen ?? timedDue else {
                oneDay.append(CalendarSpan(entry: entry, start: day, end: day))
                continue
            }
            guard let column = column(of: day) else { continue }
            let startMinutes = Self.minutes(of: startAt, calendar: calendar)
            let byDue = timedWhen != nil ? timedDue.map { Self.minutes(of: $0, calendar: calendar) } : nil
            let byLength = timedWhen != nil ? entry.length.map { min(24 * 60, startMinutes + $0) } : nil
            let endMinutes = (byDue ?? byLength).flatMap { $0 > startMinutes ? $0 : nil }
            let isDue = state.shows(.due) && entry.due == day && timedWhen == nil
            timed.append(Block(
                entry: entry.id, title: entry.title, tone: entry.tone, column: column,
                start: startMinutes, end: endMinutes ?? min(24 * 60, startMinutes + Self.blockLength),
                time: endMinutes.map { "\(Self.time(startMinutes))–\(Self.time($0))" } ?? Self.time(startMinutes),
                lane: 0, lanes: 1, isDone: entry.isDone, isDue: isDue,
                isLate: state.shows(.due) && entry.due == day && entry.isLate(now: now, calendar: calendar)
            ))
        }
        // The events: one within a day is a block in its hours; one over days, or all day, a
        // bar in the all-day row, as a bud that spans days.
        var allDayEvents: [CalendarEvent] = []
        for event in events {
            if event.spansDays(calendar: calendar) { allDayEvents.append(event); continue }
            guard let column = column(of: calendar.startOfDay(for: event.start)) else { continue }
            let from = Self.minutes(of: event.start, calendar: calendar)
            let to = calendar.startOfDay(for: event.end) == event.end ? 24 * 60 : Self.minutes(of: event.end, calendar: calendar)
            timed.append(Block(
                entry: Self.noBud, title: event.title, tone: .leaf, column: column, start: from, end: min(24 * 60, max(to, from + 15)),
                time: "\(Self.time(from))–\(Self.time(to % (24 * 60)))", lane: 0, lanes: 1, isDone: false, isDue: false, event: event.id,
                color: event.color
            ))
        }
        lying += oneDay.sorted { ($0.start, $0.entry.title) < ($1.start, $1.entry.title) }
        var bars: [Bar] = []
        var taken: [[ClosedRange<Int>]] = []
        for item in lying {
            let head = max(item.start, first)
            let tail = min(item.end, last)
            guard head <= tail, let from = column(of: head), let to = column(of: tail) else { continue }
            let lane = CalendarLanes.take(from...to, in: &taken)
            let entry = item.entry
            // The arrow and the flag only for a day its switch shows.
            let starts = state.shows(.when) && (entry.when.map { column(of: $0) != nil } ?? false)
            let ends = state.shows(.due) && (entry.due.map { column(of: $0) != nil } ?? false)
            let due = state.shows(.due) ? entry.due : nil
            let label: String
            if item.start == item.end {
                label = entry.title
            } else if let due, count == 1 {
                label = "\(entry.title) · day \(daysBetween(item.start, first) + 1) of \(daysBetween(item.start, item.end) + 1), due \(DayText.short(due, calendar: calendar))"
            } else if let due, due > last {
                label = "\(entry.title) → \(DayText.short(due, calendar: calendar))"
            } else if let due, ends {
                label = "\(entry.title) · due \(DayText.short(due, calendar: calendar))"
            } else {
                label = entry.title
            }
            bars.append(Bar(
                entry: entry.id, title: entry.title, label: label, tone: entry.tone, from: from, to: to, lane: lane,
                starts: starts, ends: ends, isDone: entry.isDone, isLate: ends && entry.isLate(now: now, calendar: calendar)
            ))
        }
        for event in allDayEvents {
            let covered = event.days(calendar: calendar)
            let head = max(covered.lowerBound, first)
            let tail = min(covered.upperBound, last)
            guard head <= tail, let from = column(of: head), let to = column(of: tail) else { continue }
            let lane = CalendarLanes.take(from...to, in: &taken)
            bars.append(Bar(
                entry: Self.noBud, title: event.title, label: event.title, tone: .leaf, from: from, to: to, lane: lane,
                starts: false, ends: false, isDone: false, event: event.id, color: event.color
            ))
        }
        self.bars = bars
        lanes = taken.count

        // The hours: blocks that overlap in a column share it side by side, each cluster of
        // overlapping blocks splitting the width between its lanes.
        var blocks: [Block] = []
        for column in 0..<count {
            let inColumn = timed.filter { $0.column == column }.sorted { ($0.start, $0.end, $0.title) < ($1.start, $1.end, $1.title) }
            var cluster: [(block: Block, lane: Int)] = []
            var laneEnds: [Int] = []
            var clusterEnd = Int.min
            func flush() {
                for (block, lane) in cluster {
                    blocks.append(Block(
                        entry: block.entry, title: block.title, tone: block.tone, column: block.column, start: block.start, end: block.end,
                        time: block.time, lane: lane, lanes: laneEnds.count, isDone: block.isDone, isDue: block.isDue,
                        isLate: block.isLate, event: block.event, color: block.color
                    ))
                }
                cluster = []
                laneEnds = []
            }
            for block in inColumn {
                if !cluster.isEmpty, block.start >= clusterEnd { flush() }
                let lane = laneEnds.firstIndex { $0 <= block.start } ?? laneEnds.count
                if lane == laneEnds.count { laneEnds.append(block.end) } else { laneEnds[lane] = block.end }
                cluster.append((block, lane))
                clusterEnd = max(clusterEnd, block.end)
            }
            flush()
        }
        self.blocks = blocks
        let earliest = blocks.map(\.start).min() ?? asked.first * 60
        let latest = blocks.map(\.end).max() ?? asked.last * 60
        firstHour = max(0, min(asked.first, earliest / 60))
        lastHour = min(24, max(asked.last, (latest + 59) / 60))

        let minutes = Self.minutes(of: now, calendar: calendar)
        if let column = column(of: today), minutes >= firstHour * 60, minutes <= lastHour * 60 {
            self.now = NowMark(column: column, minutes: minutes)
        } else {
            self.now = nil
        }
    }

    /// The hour labels down the left, "07:00" to the last hour but one: the last line has no
    /// room under it.
    public var hours: [String] { (firstHour..<lastHour).map { Self.time($0 * 60) } }
    public var hourCount: Int { lastHour - firstHour }

    /// The hour the hours open scrolled to: with the hours from midnight, the usual first hour,
    /// or the now line's on today; nil to open at the top.
    public var opensAtHour: Int? {
        hoursAsked.opening(nowMinutes: now?.minutes)
    }

    /// Where a minute of the day sits down the hours: 0 at the first hour's line, 1 at the last.
    public func position(ofMinutes minutes: Int) -> Double {
        let span = Double(max(1, hourCount * 60))
        return Double(minutes - firstHour * 60) / span
    }

    public func blocks(in column: Int) -> [Block] { blocks.filter { $0.column == column } }

    /// True when the moment is not midnight in the calendar's zone.
    public static func isTimed(_ date: Date, calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: date) != date
    }

    /// Minutes from the day's midnight.
    public static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// "07:00" for minutes from midnight: the board's clock, the same on every platform.
    public static func time(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}

#if canImport(SwiftUI)
extension BudStore {
    /// The day on show with its buds placed, after the threads and switches, and the events
    /// the soil last read beside them.
    public var dayPlan: CalendarDays {
        CalendarDays.day(
            containing: calendarFocus, now: now, entries: CalendarEntry.all(in: tree, calendar: calendar, repeating: repeatIndex.todos), state: calendarState,
            events: shownCalendarEvents, hours: dayHours, calendar: calendar
        )
    }

    /// The seven days of the week on show, nothing placed: the phone's strip over the day.
    public var weekDays: [CalendarDays.Day] {
        CalendarDays.weekDays(containing: calendarFocus, now: now, calendar: calendar)
    }

    /// The week on show with its buds placed.
    public var weekPlan: CalendarDays {
        CalendarDays.week(
            containing: calendarFocus, now: now, entries: CalendarEntry.all(in: tree, calendar: calendar, repeating: repeatIndex.todos), state: calendarState,
            events: shownCalendarEvents, hours: dayHours, calendar: calendar
        )
    }

    /// Today in the day page's column: every timed bud and event, whatever the calendar's switches.
    public var todayColumn: CalendarDays { dayColumn(on: today) }
}
#endif
