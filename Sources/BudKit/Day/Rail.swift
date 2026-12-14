import Foundation

/// The calendar rail at the right of every page of the day face: the day column, opened and
/// closed from the page bar or ⌘R. On the day page it follows the day the page shows; on any
/// other page it shows a day of its own, today until stepped. Pure, so a test reads it anywhere.
public enum Rail {
    /// How wide the rail is beside the page.
    public static let width: CGFloat = 320
    /// The coordinate space of the page and the rail together, where what leaves the rail is
    /// drawn.
    public static let pageSpace = "page-with-rail"
    /// The narrowest a page may get beside the rail; narrower, the rail lies over the page.
    public static let pageMinWidth: CGFloat = 520

    /// Whether the rail fits beside a page `width` wide, leaving the page its room.
    public static func fitsBeside(pageWidth width: CGFloat) -> Bool {
        width >= pageMinWidth + Self.width
    }

    /// Whether the window shows the day page: Today's row, or an area's row before it has a
    /// page of its own, with no project over either.
    public static func showsDayPage(opened: SidebarItem?, project: UUID?, page: UUID?) -> Bool {
        guard project == nil else { return false }
        switch opened {
        case .today: return true
        case .area: return page == nil
        case .inbox, .calendar, .projects, .archive, nil: return false
        }
    }

    /// The day the rail shows: the day page's shown day while that page is open, else its own
    /// day, or today when it has none.
    public static func day(followsDayPage: Bool, shownDay: Date, own: Date?, today: Date) -> Date {
        followsDayPage ? shownDay : own ?? today
    }

    /// The rail's own day once it shows the day `day` falls on: none for today, so it follows
    /// midnight.
    public static func own(showing day: Date, today: Date, calendar: Calendar) -> Date? {
        let start = calendar.startOfDay(for: day)
        return start == today ? nil : start
    }

    /// The day page's Due soon strip: the open to-dos due within seven days that the page does
    /// not already list or carry in Left from (`onPage`). None while the rail or Pull from, which
    /// has its own Due soon, is open, or on a past day, which is read only.
    public static func dueSoon(_ dueSoon: [Bud], railOpen: Bool, pullFromShown: Bool, kind: DayPlan.Kind, onPage: Set<UUID>) -> [Bud] {
        guard !railOpen, !pullFromShown, kind != .past else { return [] }
        return dueSoon.filter { !onPage.contains($0.id) }
    }

    /// The page bar toggle's day, "Mon 30".
    public static func toggleLabel(_ day: Date, calendar: Calendar) -> String {
        DayPlan.format("EEE d", day, calendar)
    }

    /// The rail head's title, "Monday 30 November".
    public static func title(_ day: Date, calendar: Calendar) -> String {
        DayPlan.format("EEEE d MMMM", day, calendar)
    }

    /// The rail head's title where the whole one does not fit, "Mon 30 Nov".
    public static func shortTitle(_ day: Date, calendar: Calendar) -> String {
        DayPlan.format("EEE d MMM", day, calendar)
    }

    /// The week strip's seven days: the week holding `day`, from the calendar's first weekday,
    /// each at midnight.
    public static func week(containing day: Date, calendar: Calendar) -> [Date] {
        let start = calendar.startOfDay(for: calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day)
        return (0..<7).map { calendar.date(byAdding: .day, value: $0, to: start) ?? start }
    }

    /// The week strip's letter for a day: "M", "T", "W".
    public static func weekdayLetter(_ day: Date, calendar: Calendar) -> String {
        calendar.veryShortWeekdaySymbols[calendar.component(.weekday, from: day) - 1].uppercased()
    }

    /// The second line of a to-do's block when it has to-dos inside: "1 of 4". Nil with none.
    public static func progress(done: Int, total: Int) -> String? {
        total > 0 ? "\(done) of \(total)" : nil
    }
}

/// Where a drag over the rail would land, read as the pointer moves: a to-do from a page made
/// time for in a slot, or a project, an area, a document or a file given a to-do in it, by
/// its name; a block moved to another slot, or a block taken off the rail onto the page, which
/// keeps its day.
public enum RailLanding: Hashable, Sendable {
    case makeTime(HourSlot, for: String? = nil)
    case move(HourSlot)
    case unschedule(day: Date)

    /// The hint beside the pointer: "Make time · 15:00, 30 min", "Make time for Contractor
    /// contracts · 17:00, 1h", or "Unschedule · stays on Monday". A block moved inside
    /// the rail shows its ghost alone.
    public func hint(calendar: Calendar) -> String? {
        switch self {
        case .makeTime(let slot, let name):
            let what = name.map { "Make time for \($0)" } ?? "Make time"
            return "\(what) · \(CalendarDays.time(slot.start)), \(Self.length(slot.length))"
        case .move:
            return nil
        case .unschedule(let day):
            return "Unschedule · stays on \(DayPlan.format("EEEE", day, calendar))"
        }
    }

    /// The hint on a touch screen while a row held from the page is over the hours: "Make time ·
    /// 15:00". Nil for anything but making time.
    public var touchHint: String? {
        guard case .makeTime(let slot, _) = self else { return nil }
        return "Make time · \(CalendarDays.time(slot.start))"
    }

    /// A length as the hint says it: "30 min", "1h", "1h30".
    public static func length(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : TodoText.length(minutes)
    }
}

extension HourSlot {
    /// The length a to-do with none of its own takes when it is dropped on the rail.
    public static let railLength = 30
}

extension DayColumn {
    /// The slot a to-do dropped `fraction` of the way down the rail lands in: the quarter hour
    /// under the pointer, its own length, or half an hour when it has none. Nil outside the
    /// hours.
    public func railSlot(atFraction fraction: Double, length: Int?) -> HourSlot? {
        slot(atFraction: fraction, length: length ?? HourSlot.railLength)
    }

    /// Where a block's body carried `minutes` down the rail lands: another slot while the
    /// pointer is on the rail, its day kept and its time taken off once it is off it. Nil for a
    /// column with no day.
    public func landing(carrying entry: Entry, by minutes: Int, onRail: Bool) -> RailLanding? {
        guard let day else { return nil }
        guard onRail else { return .unschedule(day: day) }
        return slot(moving: entry, by: minutes).map(RailLanding.move)
    }
}
