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
import UniformTypeIdentifiers

/// The rail: the day column with its head, the day's name with Today and the arrows, the week
/// strip with the shown day marked, then the hours. It follows the day page's shown day while
/// that page is open; elsewhere it keeps a day of its own.
struct RailView: View {
    @ObservedObject var store: BudStore
    /// Says where a block in hand or a to-do over the hours is, so the page can draw what
    /// leaves the rail; nil when it lets go.
    var onCarry: ((RailCarry?) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RailHead(store: store)
            MaybeScroll {
                DayColumnView(column: store.railColumn, store: store, showsHead: false, onCarry: onCarry)
                    .padding(.bottom, 24)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-rail")
    }
}

/// The rail's head: "Monday 30 November", Today and the arrows to the days around it, and the
/// week strip under them.
struct RailHead: View {
    @ObservedObject var store: BudStore

    var body: some View {
        let day = store.railDay, calendar = store.calendar
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(Rail.title(day, calendar: calendar))
                    .textRole(.heading)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Today") { store.showRailToday() }
                    .buttonStyle(.budSecondary)
                    .help("Back to today")
                arrow("chevron.left", label: "Previous day") { store.stepRail(by: -1) }
                arrow("chevron.right", label: "Next day") { store.stepRail(by: 1) }
            }
            HStack(spacing: 0) {
                ForEach(Rail.week(containing: day, calendar: calendar), id: \.self) { date in
                    weekDay(date, shown: calendar.isDate(date, inSameDayAs: day), calendar: calendar)
                }
            }
            Theme.line.frame(height: 1)
        }
    }

    private func weekDay(_ date: Date, shown: Bool, calendar: Calendar) -> some View {
        Button { store.showRailDay(date) } label: {
            VStack(spacing: 2) {
                Text(Rail.weekdayLetter(date, calendar: calendar))
                    .textStyle(TextStyle(typeface: .mono, size: 10, weight: 400))
                    .foregroundStyle(shown ? Theme.onLeaf : Theme.text3)
                Text("\(calendar.component(.day, from: date))")
                    .textStyle(TextStyle(typeface: .text, size: 15, weight: 600))
                    .foregroundStyle(shown ? Theme.onLeaf : Theme.text)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(shown ? Theme.leafFill : .clear, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Rail.title(date, calendar: calendar))
        .accessibilityAddTraits(shown ? .isSelected : [])
    }

    private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .textRole(.label)
                .foregroundStyle(Theme.text2)
                .frame(width: 24, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// What the rail hands the page while something is in hand: a block's body, drawn under the
/// pointer once it leaves the rail, or a to-do over the hours; the hint beside the pointer.
/// The point is in the page's space, `Rail.pageSpace`.
struct RailCarry: Equatable {
    var entry: DayColumn.Entry?
    var point: CGPoint
    var hint: String?
}

/// The day column: the hour labels down the left, a line each, timed to-dos on their thread's
/// soft fill with an accent edge, events neutral, the now line where the clock is.
struct DayColumnView: View {
    let column: DayColumn
    /// The store the column's New to-do, a to-do dropped on it, or a block's edge pulled writes
    /// to; nil to read only, with no head.
    var store: BudStore? = nil
    /// Whether the column draws its own head with New to-do; off where the page draws one.
    var showsHead = true
    /// Says where a block in hand or a to-do over the hours is, so the page can draw the block
    /// off the column and the hint; nil when it lets go.
    var onCarry: ((RailCarry?) -> Void)? = nil
    /// The block whose body is in hand and the slot it would land in; no slot while it is off
    /// the hours.
    @State private var carrying: (id: String, slot: HourSlot?)? = nil
    /// The slot a to-do over the hours would land in.
    @State private var hovering: HourSlot? = nil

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
            let origin = geo.frame(in: .named(Rail.pageSpace)).origin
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
                    ColumnBlock(entry: entry, progress: progress(entry))
                        // A to-do's block carries the bud menu; an event none.
                        .budMenu(ifAny: entry.isEvent ? nil : entry.block.entry, store: store, block: !entry.block.isDue)
                        // An event's block opens its details instead.
                        .eventDetails(entry.block.event, store: store)
                        .frame(width: max(10, width / CGFloat(entry.block.lanes) - 2), height: max(16, Self.y(entry.end, span: span) - top - 2))
                        .opacity(carrying?.id == entry.id ? Self.liftedOpacity : 1)
                        .gesture(carry(entry, span: span, origin: origin), including: store?.carries(entry.block) == true ? .all : .subviews)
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
                    ColumnBlock(entry: entry, progress: nil)
                        .overlay(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous).stroke(Theme.leaf, lineWidth: 1.5))
                        .frame(width: max(10, width - 2), height: max(16, Self.y(slot.start + slot.length, span: span) - top - 2))
                        .offset(x: Self.gutter, y: top + 1)
                        .allowsHitTesting(false)
                }
                if let slot = hovering {
                    let top = Self.y(slot.start, span: span)
                    GhostSlot(slot: slot)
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
            .modifier(RailHourDrop(store: store, hovering: $hovering) { point in
                column.railSlot(atFraction: Double((point.y - Self.inset) / span))
            } onHover: { point, slot in
                guard let point else { onCarry?(nil); return }
                let hint = slot.flatMap { RailLanding.makeTime($0).hint(calendar: column.calendar) }
                onCarry?(RailCarry(entry: nil, point: CGPoint(x: origin.x + point.x, y: origin.y + point.y), hint: hint))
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

    /// "1 of 4" on a to-do's block when it has to-dos inside.
    private func progress(_ entry: DayColumn.Entry) -> String? {
        guard let store, !entry.isEvent else { return nil }
        let inside = store.tree.todosInside(entry.block.entry)
        return Rail.progress(done: inside.filter(\.isDone).count, total: inside.count)
    }

    /// The drag on a block's body: the ghost at the slot it would land in while it moves, the
    /// move when it lets go in the hours, and the time taken off when it lets go off the
    /// column's leading edge, on the page beside it. Off the column the page draws the block
    /// under the pointer with the hint the landing gives.
    private func carry(_ entry: DayColumn.Entry, span: CGFloat, origin: CGPoint) -> some Gesture {
        let perMinute = Self.perMinute(span)
        func landing(_ value: DragGesture.Value) -> RailLanding? {
            column.landing(carrying: entry, by: Int((value.translation.height / perMinute).rounded()), onRail: value.location.x >= 0)
        }
        return BlockCarry.gesture(in: .named(Self.space)) { value in
            let landed = landing(value)
            if case .move(let slot) = landed {
                carrying = (entry.id, slot)
                onCarry?(nil)
            } else {
                carrying = (entry.id, nil)
                let point = CGPoint(x: origin.x + value.location.x, y: origin.y + value.location.y)
                onCarry?(RailCarry(entry: entry, point: point, hint: landed?.hint(calendar: column.calendar)))
            }
        } ended: { value in
            carrying = nil
            onCarry?(nil)
            guard let store else { return }
            switch landing(value) {
            case .move(let slot)?: store.move(entry.block.entry, to: slot)
            case .unschedule?: store.unschedule(entry.block.entry)
            case .makeTime?, nil: break
            }
        }
    }

    /// Where a minute of the day sits down a column of `span` points.
    private static func y(_ minutes: Int, span: CGFloat) -> CGFloat {
        inset + CGFloat(DayColumn.position(ofMinutes: minutes)) * span
    }
}

/// Hours that take a to-do dragged from anywhere: while it hovers, the slot under the pointer
/// shows as a ghost and the page shows the hint; dropped, the to-do takes that slot, half an
/// hour long. Left off in a still picture, which cannot draw a drop destination.
private struct RailHourDrop: ViewModifier {
    @Environment(\.stillPicture) private var still
    let store: BudStore?
    @Binding var hovering: HourSlot?
    let slot: (CGPoint) -> HourSlot?
    let onHover: (CGPoint?, HourSlot?) -> Void

    func body(content: Content) -> some View {
        if still || store == nil {
            content
        } else {
            content.onDrop(of: [.text], delegate: Delegate(store: store, hovering: $hovering, slot: slot, onHover: onHover))
        }
    }

    private struct Delegate: DropDelegate {
        let store: BudStore?
        @Binding var hovering: HourSlot?
        let slot: (CGPoint) -> HourSlot?
        let onHover: (CGPoint?, HourSlot?) -> Void

        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }

        func dropEntered(info: DropInfo) { hover(info) }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            hover(info)
            return DropProposal(operation: .move)
        }

        func dropExited(info: DropInfo) {
            hovering = nil
            onHover(nil, nil)
        }

        func performDrop(info: DropInfo) -> Bool {
            let target = slot(info.location)
            hovering = nil
            onHover(nil, nil)
            guard let store, let target, let provider = info.itemProviders(for: [.text]).first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? NSString, let id = UUID(uuidString: text as String) else { return }
                Task { @MainActor in
                    guard store.tree.bud(id)?.isTodo == true else { return }
                    _ = store.schedule(id, in: target)
                }
            }
            return true
        }

        private func hover(_ info: DropInfo) {
            let under = slot(info.location)
            if under != hovering { hovering = under }
            onHover(info.location, under)
        }
    }
}

/// The slot a to-do over the hours would land in: a leaf outline with the time it would take.
private struct GhostSlot: View {
    let slot: HourSlot

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        Text("\(CalendarDays.time(slot.start))-\(CalendarDays.time(slot.start + slot.length))")
            .textStyle(TextStyle(typeface: .mono, size: 11, weight: 500))
            .foregroundStyle(Theme.leaf)
            .padding(.leading, 10)
            .padding(.top, 3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.leafSoft, in: shape)
            .overlay(shape.stroke(Theme.leaf, lineWidth: 1.5))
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
/// event in the neutral fill, read only. Its time under the title where the block is tall
/// enough, with "1 of 4" after it when the to-do has to-dos inside.
struct ColumnBlock: View {
    let entry: DayColumn.Entry
    var progress: String? = nil

    var body: some View {
        let block = entry.block
        let tone = entry.isEvent ? Theme.lineStrong : block.isLate ? Theme.rose : Color(block.tone.tone)
        let ink = entry.isEvent ? Theme.text : block.isDone ? Theme.text3 : tone
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 2) {
                Text(block.title)
                    .textStyle(TextStyle(typeface: .text, size: 12, weight: 500))
                    .foregroundStyle(ink)
                    .strikethrough(block.isDone, color: Theme.text3)
                    .lineLimit(1)
                if geo.size.height >= 36 {
                    Text([block.time, progress].compactMap { $0 }.joined(separator: " · "))
                        .textStyle(TextStyle(typeface: .mono, size: 10, weight: 400))
                        .foregroundStyle(entry.isEvent ? Theme.text3 : ink)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .padding(.top, 5)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(entry.isEvent ? Theme.line : Color(block.tone.soft), in: shape)
        .overlay(alignment: .leading) { tone.frame(width: 2) }
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(block.accessibilityText)
    }
}
#endif
