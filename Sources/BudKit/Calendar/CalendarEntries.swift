import Foundation

/// The colour a thread draws in: one of the palette's four accents, by the thread's place under
/// the centre. The tokens stay in `Palette`; this only names which pair a thread gets.
public enum ThreadTone: String, CaseIterable, Codable, Sendable {
    case leaf, amethyst, pistil, rose

    /// The accent and its soft fill, as the palette has them.
    public var tone: Tone {
        switch self {
        case .leaf: return Palette.leaf
        case .amethyst: return Palette.amethyst
        case .pistil: return Palette.pistil
        case .rose: return Palette.rose
        }
    }

    public var soft: Tone {
        switch self {
        case .leaf: return Palette.leafSoft
        case .amethyst: return Palette.amethystSoft
        case .pistil: return Palette.pistilSoft
        case .rose: return Palette.roseSoft
        }
    }

    /// The tone of the thread at `index` under the centre: the four accents in turn, then again.
    public static func at(_ index: Int) -> ThreadTone {
        allCases[((index % allCases.count) + allCases.count) % allCases.count]
    }
}

/// A thread: a top-level branch of the centre bud, with the colour its buds draw in.
public struct CalendarThread: Hashable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let tone: ThreadTone

    /// Every thread under Everything in its order, coloured in turn, then the Inbox when it
    /// holds a to-do with a day.
    public static func list(in tree: Tree) -> [CalendarThread] {
        let roots = tree.children(of: rootID)
        let threads = roots.enumerated().map { index, bud in
            CalendarThread(id: bud.id, title: bud.text, tone: .at(index))
        }
        let dated = tree.walk(under: inboxID).contains { $0.isTodo && ($0.when != nil || $0.due != nil) }
        return dated ? threads + [inbox(after: roots.count)] : threads
    }

    /// The Inbox as a thread, in the tone next in turn after `count` threads.
    static func inbox(after count: Int) -> CalendarThread {
        CalendarThread(id: inboxID, title: "Inbox", tone: .at(count))
    }
}

/// A bud the calendar can draw: its thread, its dates as days, and what the switches read.
public struct CalendarEntry: Hashable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    /// The top-level branch it sits under; the bud itself when it is one.
    public let thread: UUID
    public let tone: ThreadTone
    /// Midnight of the scheduled day and of the due day, in the calendar's zone.
    public let when: Date?
    public let due: Date?
    /// The moments as the bud carries them, with their time of day: what the Day and Week
    /// views place by the hour.
    public let whenAt: Date?
    public let dueAt: Date?
    public let isDone: Bool
    /// Stamped by a trigger: its `from` key starts with `tpl/`.
    public let isRoutine: Bool
    /// How long it takes, in minutes: where a block with a scheduled time and no due time ends.
    public var length: Int? = nil

    /// True when its due moment has passed and it is still open: a due day before today, a due
    /// time before now. A scheduled moment that has passed is never late.
    public func isLate(now: Date, calendar: Calendar = .current) -> Bool {
        guard !isDone, let dueAt else { return false }
        return CalendarDays.isTimed(dueAt, calendar: calendar) ? dueAt < now : calendar.startOfDay(for: dueAt) < calendar.startOfDay(for: now)
    }

    /// Every bud under Everything with a day to show, in reading order, from one walk of the
    /// tree: a bud reads after its thread, so the thread in hand is the one it sits under. A
    /// routine without a date shows on the day its trigger stamped it for, read from its key.
    public static func all(in tree: Tree, calendar: Calendar = .current, repeating: Set<UUID> = []) -> [CalendarEntry] {
        var out: [CalendarEntry] = []
        var thread: CalendarThread?
        var index = -1
        let children = tree.childIndex()
        for bud in tree.walk(under: rootID, index: children) {
            if bud.parent == rootID {
                index += 1
                thread = CalendarThread(id: bud.id, title: bud.text, tone: .at(index))
            }
            guard let thread else { continue }
            if let entry = entry(bud, thread: thread, calendar: calendar, repeating: repeating) { out.append(entry) }
        }
        // The Inbox's to-dos, an hour planted from the calendar among them, under the Inbox.
        let inbox = CalendarThread.inbox(after: (children[rootID] ?? []).count)
        for bud in tree.walk(under: inboxID, index: children) where bud.isTodo {
            if let entry = entry(bud, thread: inbox, calendar: calendar, repeating: repeating) { out.append(entry) }
        }
        return out
    }

    /// A bud's entry under its thread; nil when it has no day.
    private static func entry(_ bud: Bud, thread: CalendarThread, calendar: Calendar, repeating: Set<UUID>) -> CalendarEntry? {
        let routine = bud.from?.hasPrefix("tpl/") ?? false || repeating.contains(bud.id)
        var whenAt = bud.when
        if routine, whenAt == nil, bud.due == nil, let stamped = bud.from.flatMap(Tree.stampOccurrence) {
            whenAt = stamped
        }
        let when = whenAt.map { calendar.startOfDay(for: $0) }
        let due = bud.due.map { calendar.startOfDay(for: $0) }
        guard when != nil || due != nil else { return nil }
        return CalendarEntry(
            id: bud.id, title: bud.text, thread: thread.id, tone: thread.tone,
            when: when, due: due, whenAt: whenAt, dueAt: bud.due, isDone: bud.isDone, isRoutine: routine, length: bud.length
        )
    }
}

/// A bud with two days shown: a bar from the earlier to the later, whichever is which.
public struct CalendarSpan: Equatable, Sendable {
    public let entry: CalendarEntry
    public let start: Date
    public let end: Date

    /// The spans among `entries` under the state's switches, longer first, then by start and
    /// title, so the long ones keep the top lanes wherever they are laid.
    public static func list(in entries: [CalendarEntry], state: CalendarState) -> [CalendarSpan] {
        entries.compactMap { entry in
            let dates = state.dates(of: entry)
            guard let start = dates.min(), let end = dates.max(), start < end else { return nil }
            return CalendarSpan(entry: entry, start: start, end: end)
        }.sorted { a, b in
            let (la, lb) = (a.end.timeIntervalSince(a.start), b.end.timeIntervalSince(b.start))
            if la != lb { return la > lb }
            return (a.start, a.entry.title) < (b.start, b.entry.title)
        }
    }
}

/// The lanes of a row, each the column ranges it has taken.
public enum CalendarLanes {
    /// The first lane with nothing over `columns`, with the range taken in it; a new lane when
    /// every one is crossed.
    public static func take(_ columns: ClosedRange<Int>, in taken: inout [[ClosedRange<Int>]]) -> Int {
        var lane = 0
        while taken.indices.contains(lane) && taken[lane].contains(where: { $0.overlaps(columns) }) { lane += 1 }
        if lane == taken.count { taken.append([]) }
        taken[lane].append(columns)
        return lane
    }
}

/// The month grid with its buds placed: a bud with two days is a bar from one to the other,
/// cut at each week's end and continued on the next row; a bud with one day is an item in
/// that day's cell. Bars stack in lanes so none covers another; items sit below the lanes.
public struct MonthGrid: Equatable, Sendable {
    /// One week's piece of a bar.
    public struct Bar: Hashable, Identifiable, Sendable {
        public let entry: UUID
        public let title: String
        public let tone: ThreadTone
        public let row: Int
        /// The first and last column it covers, inclusive.
        public let from: Int
        public let to: Int
        /// Which lane of the row it takes, 0 at the top.
        public let lane: Int
        /// True where the bud's scheduled day is: the piece draws an arrow.
        public let starts: Bool
        /// The due day, when it falls in this piece: the piece draws a flag and says "due 4 Dec".
        public let dueLabel: String?
        public let isDone: Bool
        /// True when the due day falls in this piece and has passed with the bud open.
        public let isLate: Bool
        /// The end of this piece the scheduled day sits at, when it is in this piece: the handle
        /// there drags `when`. Nil where the piece's ends are only the week's edges.
        public let whenEnd: End?
        /// The end the due day sits at, when it is in this piece: the handle there drags `due`.
        public let dueEnd: End?

        /// Which end of a piece a day sits at. A bar runs from the earlier day to the later, so
        /// a due before its when sits at the leading end.
        public enum End: Hashable, Sendable { case leading, trailing }

        public var id: String { "\(entry)-\(row)" }
        public var columns: Int { to - from + 1 }
        public func covers(_ column: Int) -> Bool { column >= from && column <= to }

        /// The day at one end of the piece, when or due, whichever sits there; nil for an end
        /// that is only the week's edge, which drags nothing.
        public func key(at end: End) -> DateKey? {
            if whenEnd == end { return .when }
            if dueEnd == end { return .due }
            return nil
        }
    }

    /// A bud on one day.
    public struct Item: Hashable, Identifiable, Sendable {
        public let entry: UUID
        public let title: String
        public let tone: ThreadTone
        public let row: Int
        public let column: Int
        public let isDone: Bool
        /// True when the day shown is the due day, false for the scheduled one.
        public let isDue: Bool
        /// True when the day shown is a due day that has passed with the bud open.
        public var isLate = false

        public var id: String { "\(entry)-\(isDue ? "due" : "when")" }
    }

    /// A calendar event on one day of the grid, read only: one per day it covers.
    public struct EventItem: Hashable, Identifiable, Sendable {
        public let event: String
        public let title: String
        /// "09:30" for a timed event on the day it starts; nil for all day or a day it runs on into.
        public let time: String?
        public let row: Int
        public let column: Int
        /// The event's calendar colour, which tints it; nil draws it in the neutral tone.
        public var color: String? = nil

        public var id: String { "\(event)-\(row)-\(column)" }
    }

    public let month: CalendarMonth
    public let bars: [Bar]
    public let items: [Item]
    /// How many lanes each row's bars take, so the cells leave room above their items.
    public let lanes: [Int]
    /// What was placed and under which switches, kept so a drag's preview is built from them
    /// without another walk of the tree.
    public let entries: [CalendarEntry]
    public let state: CalendarState
    /// The calendar events on the grid, by day, timed ones in order of their start.
    public let events: [CalendarEvent]
    /// The events by cell, `[row][column]`, made once with the grid.
    public let eventCells: [[[EventItem]]]

    /// The month as it would stand with a drag dropped where it is: the bud in hand placed with
    /// its day on the one under the pointer. Itself while the pointer is off the grid.
    public func moving(_ drag: CalendarDrag) -> MonthGrid {
        guard drag.over != nil else { return self }
        return MonthGrid(month: month, entries: entries.moving(drag, calendar: month.calendar), state: state, events: events)
    }

    /// Places the entries the state shows on the month, and the calendar events on their days.
    public init(month: CalendarMonth, entries: [CalendarEntry], state: CalendarState, events: [CalendarEvent] = []) {
        self.month = month
        self.entries = entries
        self.state = state
        self.events = events
        let calendar = month.calendar
        var eventCells = Array(repeating: Array(repeating: [EventItem](), count: CalendarMonth.columns), count: CalendarMonth.rows)
        let lastDay = calendar.date(byAdding: .day, value: -1, to: month.gridEnd) ?? month.gridStart
        for event in events {
            let days = event.days(calendar: calendar)
            var day = max(days.lowerBound, month.gridStart)
            while day <= min(days.upperBound, lastDay) {
                if let cell = month.cell(of: day) {
                    let time = !event.isAllDay && day == days.lowerBound ? CalendarDays.time(CalendarDays.minutes(of: event.start, calendar: calendar)) : nil
                    eventCells[cell.row][cell.column].append(EventItem(
                        event: event.id, title: event.title, time: time, row: cell.row, column: cell.column, color: event.color))
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        self.eventCells = eventCells
        var bars: [Bar] = []
        var items: [Item] = []
        // The columns each lane of each row has taken, so a new piece finds the first free lane.
        var taken: [[[ClosedRange<Int>]]] = Array(repeating: [], count: CalendarMonth.rows)
        var lanes = Array(repeating: 0, count: CalendarMonth.rows)

        // Longer bars first, so the long ones keep the top lanes across rows.
        let shown = entries.filter(state.shows)
        let spans = CalendarSpan.list(in: shown, state: state)
        for span in spans {
            let first = max(span.start, month.gridStart)
            let last = min(span.end, calendar.date(byAdding: .day, value: -1, to: month.gridEnd) ?? month.gridStart)
            guard first <= last, let head = month.cell(of: first), let tail = month.cell(of: last) else { continue }
            for row in head.row...tail.row {
                let from = row == head.row ? head.column : 0
                let to = row == tail.row ? tail.column : CalendarMonth.columns - 1
                let lane = CalendarLanes.take(from...to, in: &taken[row])
                lanes[row] = max(lanes[row], lane + 1)
                let piece = month.weeks[row][from].date...month.weeks[row][to].date
                let whenHere = span.entry.when.map(piece.contains) ?? false
                let dueHere = span.entry.due.map(piece.contains) ?? false
                bars.append(Bar(
                    entry: span.entry.id, title: span.entry.title, tone: span.entry.tone, row: row, from: from, to: to, lane: lane,
                    starts: whenHere,
                    dueLabel: dueHere ? "due \(DayText.short(span.entry.due!, calendar: calendar))" : nil,
                    isDone: span.entry.isDone,
                    isLate: dueHere && state.shows(.due) && span.entry.isLate(now: month.now, calendar: calendar),
                    whenEnd: whenHere ? (span.entry.when == span.start ? .leading : .trailing) : nil,
                    dueEnd: dueHere ? (span.entry.due == span.end ? .trailing : .leading) : nil
                ))
            }
        }
        let spanned = Set(spans.map(\.entry.id))
        for entry in shown where !spanned.contains(entry.id) {
            // One day, or both dates on the same day: the due day wins the flag.
            let dates = state.dates(of: entry)
            guard let day = dates.first, let cell = month.cell(of: day) else { continue }
            let isDue = state.shows(.due) && entry.due == day
            let isLate = isDue && entry.isLate(now: month.now, calendar: calendar)
            items.append(Item(
                entry: entry.id, title: entry.title, tone: entry.tone, row: cell.row, column: cell.column, isDone: entry.isDone, isDue: isDue, isLate: isLate
            ))
        }
        self.bars = bars
        self.items = items.sorted { ($0.row, $0.column, $0.title) < ($1.row, $1.column, $1.title) }
        self.lanes = lanes
    }

    /// The calendar events in one cell, in order of their start.
    public func events(row: Int, column: Int) -> [EventItem] {
        eventCells.indices.contains(row) && eventCells[row].indices.contains(column) ? eventCells[row][column] : []
    }

    /// What one cell has room to list under the bars it shows, when it has `fits` lanes: the
    /// buds first, then the events, and how many bars, buds and events the "+2 more" stands for.
    /// Nothing is left out without being counted.
    public func contents(row: Int, column: Int, fitting fits: Int) -> (items: [Item], events: [EventItem], more: Int) {
        let items = items(row: row, column: column), events = events(row: row, column: column)
        let bars = overflow(row: row, column: column, fitting: fits)
        // One line per lane the bars leave free, and the item room every cell keeps.
        let lines = max(0, fits - min(lanes[row], fits)) + 1
        let crowded = bars > 0 || items.count + events.count > lines
        let room = crowded ? max(0, lines - 1) : lines
        let shownItems = Array(items.prefix(room))
        let shownEvents = Array(events.prefix(room - shownItems.count))
        return (shownItems, shownEvents, bars + items.count - shownItems.count + events.count - shownEvents.count)
    }

    /// The items in one cell, in title order.
    public func items(row: Int, column: Int) -> [Item] {
        items.filter { $0.row == row && $0.column == column }
    }

    public func bars(inRow row: Int) -> [Bar] {
        bars.filter { $0.row == row }
    }

    /// The bars of a row the cells have room for: the first `fits` lanes.
    public func bars(inRow row: Int, fitting fits: Int) -> [Bar] {
        bars.filter { $0.row == row && $0.lane < fits }
    }

    /// How many bars cross a cell below the lanes it has room for: the "+2 more" in that cell.
    public func overflow(row: Int, column: Int, fitting fits: Int) -> Int {
        bars.filter { $0.row == row && $0.lane >= fits && $0.covers(column) }.count
    }
}
