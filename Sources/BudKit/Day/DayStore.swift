#if canImport(SwiftUI)
import Foundation

/// The day page in the store: the day it shows, its list and Left from, and its day column, read
/// from the tree once per change. The journal lives with the store's other writes.
extension BudStore {
    static let pullFromShownKey = "pullFromShown"

    /// Midnight today: the `when` a to-do planned for today carries.
    public var today: Date { DayPlan.today(now, calendar: calendar) }

    /// Midnight of the day the day page shows: today until the page steps to another.
    public var shownDay: Date { shownStart ?? today }

    /// Where the shown day stands against today.
    public var shownKind: DayPlan.Kind { DayPlan.kind(of: shownDay, now: now, calendar: calendar) }

    /// Shows the day `day` falls on. Today is kept as no day at all, so the page follows midnight.
    public func showDay(_ day: Date) {
        let start = calendar.startOfDay(for: day)
        let next: Date? = start == today ? nil : start
        guard next != shownStart else { return }
        shownStart = next
        shownJournal = []
    }

    /// Shows the day `offset` days from the one shown, as the header's arrows and ← and → do.
    public func stepDay(by offset: Int) { showDay(DayPlan.step(shownDay, by: offset, calendar: calendar)) }

    /// Back to today, as the header's Today and T do.
    public func showToday() { showDay(today) }

    /// Today's list and Left from as the tree has them now.
    public var todayPage: DayPlan { shownStart == nil ? dayCached().page : DayPlan(tree, now: now, calendar: calendar) }

    /// The shown day's list, and Left from when it is today.
    public var shownPage: DayPlan { dayCached().page }

    /// The shown day's column of the calendar, the day page's right side.
    public var shownDayColumn: DayColumn { dayCached().column }

    /// Today's column of the calendar.
    public var todayDayColumn: DayColumn { shownStart == nil ? dayCached().column : DayColumn(todayColumn) }

    /// The page and the column of the shown day, made again when the tree or the events changed,
    /// or the minute or the day did, since the now line and the day move with them.
    private func dayCached() -> (page: DayPlan, column: DayColumn) {
        let minute = Int(now.timeIntervalSinceReferenceDate / 60), day = shownDay
        if let cached = dayCache, cached.minute == minute, cached.day == day { return (cached.page, cached.column) }
        let made = (page: DayPlan(tree, day: day, now: now, calendar: calendar), column: DayColumn(dayColumn(on: day)))
        dayCache = (minute, day, made.page, made.column)
        return made
    }

    /// The day page's column for the day `day` falls on: every timed bud and event, whatever the
    /// calendar's switches.
    func dayColumn(on day: Date) -> CalendarDays {
        CalendarDays.day(
            containing: day, now: now, entries: CalendarEntry.all(in: tree, calendar: calendar, repeating: repeatIndex.todos), state: CalendarState(),
            events: calendarEvents, calendar: calendar
        )
    }

    /// A to-do typed on today's page: in the Inbox, with no area, its `when` today.
    @discardableResult
    public func addToday(_ text: String) -> Bud? { add(text, on: today) }

    /// A to-do typed on the day page: in the Inbox, with no area, its `when` the day `day` falls
    /// on. A past day takes none.
    @discardableResult
    public func add(_ text: String, on day: Date) -> Bud? {
        guard DayPlan.kind(of: day, now: now, calendar: calendar) != .past else { return nil }
        guard let bud = add(text, todo: true, under: inboxID) else { return nil }
        setWhen(bud.id, calendar.startOfDay(for: day))
        return tree.bud(bud.id)
    }

    /// A to-do typed on the shown day's add line.
    @discardableResult
    public func addOnShownDay(_ text: String) -> Bud? { add(text, on: shownDay) }

    /// Left from's Today: the to-do's `when` becomes today. File is `move`, Drop is `trash`.
    public func planToday(_ id: UUID) { setWhen(id, today) }
}
#endif
