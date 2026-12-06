import Foundation

/// The day page's calendar column: one day's hours from 08 to 20, its events and timed to-dos
/// placed by the minute, cut at the column's ends. Pure, so a test reads it on any platform.
public struct DayColumn: Equatable, Sendable {
    /// A block as the column draws it, its ends kept inside the hours shown.
    public struct Entry: Hashable, Identifiable, Sendable {
        public let block: CalendarDays.Block
        public let start: Int
        public let end: Int

        public var id: String { block.id }
        public var isEvent: Bool { block.event != nil }
    }

    /// The hours the column always shows, whatever falls outside them.
    public static let firstHour = 8
    public static let lastHour = 20

    public let entries: [Entry]
    /// The now line's minutes, when the day is today and the clock is within the hours.
    public let now: Int?
    /// The day the column shows, midnight in its calendar; nil for a plan with no days.
    public let day: Date?
    public let calendar: Calendar

    /// The first day of `plan` in the column's hours. All-day bars stay out: the page lists those.
    public init(_ plan: CalendarDays) {
        let (low, high) = (Self.firstHour * 60, Self.lastHour * 60)
        entries = plan.blocks(in: 0).compactMap { block in
            let start = max(low, block.start), end = min(high, block.end)
            guard start < end else { return nil }
            return Entry(block: block, start: start, end: end)
        }
        now = plan.now.flatMap { $0.column == 0 && $0.minutes >= low && $0.minutes <= high ? $0.minutes : nil }
        day = plan.days.first?.date
        calendar = plan.calendar
    }

    /// The slot a to-do dropped `fraction` of the way down the column lands in. Nil outside the
    /// hours.
    public func slot(atFraction fraction: Double, length: Int?) -> HourSlot? {
        day.flatMap { HourSlot.drop(on: $0, atFraction: fraction, firstHour: Self.firstHour, lastHour: Self.lastHour, length: length, calendar: calendar) }
    }

    /// The slot a block's body lands in, dragged `minutes` down the column: its own day, the
    /// start by the quarter hour, kept inside the hours drawn, the length kept. Nil for a plan
    /// with no days.
    public func slot(moving entry: Entry, by minutes: Int) -> HourSlot? {
        guard var slot = day.map({ HourSlot.moving(entry.block, onto: $0, by: minutes, calendar: calendar) }) else { return nil }
        let (low, high) = (Self.firstHour * 60, Self.lastHour * 60)
        slot.start = min(max(low, slot.start), max(low, high - slot.length))
        return slot
    }

    /// "08" to "20", one per line.
    public static var hours: [String] { (firstHour...lastHour).map { String(format: "%02d", $0) } }

    /// Where a minute of the day sits down the column: 0 at 08:00, 1 at 20:00.
    public static func position(ofMinutes minutes: Int) -> Double {
        Double(minutes - firstHour * 60) / Double((lastHour - firstHour) * 60)
    }
}

#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The day column the day page embeds: the hour labels down the left, a line each, timed to-dos
/// on their thread's soft fill with an accent edge, events neutral, the now line where the clock is.
struct DayColumnView: View {
    let column: DayColumn
    /// The store the column's New to-do, a to-do dropped on it, or a block's edge pulled writes
    /// to; nil to read only, with no head.
    var store: BudStore? = nil
    /// Whether the column draws its own head with New to-do; off where the page draws one.
    var showsHead = true
    /// The block whose body is in hand and the slot it would land in; no slot while it is off
    /// the hours.
    @State private var carrying: (id: String, slot: HourSlot?)? = nil

    static let gutter: CGFloat = 32
    static let hourHeight: CGFloat = 52
    static let inset: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let store, showsHead {
                HStack {
                    Text("Calendar")
                        .textStyle(TextStyle(typeface: .text, size: 13, weight: 600))
                        .foregroundStyle(Theme.text)
                    Spacer(minLength: 8)
                    if let day = column.day { NewTodoButton(store: store, day: day) }
                }
            }
            hours
        }
    }

    @ViewBuilder private var hours: some View {
        let span = Self.hourHeight * CGFloat(DayColumn.lastHour - DayColumn.firstHour)
        GeometryReader { geo in
            let width = geo.size.width - Self.gutter
            ZStack(alignment: .topLeading) {
                ForEach(Array(DayColumn.hours.enumerated()), id: \.offset) { index, label in
                    let top = Self.inset + CGFloat(index) * Self.hourHeight
                    Theme.line.frame(width: geo.size.width, height: 1).offset(y: top)
                    Text(label)
                        .textStyle(TextStyle(typeface: .text, size: 10, weight: 400))
                        .foregroundStyle(Theme.text3)
                        .offset(y: top + 6)
                }
                ForEach(column.entries) { entry in
                    let top = Self.y(entry.start, span: span)
                    ColumnBlock(entry: entry)
                        // A to-do's block carries the bud menu; an event none.
                        .budMenu(ifAny: entry.isEvent ? nil : entry.block.entry, store: store, block: !entry.block.isDue)
                        // An event's block opens its details instead.
                        .eventDetails(entry.block.event, store: store)
                        .frame(width: max(10, width / CGFloat(entry.block.lanes) - 2), height: max(16, Self.y(entry.end, span: span) - top - 2))
                        .opacity(carrying?.id == entry.id ? Self.liftedOpacity : 1)
                        .gesture(carry(entry, span: span), including: store?.carries(entry.block) == true ? .all : .subviews)
                        .overlay(alignment: .bottom) {
                            if let store, entry.block.event == nil, entry.end == entry.block.end,
                               store.tree.bud(entry.block.entry)?.stretches(calendar: store.calendar) == true {
                                LengthHandle(store: store, block: entry.block, perMinute: Self.perMinute(span))
                            }
                        }
                        .offset(x: Self.gutter + CGFloat(entry.block.lane) * width / CGFloat(entry.block.lanes), y: top + 1)
                }
                if let carrying, let slot = carrying.slot, let entry = column.entries.first(where: { $0.id == carrying.id }) {
                    let top = Self.y(slot.start, span: span)
                    ColumnBlock(entry: entry)
                        .overlay(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous).stroke(Theme.leaf, lineWidth: 1.5))
                        .frame(width: max(10, width - 2), height: max(16, Self.y(slot.start + slot.length, span: span) - top - 2))
                        .offset(x: Self.gutter, y: top + 1)
                        .allowsHitTesting(false)
                }
                if let now = column.now {
                    HStack(spacing: 0) {
                        Circle().fill(Theme.leaf).frame(width: 6, height: 6)
                        Theme.leaf.frame(height: 1.5)
                    }
                    .frame(width: width + 6, height: 6)
                    .offset(x: Self.gutter - 6, y: Self.y(now, span: span) - 3)
                    .accessibilityLabel("Now, \(CalendarDays.time(now))")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .coordinateSpace(name: Self.space)
            .modifier(HourDrop(store: store) { point, length in
                column.slot(atFraction: Double((point.y - Self.inset) / span), length: length)
            })
        }
        .frame(height: span + 2 * Self.inset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Calendar")
        .accessibilityIdentifier("calendar-day-column")
    }

    static let space = "calendar-day-column-hours"
    /// How faded a block in hand is where it was.
    static let liftedOpacity = 0.35

    private static func perMinute(_ span: CGFloat) -> CGFloat {
        HourSlot.perMinute(span: span, hours: DayColumn.lastHour - DayColumn.firstHour)
    }

    /// The drag on a block's body: the ghost at the slot it would land in while it moves, the
    /// move when it lets go in the hours, and the time taken off when it lets go off the
    /// column's leading edge, on the list or Pull from beside it.
    private func carry(_ entry: DayColumn.Entry, span: CGFloat) -> some Gesture {
        let perMinute = Self.perMinute(span)
        func slot(_ value: DragGesture.Value) -> HourSlot? {
            guard value.location.x >= 0 else { return nil }
            return column.slot(moving: entry, by: Int((value.translation.height / perMinute).rounded()))
        }
        return BlockCarry.gesture(in: .named(Self.space)) { value in
            carrying = (entry.id, slot(value))
        } ended: { value in
            carrying = nil
            guard let store else { return }
            if let slot = slot(value) {
                store.move(entry.block.entry, to: slot)
            } else {
                store.unschedule(entry.block.entry)
            }
        }
    }

    /// Where a minute of the day sits down a column of `span` points.
    private static func y(_ minutes: Int, span: CGFloat) -> CGFloat {
        inset + CGFloat(DayColumn.position(ofMinutes: minutes)) * span
    }
}

/// The drag on a block's body in the hours. On a Mac it starts as the pointer moves; on a touch
/// screen it starts after a long press, so a pan still scrolls the hours.
enum BlockCarry {
    static func gesture<Space: CoordinateSpaceProtocol>(
        in space: Space, changed: @escaping (DragGesture.Value) -> Void, ended: @escaping (DragGesture.Value) -> Void
    ) -> AnyGesture<Void> {
        #if os(macOS)
        AnyGesture(DragGesture(minimumDistance: 4, coordinateSpace: space).onChanged(changed).onEnded(ended).map { _ in () })
        #else
        AnyGesture(
            LongPressGesture(minimumDuration: 0.35)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: space))
                .onChanged { value in if case .second(true, let drag?) = value { changed(drag) } }
                .onEnded { value in if case .second(true, let drag?) = value { ended(drag) } }
                .map { _ in () }
        )
        #endif
    }
}

/// One block of the column: a to-do in its thread's tone with a bar down its leading edge, an
/// event in the neutral fill, read only.
private struct ColumnBlock: View {
    let entry: DayColumn.Entry

    var body: some View {
        let block = entry.block
        let tone = entry.isEvent ? Theme.lineStrong : block.isLate ? Theme.rose : Color(block.tone.tone)
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        Text(block.title)
            .textStyle(TextStyle(typeface: .text, size: 12, weight: 500))
            .foregroundStyle(entry.isEvent ? Theme.text : block.isDone ? Theme.text3 : tone)
            .strikethrough(block.isDone, color: Theme.text3)
            .lineLimit(1)
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .padding(.top, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(entry.isEvent ? Theme.line : Color(block.tone.soft), in: shape)
            .overlay(alignment: .leading) { tone.frame(width: 2) }
            .clipShape(shape)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(block.accessibilityText)
    }
}
#endif
