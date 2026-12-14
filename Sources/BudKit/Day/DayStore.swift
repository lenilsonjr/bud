#if canImport(SwiftUI)
import Foundation

/// The day page in the store: the day it shows, its list and Left from, and its day column, read
/// from the tree once per change. The journal lives with the store's other writes.
extension BudStore {
    static let pullFromShownKey = "pullFromShown"
    static let railOpenKey = "railOpen"

    /// Midnight of the day the day page shows: today until the page steps to another.
    public var shownDay: Date { shownStart ?? today }

    /// Where the shown day stands against today.
    public var shownKind: DayPlan.Kind { DayPlan.kind(of: shownDay, now: pageMoment, calendar: calendar) }

    /// The moment the day page reads its day against: now while it falls on `today`, else
    /// `today` itself, so the page stays on its day until `dayChanged()` moves it. A read that
    /// finds the clock past `today` asks for that move once, after the read: a view drawing
    /// the page must not change the store while it draws.
    var pageMoment: Date {
        let moment = now
        if calendar.isDate(moment, inSameDayAs: today) { return moment }
        if !dayLagAsked {
            dayLagAsked = true
            Task { @MainActor [weak self] in self?.dayChanged() }
        }
        return today
    }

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
    public var todayPage: DayPlan { shownStart == nil ? dayCached().page : DayPlan(tree, day: today, now: pageMoment, calendar: calendar) }

    /// The shown day's list, and Left from when it is today.
    public var shownPage: DayPlan { dayCached().page }

    /// The shown day's column of the calendar, the day page's right side.
    public var shownDayColumn: DayColumn { dayCached().column }

    /// The page and the column of the shown day, made again when the tree or the events changed,
    /// or the minute, the day or the hours Settings chose did, since the now line and the day
    /// move with them.
    private func dayCached() -> (page: DayPlan, column: DayColumn) {
        let minute = Int(now.timeIntervalSinceReferenceDate / 60), day = shownDay, hours = dayHours
        if let cached = dayCache, cached.minute == minute, cached.day == day, cached.column.hoursAsked == hours { return (cached.page, cached.column) }
        let made = (
            page: DayPlan(tree, day: day, now: pageMoment, calendar: calendar),
            column: DayColumn(dayColumn(on: day, hours: hours), hours: hours.range, tree: tree, kind: { self.pageKind($0) })
        )
        dayCache = (minute, day, made.page, made.column)
        return made
    }

    /// The day page's column for the day `day` falls on: every timed bud and event, whatever the
    /// calendar's switches, in `hours`, the ones Settings chose unless given.
    func dayColumn(on day: Date, hours: DayHours? = nil) -> CalendarDays {
        CalendarDays.day(
            containing: day, now: now, entries: CalendarEntry.all(in: tree, calendar: calendar, repeating: repeatIndex.todos), state: CalendarState(),
            events: calendarEvents, hours: (hours ?? dayHours).range, calendar: calendar
        )
    }

    /// The hours the day and week grids show, as Settings chose them, read again on each call.
    public var dayHours: DayHours { flags.dayHours }

    /// A to-do typed on today's page: in the Inbox, with no area, its `when` today, holding
    /// `link` when it is a linked item.
    @discardableResult
    public func addToday(_ text: String, link: URL? = nil) -> Bud? {
        dayChanged()
        return add(text, on: today, link: link)
    }

    /// A to-do typed on the day page: in the Inbox, with no area, its `when` the day `day` falls
    /// on, holding `link` when it is a linked item. A past day takes none.
    @discardableResult
    public func add(_ text: String, on day: Date, link: URL? = nil) -> Bud? {
        dayChanged()
        guard DayPlan.kind(of: day, now: today, calendar: calendar) != .past else { return nil }
        guard let bud = add(text, todo: true, under: inboxID, link: link) else { return nil }
        setWhen(bud.id, calendar.startOfDay(for: day))
        return tree.bud(bud.id)
    }

    /// A to-do typed on the shown day's add line, holding `link` when it is a linked item.
    @discardableResult
    public func addOnShownDay(_ text: String, link: URL? = nil) -> Bud? {
        dayChanged()
        return add(text, on: shownDay, link: link)
    }

    /// A to-do typed on the Inbox page's add line: in the Inbox with no `when` and no area, so
    /// it stays on that page, holding `link` when it is a linked item.
    @discardableResult
    public func addToInbox(_ text: String, link: URL? = nil) -> Bud? {
        add(text, todo: true, under: inboxID, link: link, message: "Added to the Inbox")
    }

    /// What the Inbox page lists and its row counts, `Tree.inboxWaiting`. The children's index
    /// is kept with the tree, so this reads only the Inbox.
    public var inboxList: [Bud] { tree.inboxWaiting() }

    /// Left from's Today: the to-do's `when` becomes today. File is `move`, Drop is `trash`.
    /// `landed` runs once the vault has taken it; one the vault refuses says why instead.
    public func planToday(_ id: UUID, landed: (@MainActor () -> Void)? = nil) {
        dayChanged()
        setWhen(id, today, landed: landed)
    }

    // MARK: The rail

    /// Whether the rail follows the day page's shown day: the window shows the day page.
    public var railFollowsDayPage: Bool { Rail.showsDayPage(opened: opened, project: project, page: page) }

    /// The day the rail shows: the day page's while it is open, else the rail's own, today
    /// until stepped.
    public var railDay: Date { Rail.day(followsDayPage: railFollowsDayPage, shownDay: shownDay, own: railStart, today: today) }

    /// Shows the day `day` falls on in the rail; on the day page the page walks there with it.
    public func showRailDay(_ day: Date) {
        if railFollowsDayPage { return showDay(day) }
        let next = Rail.own(showing: day, today: today, calendar: calendar)
        if next != railStart { railStart = next }
    }

    /// Steps the rail `offset` days, as its arrows do.
    public func stepRail(by offset: Int) { showRailDay(DayPlan.step(railDay, by: offset, calendar: calendar)) }

    /// Back to today in the rail, as its Today does.
    public func showRailToday() { showRailDay(today) }

    /// The rail's column: the day page's own while it is open, else the rail's day, made again
    /// when the tree, the events, the minute, the day or the hours change.
    public var railColumn: DayColumn {
        if railFollowsDayPage { return shownDayColumn }
        let minute = Int(now.timeIntervalSinceReferenceDate / 60), day = railDay, hours = dayHours
        if let cached = railCache, cached.minute == minute, cached.day == day, cached.column.hoursAsked == hours { return cached.column }
        let column = DayColumn(dayColumn(on: day, hours: hours), hours: hours.range, tree: tree, kind: { self.pageKind($0) })
        railCache = (minute, day, column)
        return column
    }

    /// The day page's Due soon strip, under Left from while the rail is closed.
    /// The iPhone has no rail yet, so the choice made elsewhere does not hide it there.
    public var dueSoonStrip: [Bud] {
        let page = shownPage
        return Rail.dueSoon(
            pullFrom.dueSoon, railOpen: railOpen && !Self.isPhone, pullFromShown: pullFromShown, kind: shownKind,
            onPage: Set(page.list.map(\.id) + page.leftFrom.map(\.id))
        )
    }

    /// Whether this is an iPhone, which has no rail yet.
    nonisolated static var isPhone: Bool { platformSource == "iphone" }
}
#endif
