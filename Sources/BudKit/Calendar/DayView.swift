#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The day: the all-day row on top, its spans and dateless-hour buds as chips flowing across
/// the row; below it the day column the rail draws, at full width: the hours Settings chose, the
/// blocks placed by their minutes and the now line where the clock is.
struct DayView: View {
    let plan: CalendarDays
    /// The store a to-do dropped on the hours, or a block's edge pulled, writes to; nil to read only.
    var store: BudStore? = nil

    /// The hour labels' column the week keeps to.
    static let gutter: CGFloat = 64

    var body: some View {
        VStack(spacing: 0) {
            allDay
            let column = DayColumn(plan, tree: store?.tree)
            HoursScroll(opensAt: DayColumnView.top(of: column).map { $0 + 12 }, key: DayColumnView.scrollKey(column)) {
                // The labels start where the all-day row's do, the blocks where its chips do.
                DayColumnView(column: column, store: store, showsHead: false, gutter: AllDayRow.chipLeft - 16)
                    .padding(.leading, 16)
                    .padding(.trailing, 16)
                    .padding(.vertical, 12)
            }
        }
        .background(Theme.surface)
        .accessibilityIdentifier("calendar-day")
    }

    /// The row of chips, wrapping when the day has more than one line's worth.
    private var allDay: some View {
        HStack(alignment: .top, spacing: 0) {
            Text("All day")
                .textRole(.eyebrow)
                .foregroundStyle(Theme.text3)
                .padding(.leading, 16)
                .padding(.top, 8)
                .frame(width: AllDayRow.chipLeft, alignment: .topLeading)
            ChipFlow(spacing: 4) {
                ForEach(plan.bars) { bar in
                    AllDayBar(bar: bar)
                        .eventMenu(bar.event, store: store)
                        .frame(height: AllDayRow.barHeight)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(minHeight: AllDayRow.minHeight, alignment: .top)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("All day")
    }
}

/// The all-day row's measures, shared by the day and the week.
enum AllDayRow {
    static let minHeight: CGFloat = 56
    static let barHeight: CGFloat = 20
    static let laneHeight: CGFloat = 24
    static let inset: CGFloat = 4
    /// Where the day's chips start: past the eyebrow.
    static let chipLeft: CGFloat = 80
}

/// One bar of the all-day row: the thread's soft fill and line, an arrow where the bud is
/// scheduled, a flag where it is due, the label between.
struct AllDayBar: View {
    let bar: CalendarDays.Bar

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        let tint = CalendarTint.of(bar.color)
        let tone = bar.event != nil ? tint?.inkColor ?? Theme.lineStrong : bar.isLate ? Theme.rose : Color(bar.tone.tone)
        HStack(spacing: 5) {
            if let symbol = leading {
                Image(systemName: symbol)
                    .textRole(.caption)
                    .foregroundStyle(tone)
                    .accessibilityHidden(true)
            }
            Text(bar.label)
                .textStyle(TextStyle(typeface: .text, size: 11, weight: 600))
                .foregroundStyle(bar.isDone ? Theme.text3 : Theme.text)
                .strikethrough(bar.isDone, color: Theme.text3)
                .lineLimit(1)
            if bar.columns > 1 { Spacer(minLength: 0) }
            if bar.starts && bar.ends {
                Image(systemName: "flag")
                    .textRole(.caption)
                    .foregroundStyle(tone)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 7)
        .frame(maxHeight: .infinity)
        .background(bar.event != nil ? tint?.fillColor ?? Theme.line : Color(bar.tone.soft), in: shape)
        .overlay(shape.stroke(tone, lineWidth: 1))
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bar.event != nil ? "\(bar.label), event" : bar.isLate ? "\(bar.label), late" : bar.label)
    }

    /// The arrow where the bud is scheduled; else the flag where it is due; else nothing.
    private var leading: String? {
        if bar.starts { return "arrow.right" }
        return bar.ends ? "flag" : nil
    }
}

/// The hours: the labels down the left, a line each, the columns with their blocks, and the
/// now line. The hours fill the height they are given, and scroll when that is less than they
/// need to read.
struct HoursView: View {
    let plan: CalendarDays
    /// The labels' column on the left.
    let gutter: CGFloat
    /// Where a label starts inside the gutter.
    let labelInset: CGFloat
    /// How wide a column's blocks keep to; nil to fill the column.
    var blockWidth: CGFloat? = nil
    /// The store a to-do dropped on the hours, or a block's edge pulled, writes to; nil to read only.
    var store: BudStore? = nil
    /// The block whose body is in hand and the slot it would land in.
    @State private var carrying: (id: String, slot: HourSlot?)? = nil
    /// Told while a block is in hand, so the calendar does not page under it.
    @Environment(\.calendarCarry) private var carryMark
    /// Whether a block is in hand; it resets when the carry ends or is cancelled.
    @GestureState private var holding = false
    /// The slot a drag across the empty hours spans while it moves.
    @GestureState private var making: HourSlot? = nil

    static let topInset: CGFloat = 10
    static let minHourHeight: CGFloat = 44
    static let blockInset: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let hourHeight = max(Self.minHourHeight, (geo.size.height - 2 * Self.topInset) / CGFloat(plan.hourCount))
            let height = hourHeight * CGFloat(plan.hourCount) + 2 * Self.topInset
            let opensAt = plan.opensAtHour.map { Self.topInset + CGFloat($0 - plan.firstHour) * hourHeight }
            HoursScroll(opensAt: opensAt, key: HoursScroll<EmptyView>.key(day: plan.days.first?.date, hours: plan.hoursAsked)) {
                grid(width: geo.size.width, hourHeight: hourHeight)
                    .frame(width: geo.size.width, height: height)
            }
        }
        .clipped()
        .onChange(of: holding) { _, now in carryMark?.active = now }
    }

    private func grid(width: CGFloat, hourHeight: CGFloat) -> some View {
        let columnWidth = (width - gutter) / CGFloat(plan.days.count)
        let span = hourHeight * CGFloat(plan.hourCount)
        let height = span + 2 * Self.topInset
        func y(_ minutes: Int) -> CGFloat { Self.topInset + CGFloat(plan.position(ofMinutes: minutes)) * span }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(plan.days.enumerated()), id: \.offset) { index, day in
                if day.isWeekend {
                    Theme.sidebar.opacity(0.6)
                        .frame(width: columnWidth, height: height)
                        .offset(x: gutter + CGFloat(index) * columnWidth)
                }
            }
            ForEach(Array(plan.hours.enumerated()), id: \.offset) { index, label in
                let top = Self.topInset + CGFloat(index) * hourHeight
                Theme.line.frame(width: width - gutter, height: 1).offset(x: gutter, y: top)
                Text(label)
                    .textStyle(TextStyle(typeface: .text, size: 10, weight: 400))
                    .foregroundStyle(Theme.text3)
                    .offset(x: labelInset, y: top - 7)
            }
            Theme.line.frame(width: width - gutter, height: 1).offset(x: gutter, y: Self.topInset + span)
            ForEach(1..<max(1, plan.days.count), id: \.self) { index in
                Theme.line.frame(width: 1, height: height).offset(x: gutter + CGFloat(index) * columnWidth)
            }
            // The empty hours offer New to-do here at the slot a drop there would take, and a
            // drag across them makes the slot it spans; the blocks over them keep their own menu.
            Color.clear
                .frame(width: max(0, width - gutter), height: height)
                .newTodoSpot(hours: DragCreate.Hours(
                    days: plan.days.map(\.date), width: max(0, width - gutter), top: Self.topInset,
                    perMinute: HourSlot.perMinute(span: span, hours: plan.hourCount), firstHour: plan.firstHour, lastHour: plan.lastHour
                ), making: $making) { point in
                    plan.slot(
                        atX: point.x, width: width - gutter, fraction: Double((point.y - Self.topInset) / span), length: HourSlot.defaultLength
                    ).map { NewTodoHere($0) }
                }
                .offset(x: gutter)
            ForEach(plan.blocks) { block in
                let room = min(columnWidth, blockWidth ?? columnWidth) - 2 * Self.blockInset
                let laneWidth = room / CGFloat(block.lanes)
                let top = y(block.start)
                let tall = max(14, y(block.end) - top - 2)
                HourBlock(block: block, tall: tall)
                    // A to-do's block carries the bud menu; an event none.
                    .budMenu(ifAny: block.event == nil ? block.entry : nil, store: store, block: !block.isDue)
                    // An event's block opens its details instead.
                    .eventDetails(block.event, store: store)
                    .eventMenu(block.event, store: store)
                    .frame(width: max(10, laneWidth - 2), height: tall)
                    .opacity(carrying?.id == block.id ? DayColumnView.liftedOpacity : 1)
                    .gesture(carry(block, columnWidth: columnWidth, span: span), including: store?.carries(block) == true ? .all : .subviews)
                    .overlay(alignment: .bottom) {
                        if let store, block.event == nil, store.tree.bud(block.entry)?.stretches(calendar: store.calendar) == true {
                            LengthHandle(perMinute: HourSlot.perMinute(span: span, hours: plan.hourCount)) { minutes in
                                store.resize(block.entry, to: HourSlot.stretched(block.end - block.start, by: minutes))
                            }
                        } else if let store, let event = block.event, store.carriesEvent(event) {
                            LengthHandle(perMinute: HourSlot.perMinute(span: span, hours: plan.hourCount)) { minutes in
                                Task { await store.pullEvent(event, by: minutes) }
                            }
                        }
                    }
                    .offset(x: gutter + CGFloat(block.column) * columnWidth + Self.blockInset + CGFloat(block.lane) * laneWidth, y: top + 1)
            }
            if let carrying, let slot = carrying.slot, let block = plan.blocks.first(where: { $0.id == carrying.id }),
               let column = plan.days.firstIndex(where: { plan.calendar.isDate($0.date, inSameDayAs: slot.day) }) {
                let room = min(columnWidth, blockWidth ?? columnWidth) - 2 * Self.blockInset
                let top = y(slot.start)
                let tall = max(14, y(slot.start + slot.length) - top - 2)
                HourBlock(block: block, tall: tall)
                    .overlay(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous).stroke(Theme.leaf, lineWidth: 1.5))
                    .frame(width: max(10, room - 2), height: tall)
                    .offset(x: gutter + CGFloat(column) * columnWidth + Self.blockInset, y: top + 1)
                    .allowsHitTesting(false)
            }
            if let making, let column = plan.days.firstIndex(where: { plan.calendar.isDate($0.date, inSameDayAs: making.day) }) {
                let room = min(columnWidth, blockWidth ?? columnWidth) - 2 * Self.blockInset
                let top = y(making.start)
                GhostSlot(slot: making)
                    .frame(width: max(10, room - 2), height: max(14, y(making.start + making.length) - top - 2))
                    .offset(x: gutter + CGFloat(column) * columnWidth + Self.blockInset, y: top + 1)
                    .allowsHitTesting(false)
            }
            if let now = plan.now {
                let across = plan.days.count == 1 ? width - gutter : columnWidth
                HStack(spacing: 0) {
                    Circle().fill(Theme.leaf).frame(width: 8, height: 8)
                    Theme.leaf.frame(height: 1.5)
                }
                .frame(width: across + 8, height: 8)
                .offset(x: gutter + CGFloat(now.column) * columnWidth - 8, y: y(now.minutes) - 4)
                .allowsHitTesting(false)
                .accessibilityLabel("Now, \(CalendarDays.time(now.minutes))")
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .modifier(HourDrop(store: store) { point, length in
            plan.slot(atX: point.x - gutter, width: width - gutter, fraction: Double((point.y - Self.topInset) / span), length: length)
        })
    }

    /// The drag on a block's body: the ghost at the slot it would land in, another hour or
    /// another day's column, while it moves; the move when it lets go. An event's block stays
    /// drawn where it lands until the calendar has the move, or goes back if it refuses.
    private func carry(_ block: CalendarDays.Block, columnWidth: CGFloat, span: CGFloat) -> some Gesture {
        let perMinute = HourSlot.perMinute(span: span, hours: plan.hourCount)
        // An event's ends, moved by the drag: its own minutes kept, by the quarter hour.
        func ends(_ value: DragGesture.Value) -> (event: CalendarEvent, ends: EventEnds)? {
            guard let id = block.event, let event = store?.calendarEventsByID[id],
                  let ends = plan.ends(moving: event, from: block, by: value.translation, columnWidth: columnWidth, perMinute: perMinute)
            else { return nil }
            return (event, ends)
        }
        func slot(_ value: DragGesture.Value) -> HourSlot? {
            if block.event != nil { return ends(value)?.ends.slot(calendar: plan.calendar) }
            return plan.slot(moving: block, by: value.translation, columnWidth: columnWidth, perMinute: perMinute)
        }
        return BlockCarry.gesture(in: .local, holding: $holding) { value in
            carrying = (block.id, slot(value))
        } ended: { value in
            carrying = nil
            guard let store else { return }
            guard let id = block.event else {
                if let slot = slot(value) { store.move(block.entry, to: slot) }
                return
            }
            guard let moved = ends(value), moved.ends != moved.event.ends else { return }
            carrying = (block.id, moved.ends.slot(calendar: plan.calendar))
            Task {
                await store.moveEvent(id, to: moved.ends)
                if carrying?.id == block.id { carrying = nil }
            }
        }
    }
}

/// The hours' scroll: as `MaybeScroll`, opened with the point `opensAt` down the content at the
/// top, and scrolled back there whenever `key` changes; nil opens at the top as before, and
/// scrolls back to the top when `key` changes. A still
/// picture shows the hours from that point, as the window opens on them, cut at the foot.
struct HoursScroll<Content: View>: View {
    @Environment(\.stillPicture) private var still
    let opensAt: CGFloat?
    let key: String
    @ViewBuilder let content: () -> Content

    private static var mark: String { "hours-open" }
    private static var top: String { "hours-top" }

    /// The key for a grid of `hours` showing `day`.
    static func key(day: Date?, hours: DayHours) -> String {
        "\(day?.timeIntervalSinceReferenceDate ?? 0)-\(hours.first)-\(hours.last)"
    }

    var body: some View {
        if still {
            // The hours over the room they are given, cut at its foot rather than pushing what
            // is around them, as the window's scroll would hold them.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) { content().offset(y: -(opensAt ?? 0)) }
                .clipped()
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    content()
                        .overlay(alignment: .topLeading) {
                            Color.clear
                                .frame(width: 1, height: 1)
                                .id(Self.top)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                            if let opensAt {
                                Color.clear
                                    .frame(width: 1, height: 1)
                                    .id(Self.mark)
                                    .padding(.top, opensAt)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                }
                .onAppear { if opensAt != nil { open(proxy) } }
                .onChange(of: key) { _, _ in open(proxy) }
            }
        }
    }

    /// To the hour it opens at, or the top when it opens at none.
    private func open(_ proxy: ScrollViewProxy) {
        let target = opensAt == nil ? Self.top : Self.mark
        // After the layout that places the mark, so the scroll finds it.
        DispatchQueue.main.async { proxy.scrollTo(target, anchor: .top) }
    }
}

/// A bud in the hours: the thread's soft fill and line, the title over the time where the
/// block is tall enough, beside it where it is not. A calendar event draws neutral, a late
/// due moment in the danger tone.
struct HourBlock: View {
    let block: CalendarDays.Block
    let tall: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        let tint = CalendarTint.of(block.color)
        let tone = block.event != nil ? tint?.inkColor ?? Theme.lineStrong : block.isLate ? Theme.rose : Color(block.tone.tone)
        Group {
            if tall >= 34 {
                VStack(alignment: .leading, spacing: 1) {
                    title
                    time
                }
            } else {
                HStack(spacing: 5) {
                    title
                    time
                }
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, 6)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(block.event != nil ? tint?.fillColor ?? Theme.line : Color(block.tone.soft), in: shape)
        .overlay(shape.stroke(tone, lineWidth: 1))
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(block.accessibilityText)
    }

    private var title: some View {
        Text(block.title)
            .textStyle(TextStyle(typeface: .text, size: 11, weight: 600))
            .foregroundStyle(block.isDone ? Theme.text3 : Theme.text)
            .strikethrough(block.isDone, color: Theme.text3)
            .lineLimit(1)
    }

    private var time: some View {
        Text(block.time)
            .textStyle(TextStyle(typeface: .text, size: 10, weight: 400))
            .foregroundStyle(block.isLate ? Theme.rose : Theme.text2)
            .lineLimit(1)
            .fixedSize()
    }
}

extension CalendarDays.Block {
    /// What a reader hears: the title, then what kind of moment it is and its time.
    var accessibilityText: String {
        if event != nil { return "\(title), event, \(time)" }
        return "\(title), \(isLate ? "late, due " : isDue ? "due " : "")\(time)"
    }
}

/// Chips in reading order, wrapping to the next line where the row runs out.
struct ChipFlow: SwiftUI.Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = place(subviews, in: width)
        let height = frames.map { $0.maxY }.max() ?? 0
        return CGSize(width: proposal.width ?? (frames.map { $0.maxX }.max() ?? 0), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, place(subviews, in: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: LayoutSubviews, in width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let fit = min(size.width, width)
            if x > 0, x + fit > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.append(CGRect(x: x, y: y, width: fit, height: size.height))
            x += fit + spacing
            line = max(line, size.height)
        }
        return frames
    }
}
#endif
