#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Calendar view: the bar across its top with the range's title, a step back and forward,
/// Today, the range segments and the Calendar or Timeline switch; the Threads and Show column on
/// the left; and the grid for the range on the right. The day, the week, the month, the year
/// and a custom range are built, and the timeline of the month, the quarter and the year; the
/// quarter's grid and the other timelines say they are coming in the grid's place. Choosing
/// Custom opens the range picker over the segments; its length beside the title opens it again.
/// On the sidebar's face ← and → step the range and T comes back to today. A swipe across the
/// grid steps it too, and a pinch moves the range in or out a rung. On a phone the head is two
/// rows inside the width and the week is a strip of its days over the chosen day's hours.
struct CalendarView: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact
    @Environment(\.keys) private var keys
    @FocusState private var hasKeys: Bool
    @Environment(\.stillPicture) private var still
    @State private var picking = false
    @State private var carry = CalendarCarry()

    var body: some View {
        Group {
            if compact {
                // On a phone the head spans the width over the grid, and neither is ever wider
                // than the page: a head that measures more is clipped, never the grid widened.
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        head.frame(width: geo.size.width).clipped()
                        main.frame(width: geo.size.width)
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                }
                .clipped()
            } else {
                // The Threads column runs from the top beside the head, its eyebrow on the
                // title's baseline, its ground filling over it.
                LineBeside(width: ThreadsColumn.width, line: .calendarTitleLine) {
                    ThreadsColumn(store: store)
                    VStack(spacing: 0) {
                        head
                        main
                    }
                }
                .background(alignment: .leading) { ThreadsColumn.ground }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
        .focusable(store.dayFace)
        .focused($hasKeys)
        .focusEffectDisabled()
        .onDayKeys({ store.dayFace ? DayKeys.calendarAction(for: $0, in: keys) : nil }) { action in
            switch action {
            case .shift(let offset): store.shiftCalendar(by: offset)
            case .today: store.calendarToday()
            }
            return true
        }
        .onAppear { if store.dayFace { hasKeys = true } }
    }

    /// The title and the switches on one row where they fit; the switches under the title
    /// wherever one row would clip them. On a phone, the compact head's two rows.
    @ViewBuilder private var head: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 8) {
                    compactTitleRow
                    compactSwitches
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        titleRow
                        Spacer(minLength: 10)
                        switches
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        titleRow
                        switches
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    private var titleRow: some View {
        let range = store.calendarState.range
        return HStack(spacing: 10) {
            Text(store.calendarTitle)
                .textStyle(TextStyle(typeface: .display, size: 24, weight: 500))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                // The title sets the head's line, which the Threads eyebrow sits on.
                .alignmentGuide(.calendarTitleLine) { $0[.firstTextBaseline] }
                .accessibilityIdentifier("calendar-title")
            if range == .custom {
                Button(store.customRange.lengthLine) { picking = true }
                    .buttonStyle(.plain)
                    .textRole(.label)
                    .foregroundStyle(Theme.text3)
                    .help("Change the range")
                    .accessibilityIdentifier("calendar-range-length")
            }
            if let subtitle = store.calendarSubtitle {
                Text(subtitle)
                    .textStyle(TextStyle(typeface: .text, size: 12, weight: 400))
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
            }
            HStack(spacing: 2) {
                arrow("chevron.left", label: "Previous \(range.stepName)") { store.shiftCalendar(by: -1) }
                arrow("chevron.right", label: "Next \(range.stepName)") { store.shiftCalendar(by: 1) }
            }
            Button("Today") { store.calendarToday() }
                .buttonStyle(.budSecondary)
                .help("Back to today")
            NewTodoButton(store: store, day: store.calendarFocus)
        }
    }

    private var switches: some View {
        HStack(spacing: 10) {
            ranges.modifier(picker)
            Segmented(selection: $store.calendarState.layout, options: CalendarLayout.allCases, label: { $0.rawValue }, icon: { $0 == .calendar ? "calendar" : "calendar.day.timeline.left" })
                .accessibilityIdentifier("calendar-layout")
        }
    }

    /// The range segments, bare: whoever places them carries the picker.
    private var ranges: some View {
        Segmented(selection: $store.calendarState.range, options: CalendarRange.allCases, label: { $0.rawValue }, icon: { $0 == .custom ? "calendar.badge.clock" : nil })
            .accessibilityIdentifier("calendar-range")
    }

    /// Choosing Custom opens the range picker under the segments. It sits on the view that
    /// holds them, never on one of a `ViewThatFits`'s choices, so the picker stays up when the
    /// choice changes under it.
    private var picker: RangePicking {
        RangePicking(store: store, picking: $picking, still: still)
    }

    /// The phone's first row: the title, smaller, the day's written short, and shrinking to fit;
    /// the custom range's length beside it; then the arrows, Today and New to-do at the row's
    /// end. Capture, the phone's page bar's plus, plants with no day, so New to-do stays here.
    private var compactTitleRow: some View {
        let range = store.calendarState.range
        return HStack(spacing: 6) {
            Text(store.calendarPhoneTitle)
                .textStyle(TextStyle(typeface: .display, size: 20, weight: 500))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityIdentifier("calendar-title")
                // The title takes the room the controls leave, without a spacer's extra gap.
                .frame(maxWidth: range == .custom ? nil : .infinity, alignment: .leading)
            if range == .custom {
                Button(store.customRange.lengthLine) { picking = true }
                    .buttonStyle(.plain)
                    .textRole(.label)
                    .foregroundStyle(Theme.text3)
                    .lineLimit(1)
                    .fixedSize()
                    .help("Change the range")
                    .accessibilityIdentifier("calendar-range-length")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 2) {
                arrow("chevron.left", label: "Previous \(range.stepName)") { store.shiftCalendar(by: -1) }
                arrow("chevron.right", label: "Next \(range.stepName)") { store.shiftCalendar(by: 1) }
            }
            .fixedSize()
            Button("Today") { store.calendarToday() }
                .buttonStyle(.budSecondary)
                .help("Back to today")
                .fixedSize()
            NewTodoButton(store: store, day: store.calendarFocus, glyph: true, identifier: "calendar-new-todo")
                .fixedSize()
        }
    }

    /// The phone's second row: the range segments, scrolling sideways when they do not fit, and
    /// the layout switch as one button at the row's end.
    private var compactSwitches: some View {
        let layout = CalendarPhone.layoutSwitch(from: store.calendarState.layout)
        return HStack(spacing: 8) {
            Group {
                if still {
                    // A still picture draws no scroll view: the segments as they open, clipped.
                    ranges.fixedSize()
                } else {
                    ViewThatFits(in: .horizontal) {
                        ranges.fixedSize()
                        ScrollView(.horizontal, showsIndicators: false) { ranges }
                    }
                }
            }
            // No narrower bound than zero, so segments wider than the row never widen it.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
            .modifier(picker)
            Button { store.calendarState.layout = layout.to } label: {
                Image(systemName: layout.symbol)
                    .textRole(.label)
                    .foregroundStyle(Theme.text2)
                    .frame(width: 28, height: 24)
                    .raisedSegment()
            }
            .buttonStyle(.plain)
            .padding(2)
            .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Radius.segmented, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.segmented, style: .continuous).stroke(Theme.line, lineWidth: 1))
            .help(layout.label)
            .accessibilityLabel(layout.label)
            .accessibilityIdentifier("calendar-layout")
        }
    }

    private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .textRole(.label)
                .foregroundStyle(Theme.text2)
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: Radius.iconButton, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// The grid for the range and layout chosen, or the line saying it is coming. Each range
    /// builds only its own plan, once a render: a plan walks the whole tree. The day and the
    /// week build theirs again each minute, so the now line moves; a still picture's clock does
    /// not, so its line stays.
    @ViewBuilder private var main: some View {
        Group {
            if store.calendarState.layout == .timeline {
                if let timeline = store.timeline {
                    CalendarTimelineView(timeline: timeline) { store.toggleCollapsed($0) }
                } else {
                    quiet(store.calendarState.layout.comingLine)
                }
            } else if store.calendarState.range == .month {
                MonthGridView(grid: store.monthGrid, onMove: { store.moveDate($0, of: $1, to: $2) }, onShift: { store.moveDates(of: $0, byDays: $1) }, store: store)
            } else if store.calendarState.range == .day {
                TimelineView(.periodic(from: .now, by: 60)) { _ in DayView(plan: store.dayPlan, store: store) }
            } else if store.calendarState.range == .week {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    if compact {
                        PhoneWeekView(days: store.weekDays, day: store.dayPlan, store: store)
                    } else {
                        WeekView(plan: store.weekPlan, store: store)
                    }
                }
            } else if store.calendarState.range == .year || store.calendarState.range == .custom {
                YearView(grid: store.yearGrid)
            } else {
                quiet(store.calendarState.range.comingLine)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .modifier(CalendarPaging(
            carry: carry, isActive: !store.searching && store.modal == nil,
            onStep: { step in
                let range = CalendarPhone.swipeStep(for: store.calendarState.range, compact: compact)
                quietly { store.shiftCalendar(by: step, stepping: range) }
            }, onZoom: { zoom in quietly { store.zoomCalendar(zoom) } }
        ))
        .environment(\.calendarCarry, carry)
        .newTodoHost(store)
    }

    /// A step or a rung from a gesture, with no animation: the grid is simply the next one.
    private func quietly(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    private func quiet(_ line: String) -> some View {
        Text(line)
            .textRole(.body)
            .foregroundStyle(Theme.text3)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
    }
}

/// The range picker under the segments: Custom chosen opens it, and so does `picking`. A still
/// picture never shows it.
struct RangePicking: ViewModifier {
    @ObservedObject var store: BudStore
    @Binding var picking: Bool
    let still: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: store.calendarState.range) { _, range in if range == .custom { picking = true } }
            .popover(isPresented: still ? .constant(false) : $picking, arrowEdge: .bottom) {
                RangePicker(store: store) { picking = false }
            }
    }
}

/// The left column: every thread with its colour, each a tick that hides its buds; every
/// calendar read on this device with its colour, each a tick that hides its events; and the
/// four Show switches. The threads and the calendars scroll together when there are more than
/// the column holds, and the Show rows stay under them.
struct ThreadsColumn: View {
    @ObservedObject var store: BudStore

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The eyebrow sets the column's line, which lies on the calendar title's.
            eyebrow("Threads")
                .alignmentGuide(.calendarTitleLine) { $0[.firstTextBaseline] }
            // The whole column where it fits; else the threads scroll and the Show rows keep
            // their place at the bottom.
            ViewThatFits(in: .vertical) {
                column(scrolling: false)
                column(scrolling: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 14)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    static let width: CGFloat = 200

    /// The column's ground and its edge, drawn under the calendar from the top, over the room
    /// the column leaves above its eyebrow.
    static var ground: some View {
        Theme.sidebar
            .frame(width: width)
            .overlay(alignment: .trailing) { Theme.line.frame(width: 1) }
    }

    @ViewBuilder private func column(scrolling: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // The threads and the calendars scroll together; Show stays under them.
            if scrolling {
                MaybeScroll { lists }
            } else {
                lists
            }
            eyebrow("Show").padding(.top, 12)
            ForEach(CalendarShow.allCases, id: \.self) { show in
                let on = store.calendarState.shows(show)
                Button { store.toggle(show) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: Self.symbol(of: show))
                            .textRole(.caption)
                            .foregroundStyle(on ? Theme.text2 : Theme.text3)
                            .frame(width: 13)
                        Text(show.rawValue)
                            .textStyle(TextStyle(typeface: .text, size: 13, weight: 400))
                            .foregroundStyle(Theme.text)
                        Spacer(minLength: 8)
                        SwitchKnob(on: on)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(on ? "Hide \(show.rawValue.lowercased())" : "Show \(show.rawValue.lowercased())")
                .accessibilityLabel(show.rawValue)
                .accessibilityValue(on ? "On" : "Off")
                .accessibilityAddTraits(.isToggle)
            }
            if !scrolling { Spacer(minLength: 0) }
        }
    }

    private var lists: some View {
        VStack(alignment: .leading, spacing: 2) {
            threads
            let calendars = store.readCalendars
            if !calendars.isEmpty {
                eyebrow("Calendars").padding(.top, 12)
                ForEach(calendars) { calendar in calendarRow(calendar) }
            }
        }
    }

    private var threads: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(store.calendarThreads) { thread in
                let on = store.calendarState.shows(thread: thread.id)
                Button { store.toggleThread(thread.id) } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color(thread.tone.tone))
                            .frame(width: 10, height: 10)
                            .opacity(on ? 1 : 0.35)
                        Text(thread.title)
                            .textStyle(TextStyle(typeface: .text, size: 13, weight: 400))
                            .foregroundStyle(on ? Theme.text : Theme.text3)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(on ? "Hide \(thread.title)" : "Show \(thread.title)")
                .accessibilityLabel(thread.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    /// A calendar's row: a dot in its colour's ink, which reads on the column, or the neutral
    /// tone when it has none, and its name.
    private func calendarRow(_ calendar: SourceStore.EventCalendar) -> some View {
        let on = store.calendarState.shows(calendar: calendar.id)
        return Button { store.toggleCalendar(calendar.id) } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(CalendarTint.of(calendar.color)?.inkColor ?? Theme.lineStrong)
                    .frame(width: 10, height: 10)
                    .opacity(on ? 1 : 0.35)
                Text(calendar.name)
                    .textStyle(TextStyle(typeface: .text, size: 13, weight: 400))
                    .foregroundStyle(on ? Theme.text : Theme.text3)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(on ? "Hide \(calendar.name)" : "Show \(calendar.name)")
        .accessibilityLabel(calendar.name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text)
            .textRole(.eyebrow)
            .foregroundStyle(Theme.text3)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
    }

    static func symbol(of show: CalendarShow) -> String {
        switch show {
        case .when: return "calendar"
        case .due: return "flag"
        case .routines: return "repeat"
        case .done: return "checkmark.circle"
        }
    }
}

/// The small switch at the end of a Show row: the leaf fill with the knob to the right when on,
/// raised with a grey knob to the left when off.
struct SwitchKnob: View {
    let on: Bool

    var body: some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule(style: .continuous)
                .fill(on ? Theme.leafFill : Theme.raised)
            Capsule(style: .continuous)
                .stroke(on ? Color.clear : Theme.lineStrong, lineWidth: 1)
            Circle()
                .fill(on ? Theme.onLeaf : Theme.text3)
                .frame(width: 14, height: 14)
                .padding(2)
        }
        .frame(width: 30, height: 18)
        .accessibilityHidden(true)
    }
}
#endif
