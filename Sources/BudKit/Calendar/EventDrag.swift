import Foundation

/// Where an event's two ends stand: what a drag of its block, row or bar would write.
public struct EventEnds: Hashable, Sendable {
    public var start: Date
    public var end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    /// The slot a block at these ends takes in the hours, where the block in hand is drawn: never
    /// under a quarter hour, as an event's block is not.
    public func slot(calendar: Calendar) -> HourSlot {
        let minutes = Int((end.timeIntervalSince(start) / 60).rounded())
        return HourSlot(day: calendar.startOfDay(for: start), start: CalendarDays.minutes(of: start, calendar: calendar), length: max(HourSlot.step, minutes))
    }
}

/// An event's row on the month grid, or its bar in the week's all-day row, in hand: which
/// event, where the pointer is, the day it was picked up on and the day under the pointer, nil
/// off the grid. Both ends move by the whole days from one to the other.
public struct EventDrag: Equatable, Sendable {
    public var event: String
    public var point: CGPoint
    public var from: Date
    public var over: Date?

    public init(event: String, point: CGPoint = .zero, from: Date, over: Date? = nil) {
        self.event = event
        self.point = point
        self.from = from
        self.over = over
    }

    /// Whole days from the day it was picked up on to the one under the pointer; nil off the grid.
    public func days(calendar: Calendar) -> Int? {
        over.map { DateKey.days(from: from, to: $0, calendar: calendar) }
    }
}

extension CalendarEvent {
    /// Its ends as they stand.
    public var ends: EventEnds { EventEnds(start: start, end: end) }

    /// The ends whole `days` and `minutes` on, the length kept: the start kept within
    /// `bounds`, minutes of the day it lands on, so the block stays in the hours drawn. A move
    /// of no days and no minutes gives the ends it has, whatever the bounds.
    public func ends(byDays days: Int, minutes: Int, within bounds: ClosedRange<Int> = 0...(24 * 60), calendar: Calendar) -> EventEnds {
        guard days != 0 || minutes != 0 else { return ends }
        let length = end.timeIntervalSince(start)
        let from = CalendarDays.minutes(of: start, calendar: calendar)
        let last = max(bounds.lowerBound, bounds.upperBound - Int((length / 60).rounded(.up)))
        let at = min(max(bounds.lowerBound, from + minutes), last)
        let landed = DateKey.moved(start, byDays: days, calendar: calendar).addingTimeInterval(TimeInterval((at - from) * 60))
        return EventEnds(start: landed, end: landed.addingTimeInterval(length))
    }

    /// The ends its block's bottom edge gives once pulled `minutes` down: the start kept, the
    /// length snapped to the quarter hour as a to-do's is, never under one, and the end kept a
    /// quarter before the next midnight, as a drop on the hours keeps its start: an event from
    /// midnight to midnight would read back as all day. A pull shorter than half a quarter
    /// changes nothing.
    public func ends(stretching minutes: Int, calendar: Calendar) -> EventEnds {
        guard HourSlot.snapped(minutes) != 0 else { return ends }
        let length = Int((end.timeIntervalSince(start) / 60).rounded())
        let pulled = start.addingTimeInterval(TimeInterval(HourSlot.stretched(length, by: minutes) * 60))
        let day = calendar.startOfDay(for: start)
        let last = calendar.date(byAdding: .minute, value: 24 * 60 - HourSlot.step, to: day) ?? pulled
        return EventEnds(start: start, end: max(min(pulled, last), start.addingTimeInterval(TimeInterval(HourSlot.step * 60))))
    }

    /// The ends whole `days` on, each keeping its time of day: a timed event keeps its hours,
    /// an all-day one moves by whole days at both ends.
    public func ends(shiftedByDays days: Int, calendar: Calendar) -> EventEnds {
        EventEnds(start: DateKey.moved(start, byDays: days, calendar: calendar), end: DateKey.moved(end, byDays: days, calendar: calendar))
    }

    /// The event drawn at new ends, everything else as it was.
    public func with(_ ends: EventEnds) -> CalendarEvent {
        var moved = self
        moved.start = ends.start
        moved.end = ends.end
        return moved
    }

    /// The event Bud writes to move it to `ends`, its other fields as read; nil when the ends
    /// are the ones it has.
    public func change(to ends: EventEnds) -> CalDAV.Event? {
        guard ends != self.ends else { return nil }
        var event = CalDAV.Event(self)
        event.start = ends.start
        event.end = ends.end
        return event
    }
}

extension EventEditText {
    public static func moved(_ title: String) -> String { "Moved \u{201C}\(title)\u{201D}" }
}

extension CalendarDays {
    /// The whole days an all-day bar dragged `width` points across columns `columnWidth` wide
    /// moves by: its first column lands inside the days shown, so a drag past the row's edge
    /// stops at the first or last day.
    public func days(shifting bar: Bar, by width: CGFloat, columnWidth: CGFloat) -> Int {
        guard columnWidth > 0, !days.isEmpty else { return 0 }
        let across = Int((width / columnWidth).rounded())
        return min(days.count - 1, max(0, bar.from + across)) - bar.from
    }

    /// The ends an event's block gives once its body is dragged by `translation` over columns
    /// `columnWidth` wide with `perMinute` points a minute down: whole columns across, kept
    /// inside the days shown; the minutes by the quarter hour, as a to-do's block moves; the
    /// length kept. A drag of less than half a column and half a quarter changes nothing.
    public func ends(moving event: CalendarEvent, from block: Block, by translation: CGSize, columnWidth: CGFloat, perMinute: CGFloat) -> EventEnds? {
        guard columnWidth > 0, perMinute > 0, !days.isEmpty else { return nil }
        let across = Int((translation.width / columnWidth).rounded())
        let column = min(days.count - 1, max(0, block.column + across))
        let minutes = HourSlot.snapped(Int((translation.height / perMinute).rounded()))
        return event.ends(byDays: column - block.column, minutes: minutes, calendar: calendar)
    }
}

extension DayColumn {
    /// The ends an event's block gives once its body is dragged `minutes` down the column: the
    /// minutes by the quarter hour, the start kept inside the hours drawn, the length kept.
    public func ends(moving event: CalendarEvent, by minutes: Int) -> EventEnds {
        event.ends(byDays: 0, minutes: HourSlot.snapped(minutes), within: (firstHour * 60)...(lastHour * 60), calendar: calendar)
    }
}

extension MonthGrid {
    /// The month as it would stand with the event in hand dropped where it is: moved by the
    /// whole days carried. Itself while the pointer is off the grid.
    public func moving(_ drag: EventDrag) -> MonthGrid {
        guard let days = drag.days(calendar: month.calendar), let event = events.first(where: { $0.id == drag.event }) else { return self }
        return placing(drag.event, at: event.ends(shiftedByDays: days, calendar: month.calendar))
    }

    /// The month with one event drawn at `ends`, the rest as they are.
    public func placing(_ id: String, at ends: EventEnds) -> MonthGrid {
        MonthGrid(month: month, entries: entries, state: state, events: events.map { $0.id == id ? $0.with(ends) : $0 })
    }

    /// The rows the event `id` would take in one cell of `preview`, the month with it moved:
    /// every cell it covers there, including the ones it covers already, once it has moved at
    /// all; none while it stands where it is. The grid's own list is not cut to the room a
    /// cell has, so a cell whose rows are full still shows where it lands.
    public func eventLanding(_ id: String, in preview: MonthGrid, row: Int, column: Int) -> [EventItem] {
        guard preview.events.first(where: { $0.id == id }) != events.first(where: { $0.id == id }) else { return [] }
        return preview.events(row: row, column: column).filter { $0.event == id }
    }

    /// The day the event in hand would start on; nil off the grid or for an event the grid
    /// does not hold.
    public func landing(_ drag: EventDrag) -> Date? {
        guard let days = drag.days(calendar: month.calendar), let event = events.first(where: { $0.id == drag.event }) else { return nil }
        return month.calendar.startOfDay(for: DateKey.moved(event.start, byDays: days, calendar: month.calendar))
    }
}

extension SourceStore {
    /// The event to write over `item` to move it to `ends`, its other fields as read. Nil when
    /// this device cannot change it, a repeat or a calendar it cannot write, or when the ends
    /// are the ones it has: such a drop writes nothing.
    public func moving(_ item: CalendarEvent, to ends: EventEnds) -> CalDAV.Event? {
        guard canEdit(item) else { return nil }
        return item.change(to: ends)
    }
}
