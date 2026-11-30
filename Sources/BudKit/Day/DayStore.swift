#if canImport(SwiftUI)
import Foundation

/// Today's page in the store: its list and Left from, and its day column, read from the tree
/// once per change. The journal lives with the store's other writes.
extension BudStore {
    static let pullFromShownKey = "pullFromShown"

    /// Midnight today: the `when` a to-do planned for today carries.
    public var today: Date { DayPlan.today(now, calendar: calendar) }

    /// Today's list and Left from as the tree has them now.
    public var todayPage: DayPlan { todayCached().page }

    /// Today's column of the calendar, the day page's right side.
    public var todayDayColumn: DayColumn { todayCached().column }

    /// The page and the column, made again when the tree or the events changed, or the minute
    /// did, since the now line and the day move with it.
    private func todayCached() -> (page: DayPlan, column: DayColumn) {
        let minute = Int(now.timeIntervalSinceReferenceDate / 60)
        if let cached = dayCache, cached.minute == minute { return (cached.page, cached.column) }
        let made = (page: DayPlan(tree, now: now, calendar: calendar), column: DayColumn(todayColumn))
        dayCache = (minute, made.page, made.column)
        return made
    }

    /// A to-do typed on today's page: in the Inbox, with no area, its `when` today.
    @discardableResult
    public func addToday(_ text: String) -> Bud? {
        guard let bud = add(text, todo: true, under: inboxID) else { return nil }
        setWhen(bud.id, today)
        return tree.bud(bud.id)
    }

    /// Left from's Today: the to-do's `when` becomes today. File is `move`, Drop is `trash`.
    public func planToday(_ id: UUID) { setWhen(id, today) }
}
#endif
