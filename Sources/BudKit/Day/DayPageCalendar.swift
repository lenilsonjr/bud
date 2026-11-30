#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The day's calendar beside today's page: the hours, with today's to-dos that have a time
/// placed in them, drawn with the Calendar view's own hours.
struct DayPageCalendar: View {
    @ObservedObject var store: BudStore

    static let width: CGFloat = 300

    var body: some View {
        let tree = store.tree
        let entries = CalendarEntry.all(in: tree, calendar: store.calendar).filter { tree.bud($0.id)?.isTodo == true }
        let plan = CalendarDays.day(containing: store.now, now: store.now, entries: entries, state: store.calendarState, calendar: store.calendar)
        VStack(alignment: .leading, spacing: 0) {
            Text("Calendar")
                .textRole(.cardTitle)
                .foregroundStyle(Theme.text2)
                .padding(.horizontal, 20)
                .padding(.top, 40)
                .padding(.bottom, 12)
            HoursView(plan: plan, gutter: 44, labelInset: 20)
        }
        .background(Theme.canvas)
    }
}
#endif
