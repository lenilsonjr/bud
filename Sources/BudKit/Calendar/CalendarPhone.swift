import Foundation

/// How the Calendar page fits a phone's width: what the head's first row carries, what one swipe
/// steps, how a narrow month cell draws its buds and how many small months a row of the year
/// holds. Pure, so a test reads it on any platform; the Mac and the iPad read none of it.
public enum CalendarPhone {
    /// A control on the compact head's first row, in its order.
    public enum Control: Hashable, Sendable {
        case title
        /// The custom range's length beside the title, which opens the picker again.
        case length
        case previous
        case next
        case today
        /// New to-do for the calendar's day. The phone's page bar has Capture, which plants in
        /// the Inbox with no day, so the row keeps it, as a glyph.
        case newTodo
    }

    /// The first row of the compact head for `range`: the title, the length in a custom range,
    /// the two arrows, Today and New to-do. The range segments and the layout switch are the
    /// second row.
    public static func titleRow(for range: CalendarRange) -> [Control] {
        var row: [Control] = [.title]
        if range == .custom { row.append(.length) }
        row += [.previous, .next, .today, .newTodo]
        return row
    }

    /// The title on a phone's head: the day's with its weekday and month short, "Tue, 3 Nov
    /// 2026", which fits beside the controls; every other range's as the Mac reads it.
    public static func title(for range: CalendarRange, date: Date, custom: CustomRange? = nil, calendar: Calendar = .current) -> String {
        guard range == .day else { return range.title(for: date, custom: custom, calendar: calendar) }
        return DayText.formatter(format: "EEE, d MMM yyyy", calendar: calendar).string(from: date)
    }

    /// The range a swipe across the grid steps by: on a phone the week shows one day's hours
    /// under its strip, so a swipe steps that day; every other range steps by itself.
    public static func swipeStep(for range: CalendarRange, compact: Bool) -> CalendarRange {
        compact && range == .week ? .day : range
    }

    /// The layout switch on the compact head: one button that turns to the other layout, its
    /// symbol the layout it turns to.
    public static func layoutSwitch(from layout: CalendarLayout) -> (to: CalendarLayout, symbol: String, label: String) {
        switch layout {
        case .calendar: return (.timeline, "calendar.day.timeline.left", "Switch to the timeline")
        case .timeline: return (.calendar, "calendar", "Switch to the calendar")
        }
    }

    /// How many small months a row of the year holds on a phone `width` points wide: two where
    /// two fit with the page's margins and the gap between them, else one.
    public static func yearColumns(fitting width: Double) -> Int {
        width - 2 * yearMargin - yearGap >= 2 * smallMonthWidth ? 2 : 1
    }

    /// The year's side margin, the gap between two months, and the narrowest a small month
    /// reads at: seven days of a number's width each.
    public static let yearMargin: Double = 24
    public static let yearGap: Double = 24
    public static let smallMonthWidth: Double = 140
}

/// How a month cell draws its buds and events: a line each where the column has room for a
/// title, else a dot each for up to three, else their count.
public enum MonthCellForm: Equatable, Sendable {
    case lines
    case dots(Int)
    case count(Int)

    /// The narrowest column that keeps its lines.
    public static let lineWidth: Double = 48
    /// The most dots a narrow cell draws before it counts instead.
    public static let maxDots = 3

    /// The form for a column `width` points wide holding `things` buds and events, the ones the
    /// row's lanes have no room for among them.
    public static func form(columnWidth width: Double, things: Int) -> MonthCellForm {
        if width >= lineWidth { return .lines }
        return things <= maxDots ? .dots(things) : .count(things)
    }
}
