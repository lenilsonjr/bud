#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The week: the seven days across the top, today's number in a leaf circle; the all-day row
/// under them, its bars running across the columns they cover; the hours below, with each
/// day's blocks in its column, the weekend tinted, and the now line across today's column.
struct WeekView: View {
    let plan: CalendarDays
    /// The store a to-do dropped on the hours, or a block's edge pulled, writes to; nil to read only.
    var store: BudStore? = nil
    /// The event bar in hand, the whole days it is carried and the column it was picked up
    /// from; kept while its move is written.
    @State private var shifting: (event: String, days: Int, from: Int)? = nil
    /// True while a bar's move is being written, so the bar stays where it lands meanwhile.
    @State private var writing = false
    /// Told while a bar is in hand, so the calendar does not page under it.
    @Environment(\.calendarCarry) private var carryMark
    @GestureState private var holding = false

    /// The board's measures: the hour labels' column, the day's so the "All day" eyebrow fits
    /// before Monday's bars, and the day heads' height.
    static let gutter: CGFloat = DayView.gutter
    static let headHeight: CGFloat = 52

    var body: some View {
        VStack(spacing: 0) {
            heads
            allDay
            HoursView(plan: plan, gutter: Self.gutter, labelInset: 12, store: store)
        }
        .background(Theme.surface)
        .accessibilityIdentifier("calendar-week")
    }

    private var heads: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: Self.gutter)
            ForEach(plan.days, id: \.date) { day in
                VStack(alignment: .leading, spacing: 1) {
                    Text(day.weekday)
                        .textStyle(TextStyle(typeface: .text, size: 10, weight: 700, tracking: 1.2))
                        .foregroundStyle(day.isToday ? Theme.leaf : Theme.text3)
                    Text("\(day.number)")
                        .textStyle(TextStyle(typeface: .text, size: 14, weight: 600))
                        .foregroundStyle(day.isToday ? Theme.onLeaf : Theme.text)
                        .frame(width: 24, height: 24)
                        .background(day.isToday ? Theme.leaf : .clear, in: Circle())
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(day.isToday ? "Today, \(day.weekday) \(day.number)" : "\(day.weekday) \(day.number)")
            }
        }
        .frame(height: Self.headHeight)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    /// The bars over the columns they cover, in their lanes; the row grows with the lanes.
    private var allDay: some View {
        let height = max(AllDayRow.minHeight, 12 + CGFloat(plan.lanes) * AllDayRow.laneHeight)
        return GeometryReader { geo in
            let columnWidth = (geo.size.width - Self.gutter) / CGFloat(plan.days.count)
            ZStack(alignment: .topLeading) {
                Text("All day")
                    .textRole(.eyebrow)
                    .foregroundStyle(Theme.text3)
                    .offset(x: 12, y: 8)
                ForEach(plan.bars) { bar in
                    AllDayBar(bar: bar)
                        .eventMenu(bar.event, store: store)
                        .frame(width: CGFloat(bar.columns) * columnWidth - 2 * AllDayRow.inset, height: AllDayRow.barHeight)
                        .opacity(bar.event != nil && shifting?.event == bar.event ? DayColumnView.liftedOpacity : 1)
                        .gesture(shift(bar, columnWidth: columnWidth), including: carries(bar) ? .all : .subviews)
                        .offset(x: Self.gutter + CGFloat(bar.from) * columnWidth + AllDayRow.inset, y: 6 + CGFloat(bar.lane) * AllDayRow.laneHeight)
                }
                // The bar in hand where it would land, whole days on.
                if let shifting, shifting.days != 0, let bar = plan.bars.first(where: { $0.event == shifting.event }) {
                    AllDayBar(bar: bar)
                        .overlay(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous).stroke(Theme.leaf, lineWidth: 1.5))
                        .frame(width: CGFloat(bar.columns) * columnWidth - 2 * AllDayRow.inset, height: AllDayRow.barHeight)
                        .offset(
                            x: Self.gutter + CGFloat(shifting.from + shifting.days) * columnWidth + AllDayRow.inset,
                            y: 6 + CGFloat(bar.lane) * AllDayRow.laneHeight
                        )
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("All day")
        .onChange(of: holding) { _, now in
            // A drag cancelled before it lets go leaves nothing in hand.
            if !now && !writing { shifting = nil }
            carryMark?.active = now
        }
    }

    /// Whether a bar drags: an event this device can change.
    private func carries(_ bar: CalendarDays.Bar) -> Bool {
        guard let store, let event = bar.event else { return false }
        return store.carriesEvent(event)
    }

    /// The drag on an event's bar: whole days across the columns while it moves, its first
    /// day kept inside the week; both ends moved by them when it lets go, and nothing when it
    /// lets go where it was.
    private func shift(_ bar: CalendarDays.Bar, columnWidth: CGFloat) -> some Gesture {
        func days(_ value: DragGesture.Value) -> Int {
            plan.days(shifting: bar, by: value.translation.width, columnWidth: columnWidth)
        }
        return BlockCarry.gesture(in: .local, holding: $holding) { value in
            guard let event = bar.event else { return }
            shifting = (event, days(value), bar.from)
        } ended: { value in
            shifting = nil
            guard let store, let id = bar.event, let event = store.calendarEventsByID[id] else { return }
            let moved = days(value)
            guard moved != 0 else { return }
            shifting = (id, moved, bar.from)
            writing = true
            Task {
                await store.moveEvent(id, to: event.ends(shiftedByDays: moved, calendar: plan.calendar))
                writing = false
                if shifting?.event == id { shifting = nil }
            }
        }
    }
}

/// The week on a phone: the seven days across the width, as the week's heads draw them, today's
/// number in the leaf circle and the chosen day's on the leaf's fill; under the strip the chosen
/// day, its all-day row and its hours, as the day draws them. A tap on a day chooses it.
struct PhoneWeekView: View {
    /// The week on show, for its seven days.
    let week: CalendarDays
    /// The chosen day with its buds placed.
    let day: CalendarDays
    @ObservedObject var store: BudStore

    static let stripHeight: CGFloat = 56

    var body: some View {
        VStack(spacing: 0) {
            strip
            DayView(plan: day, store: store)
        }
        .background(Theme.surface)
        .accessibilityIdentifier("calendar-week")
    }

    private var chosen: Date? { day.days.first?.date }

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(week.days, id: \.date) { item in
                let isChosen = item.date == chosen
                Button { store.chooseCalendarDay(item.date) } label: {
                    VStack(spacing: 2) {
                        Text(item.weekday)
                            .textStyle(TextStyle(typeface: .text, size: 10, weight: 700, tracking: 1.2))
                            .foregroundStyle(item.isToday ? Theme.leaf : Theme.text3)
                        Text("\(item.number)")
                            .textStyle(TextStyle(typeface: .text, size: 14, weight: 600))
                            .foregroundStyle(item.isToday ? Theme.onLeaf : Theme.text)
                            .frame(width: 28, height: 28)
                            .background(item.isToday ? Theme.leaf : isChosen ? Theme.leafFill : .clear, in: Circle())
                            .overlay { if isChosen && !item.isToday { Circle().stroke(Theme.leafLine, lineWidth: 1) } }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.isToday ? "Today, \(item.weekday) \(item.number)" : "\(item.weekday) \(item.number)")
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .frame(height: Self.stripHeight)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }
}
#endif
