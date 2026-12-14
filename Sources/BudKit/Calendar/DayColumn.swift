import Foundation

/// The day column the rail and the Calendar's Day view draw: one day's hours, the hours asked
/// (08 to 20 unless a caller names others) at the least and wider to hold the day's earliest
/// and latest block, its events and timed to-dos
/// placed by the minute. Pure, so a test reads it on any platform.
public struct DayColumn: Equatable, Sendable {
    /// A block as the column draws it, its ends kept inside the hours shown.
    public struct Entry: Hashable, Identifiable, Sendable {
        public let block: CalendarDays.Block
        public let start: Int
        public let end: Int

        public var id: String { block.id }
        public var isEvent: Bool { block.event != nil }
    }

    /// The hours the column shows, whatever the day holds, when its caller asks for no others.
    public static let firstHourShown = 8
    public static let lastHourShown = 20

    /// The first and last hour lines drawn: the hours asked, or wider to hold every block.
    public let firstHour: Int
    public let lastHour: Int
    /// The hours asked for, before any stretch.
    public let hoursAsked: DayHours
    public let entries: [Entry]
    /// The now line's minutes, when the day is today and the clock is within the hours.
    public let now: Int?
    /// The day the column shows, midnight in its calendar; nil for a plan with no days.
    public let day: Date?
    public let calendar: Calendar
    /// "1 of 4" by to-do, for each to-do block with to-dos inside, read once with the column.
    public let progress: [UUID: String]
    /// The mark of each to-do block made for a thing, read once with the column.
    public let marks: [UUID: MadeTimeMark]

    /// The first day of `plan` in `hours`, grown to hold its blocks. All-day bars stay out: the
    /// page lists those. `tree`, when given, counts the to-dos inside each to-do's block and
    /// marks the ones made for a thing, whose kind `kind` reads, or the tree alone.
    public init(
        _ plan: CalendarDays, hours: ClosedRange<Int> = firstHourShown...lastHourShown, tree: Tree? = nil, kind: ((UUID) -> PageKind?)? = nil
    ) {
        let blocks = plan.blocks(in: 0)
        let asked = DayHours(hours)
        hoursAsked = asked
        let first = min(asked.first, (blocks.map(\.start).min() ?? asked.first * 60) / 60)
        let last = max(asked.last, ((blocks.map(\.end).max() ?? 0) + 59) / 60)
        firstHour = max(0, first)
        lastHour = min(24, last)
        let (low, high) = (firstHour * 60, lastHour * 60)
        entries = blocks.compactMap { block in
            let start = max(low, block.start), end = min(high, block.end)
            guard start < end else { return nil }
            return Entry(block: block, start: start, end: end)
        }
        now = plan.now.flatMap { $0.column == 0 && $0.minutes >= low && $0.minutes <= high ? $0.minutes : nil }
        day = plan.days.first?.date
        calendar = plan.calendar
        var progress: [UUID: String] = [:]
        var marks: [UUID: MadeTimeMark] = [:]
        if let tree {
            let index = tree.titles
            for entry in entries where !entry.isEvent && progress[entry.block.entry] == nil && marks[entry.block.entry] == nil {
                let counted = tree.progress(of: entry.block.entry, index: index)
                if let text = Rail.progress(done: counted.done, total: counted.total) { progress[entry.block.entry] = text }
                if let mark = MadeTimeMark(entry.block.entry, in: tree, index: index, kind: kind) { marks[entry.block.entry] = mark }
            }
        }
        self.progress = progress
        self.marks = marks
    }

    /// How many hours the column draws.
    public var hourCount: Int { lastHour - firstHour }

    /// The hour the column opens scrolled to: with the hours from midnight, the usual first
    /// hour, or the now line's on today; nil to open at the top.
    public var opensAtHour: Int? {
        hoursAsked.opening(nowMinutes: now).map { max(firstHour, $0) }
    }

    /// The slot a to-do dropped `fraction` of the way down the column lands in. Nil outside the
    /// hours.
    public func slot(atFraction fraction: Double, length: Int?) -> HourSlot? {
        day.flatMap { HourSlot.drop(on: $0, atFraction: fraction, firstHour: firstHour, lastHour: lastHour, length: length, calendar: calendar) }
    }

    /// The slot a block's body lands in, dragged `minutes` down the column: its own day, the
    /// start by the quarter hour, kept inside the hours drawn, the length kept. Nil for a plan
    /// with no days.
    public func slot(moving entry: Entry, by minutes: Int) -> HourSlot? {
        guard var slot = day.map({ HourSlot.moving(entry.block, onto: $0, by: minutes, calendar: calendar) }) else { return nil }
        let (low, high) = (firstHour * 60, lastHour * 60)
        slot.start = min(max(low, slot.start), max(low, high - slot.length))
        return slot
    }

    /// The hour labels, "08" to "20" on a plain day with the hours asked by default, one per line.
    public var hours: [String] { (firstHour...lastHour).map { String(format: "%02d", $0) } }

    /// Where a minute of the day sits down the column: 0 at the first hour line, 1 at the last.
    public func position(ofMinutes minutes: Int) -> Double {
        Double(minutes - firstHour * 60) / Double(max(1, hourCount) * 60)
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
    /// Whether the hint over the hours is the touch screen's, "Hold and drag · 15:00".
    var touchHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RailHead(store: store)
            let column = store.railColumn
            HoursScroll(opensAt: DayColumnView.top(of: column), key: DayColumnView.scrollKey(column)) {
                DayColumnView(column: column, store: store, showsHead: false, onCarry: onCarry, touchHint: touchHint)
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

/// The rail's head: "Monday 30 November", Today, New to-do and the arrows to the days around
/// it, and the week strip under them.
struct RailHead: View {
    @ObservedObject var store: BudStore

    var body: some View {
        let day = store.railDay, calendar = store.calendar
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                // The whole title and Today in words where they fit; at the rail's width Today
                // turns to a glyph, then the title to its short form, which is cut short only
                // when even it does not fit.
                ViewThatFits(in: .horizontal) {
                    titleAndToday(Rail.title(day, calendar: calendar), glyph: false)
                    titleAndToday(Rail.title(day, calendar: calendar), glyph: true)
                    titleAndToday(Rail.shortTitle(day, calendar: calendar), glyph: true)
                }
                NewTodoButton(store: store, day: day, glyph: true)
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

    /// The title and Today after it, in words or as a glyph.
    private func titleAndToday(_ title: String, glyph: Bool) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .textRole(.heading)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Spacer(minLength: 8)
            if glyph {
                arrow("arrow.uturn.backward", label: "Back to today") { store.showRailToday() }
            } else {
                Button("Today") { store.showRailToday() }
                    .buttonStyle(.budSecondary)
                    .help("Back to today")
            }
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
    /// The hour labels' column: the rail's, or wider where an all-day row above keeps to one.
    var gutter: CGFloat = DayColumnView.railGutter
    /// Whether the hint over the hours is the touch screen's, "Hold and drag · 15:00".
    var touchHint = false
    /// The block whose body is in hand and the slot it would land in; no slot while it is off
    /// the hours.
    @State private var carrying: (id: String, slot: HourSlot?)? = nil
    /// The slot a to-do over the hours would land in.
    @State private var hovering: HourSlot? = nil
    /// The slot a drag across the empty hours spans while it moves.
    @GestureState private var making: HourSlot? = nil
    /// Told while a block is in hand, so the calendar does not page under it; nil on the rail.
    @Environment(\.calendarCarry) private var carryMark
    /// Whether a block is in hand; it resets when the carry ends or is cancelled.
    @GestureState private var holding = false

    /// The hour labels' column on the rail.
    static let railGutter: CGFloat = 32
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
        .onChange(of: holding) { _, now in carryMark?.active = now }
    }

    @ViewBuilder private var hours: some View {
        let span = Self.hourHeight * CGFloat(column.hourCount)
        GeometryReader { geo in
            let width = geo.size.width - gutter
            let origin = geo.frame(in: .named(Rail.pageSpace)).origin
            ZStack(alignment: .topLeading) {
                ForEach(Array(column.hours.enumerated()), id: \.offset) { index, label in
                    let top = Self.inset + CGFloat(index) * Self.hourHeight
                    Theme.line.frame(width: geo.size.width, height: 1).offset(y: top)
                    Text(label)
                        .textStyle(TextStyle(typeface: .text, size: 10, weight: 400))
                        .foregroundStyle(Theme.text3)
                        .offset(y: top + 6)
                }
                hourSpots(width: width, height: geo.size.height, span: span)
                ForEach(column.entries) { entry in
                    let top = y(entry.start, span: span)
                    ColumnBlock(
                        entry: entry, progress: entry.isEvent ? nil : column.progress[entry.block.entry],
                        mark: entry.isEvent ? nil : column.marks[entry.block.entry]
                    )
                        // A to-do's block carries the bud menu; an event none.
                        .budMenu(ifAny: entry.isEvent ? nil : entry.block.entry, store: store, block: !entry.block.isDue)
                        // An event's block opens its details instead.
                        .eventDetails(entry.block.event, store: store)
                        .eventMenu(entry.block.event, store: store)
                        .frame(width: max(10, width / CGFloat(entry.block.lanes) - 2), height: max(16, y(entry.end, span: span) - top - 2))
                        .opacity(carrying?.id == entry.id ? Self.liftedOpacity : 1)
                        .gesture(carry(entry, span: span, origin: origin), including: store?.carries(entry.block) == true ? .all : .subviews)
                        .overlay(alignment: .bottom) {
                            if let store, entry.block.event == nil, entry.end == entry.block.end,
                               store.tree.bud(entry.block.entry)?.stretches(calendar: store.calendar) == true {
                                LengthHandle(perMinute: pointsPerMinute(span)) { minutes in
                                    store.resize(entry.block.entry, to: HourSlot.stretched(entry.block.end - entry.block.start, by: minutes))
                                }
                            } else if let store, let event = entry.block.event, entry.end == entry.block.end, store.carriesEvent(event) {
                                LengthHandle(perMinute: pointsPerMinute(span)) { minutes in
                                    Task { await store.pullEvent(event, by: minutes) }
                                }
                            }
                        }
                        .offset(x: gutter + CGFloat(entry.block.lane) * width / CGFloat(entry.block.lanes), y: top + 1)
                }
                if let carrying, let slot = carrying.slot, let entry = column.entries.first(where: { $0.id == carrying.id }) {
                    let top = y(slot.start, span: span)
                    ColumnBlock(entry: entry, progress: nil, mark: column.marks[entry.block.entry])
                        .overlay(RoundedRectangle(cornerRadius: Radius.chip, style: .continuous).stroke(Theme.leaf, lineWidth: 1.5))
                        .frame(width: max(10, width - 2), height: max(16, y(slot.start + slot.length, span: span) - top - 2))
                        .offset(x: gutter, y: top + 1)
                        .allowsHitTesting(false)
                }
                if let slot = hovering {
                    let top = y(slot.start, span: span)
                    GhostSlot(slot: slot)
                        .frame(width: max(10, width - 2), height: max(16, y(slot.start + slot.length, span: span) - top - 2))
                        .offset(x: gutter, y: top + 1)
                        .allowsHitTesting(false)
                }
                if let slot = making {
                    let top = y(slot.start, span: span)
                    GhostSlot(slot: slot)
                        .frame(width: max(10, width - 2), height: max(16, y(slot.start + slot.length, span: span) - top - 2))
                        .offset(x: gutter, y: top + 1)
                        .allowsHitTesting(false)
                }
                if let now = column.now {
                    HStack(spacing: 0) {
                        Circle().fill(Theme.leaf).frame(width: 6, height: 6)
                        Theme.leaf.frame(height: 1.5)
                    }
                    .frame(width: width + 6, height: 6)
                    .offset(x: gutter - 6, y: y(now, span: span) - 3)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Now, \(CalendarDays.time(now))")
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .coordinateSpace(name: Self.space)
            .modifier(RailHourDrop(store: store, hovering: $hovering) { point, length in
                column.railSlot(atFraction: Double((point.y - Self.inset) / span), length: length)
            } onHover: { point, slot, name in
                guard let point else { onCarry?(nil); return }
                let landing = slot.map { RailLanding.makeTime($0, for: name) }
                let hint = touchHint ? landing?.touchHint : landing?.hint(calendar: column.calendar)
                onCarry?(RailCarry(entry: nil, point: CGPoint(x: origin.x + point.x, y: origin.y + point.y), hint: hint))
            })
        }
        .frame(height: span + 2 * Self.inset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Calendar")
        .accessibilityIdentifier("calendar-day-column")
        // The rail has no calendar around it, so the column holds the sheets its empty hours and
        // its events open.
        .newTodoHost(store)
    }

    static let space = "calendar-day-column-hours"

    /// How far down a column without its head the hour it opens at sits; nil to open at the top.
    static func top(of column: DayColumn) -> CGFloat? {
        column.opensAtHour.map { inset + CGFloat($0 - column.firstHour) * hourHeight }
    }

    /// What scrolls the column back to the hour it opens at when it changes: another day, or
    /// the hours turned to or from midnight.
    static func scrollKey(_ column: DayColumn) -> String {
        "\(column.day?.timeIntervalSinceReferenceDate ?? 0)-\(column.opensAtHour != nil)"
    }

    /// The empty hours offer New to-do here at the slot a drop there would take, and a drag
    /// across them makes the slot it spans; the blocks over them keep their own menu.
    private func hourSpots(width: CGFloat, height: CGFloat, span: CGFloat) -> some View {
        let column = column
        let hours = DragCreate.Hours(
            days: column.day.map { [$0] } ?? [], width: max(0, width), top: Self.inset, perMinute: pointsPerMinute(span),
            firstHour: column.firstHour, lastHour: column.lastHour
        )
        return Color.clear
            .frame(width: max(0, width), height: height)
            .newTodoSpot(hours: hours, making: $making) { point in
                column.railSlot(atFraction: Double((point.y - Self.inset) / span), length: HourSlot.defaultLength).map { NewTodoHere($0) }
            }
            .offset(x: gutter)
    }

    /// How faded a block in hand is where it was.
    static let liftedOpacity = 0.35

    private func pointsPerMinute(_ span: CGFloat) -> CGFloat {
        HourSlot.perMinute(span: span, hours: column.hourCount)
    }

    /// The drag on a block's body: the ghost at the slot it would land in while it moves, the
    /// move when it lets go in the hours, and the time taken off when it lets go off the
    /// column's leading edge, on the page beside it. Off the column the page draws the block
    /// under the pointer with the hint the landing gives. An event moves in the hours only:
    /// let go off them it stays, and while it is being written it stays drawn where it lands.
    private func carry(_ entry: DayColumn.Entry, span: CGFloat, origin: CGPoint) -> some Gesture {
        let perMinute = pointsPerMinute(span)
        func landing(_ value: DragGesture.Value) -> RailLanding? {
            column.landing(carrying: entry, by: Int((value.translation.height / perMinute).rounded()), onRail: value.location.x >= 0)
        }
        // An event's ends, moved by the drag while the pointer is on the column: its own
        // minutes kept, by the quarter hour; nil off it, where it stays.
        func ends(_ value: DragGesture.Value) -> (event: CalendarEvent, ends: EventEnds)? {
            guard value.location.x >= 0, let id = entry.block.event, let event = store?.calendarEventsByID[id] else { return nil }
            return (event, column.ends(moving: event, by: Int((value.translation.height / perMinute).rounded())))
        }
        return BlockCarry.gesture(in: .named(Self.space), holding: $holding) { value in
            if entry.isEvent {
                carrying = (entry.id, ends(value)?.ends.slot(calendar: column.calendar))
                onCarry?(nil)
                return
            }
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
            if let id = entry.block.event {
                guard let moved = ends(value), moved.ends != moved.event.ends else { return }
                carrying = (entry.id, moved.ends.slot(calendar: column.calendar))
                Task {
                    await store.moveEvent(id, to: moved.ends)
                    if carrying?.id == entry.id { carrying = nil }
                }
                return
            }
            switch landing(value) {
            case .move(let slot)?: store.move(entry.block.entry, to: slot)
            case .unschedule?: store.unschedule(entry.block.entry)
            case .makeTime?, nil: break
            }
        }
    }

    /// Where a minute of the day sits down a column of `span` points.
    private func y(_ minutes: Int, span: CGFloat) -> CGFloat {
        Self.inset + CGFloat(column.position(ofMinutes: minutes)) * span
    }
}

/// Hours that take a to-do, a project, an area, a folder, a document or a file dragged from
/// anywhere. As it comes over them what it carries is read and checked, as `RailDrop` reads it:
/// only what the rail takes shows the ghost at the slot under the pointer and the page's hint;
/// anything else is refused. Dropped, a to-do takes that slot with its own length, or half an
/// hour when it has none; anything else gets a new to-do there for an hour that links to it.
/// Left off in a still picture, which cannot draw a drop destination.
private struct RailHourDrop: ViewModifier {
    @Environment(\.stillPicture) private var still
    let store: BudStore?
    @Binding var hovering: HourSlot?
    let slot: (CGPoint, Int?) -> HourSlot?
    let onHover: (CGPoint?, HourSlot?, String?) -> Void
    /// What is in hand once it is read and checked.
    @State private var inHand: RailDrop?

    func body(content: Content) -> some View {
        if still || store == nil {
            content
        } else {
            content.onDrop(of: [.text], delegate: Delegate(store: store, hovering: $hovering, inHand: $inHand, slot: slot, onHover: onHover))
        }
    }

    private struct Delegate: DropDelegate {
        let store: BudStore?
        @Binding var hovering: HourSlot?
        @Binding var inHand: RailDrop?
        let slot: (CGPoint, Int?) -> HourSlot?
        let onHover: (CGPoint?, HourSlot?, String?) -> Void

        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }

        func dropEntered(info: DropInfo) {
            inHand = nil
            read(info) { drop in inHand = drop }
        }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard let inHand else {
                clear()
                return DropProposal(operation: .forbidden)
            }
            let under = slot(info.location, inHand.length)
            if under != hovering { hovering = under }
            onHover(info.location, under, inHand.name)
            return DropProposal(operation: under == nil ? .forbidden : .move)
        }

        func dropExited(info: DropInfo) {
            clear()
            inHand = nil
        }

        func performDrop(info: DropInfo) -> Bool {
            let location = info.location
            let held = inHand
            clear()
            inHand = nil
            guard let store else { return false }
            if let held {
                guard let target = slot(location, held.length) else { return false }
                return MainActor.assumeIsolated { Self.land(held, in: target, store: store) }
            }
            // Not read while it hovered: read it now and land it once it is.
            guard info.hasItemsConforming(to: [.text]) else { return false }
            read(info) { drop in
                guard let target = slot(location, drop.length) else { return }
                _ = Self.land(drop, in: target, store: store)
            }
            return true
        }

        /// A to-do takes the slot; anything else gets a to-do there that makes time for it.
        @MainActor private static func land(_ drop: RailDrop, in target: HourSlot, store: BudStore) -> Bool {
            switch drop {
            case .schedule(let id, _): return store.schedule(id, in: target)
            case .makeTime(let thing, let name): return store.makeTime(for: thing, named: name, in: target) != nil
            }
        }

        private func clear() {
            if hovering != nil { hovering = nil }
            onHover(nil, nil, nil)
        }

        /// Reads what the drag carries, on the main actor: a bud's id or a file's address the
        /// rail takes; nothing for any other text.
        private func read(_ info: DropInfo, _ then: @escaping @MainActor (RailDrop) -> Void) {
            guard let provider = info.itemProviders(for: [.text]).first, let store else { return }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? NSString else { return }
                let string = text as String
                Task { @MainActor in
                    guard let drop = RailDrop.read(string, in: store.tree, vaultFolder: store.vaultFolder) else { return }
                    then(drop)
                }
            }
        }
    }
}

/// The slot a to-do over the hours would land in, or a drag across them would make: a leaf
/// outline with the time range it would take, "10:00–11:30".
struct GhostSlot: View {
    let slot: HourSlot

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        Text(DragCreate.line(slot))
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
/// screen it starts after a long press, so a pan still scrolls the hours. `holding` is on while
/// the block is in hand and goes off when the carry ends or is cancelled.
enum BlockCarry {
    static func gesture<Space: CoordinateSpaceProtocol>(
        in space: Space, holding: GestureState<Bool>, changed: @escaping (DragGesture.Value) -> Void,
        ended: @escaping (DragGesture.Value) -> Void
    ) -> AnyGesture<Void> {
        #if os(macOS)
        AnyGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: space)
                .updating(holding) { _, state, _ in state = true }
                .onChanged(changed).onEnded(ended).map { _ in () }
        )
        #else
        AnyGesture(
            LongPressGesture(minimumDuration: 0.35)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: space))
                .updating(holding) { value, state, _ in if case .second(true, _?) = value { state = true } }
                .onChanged { value in if case .second(true, let drag?) = value { changed(drag) } }
                .onEnded { value in if case .second(true, let drag?) = value { ended(drag) } }
                .map { _ in () }
        )
        #endif
    }
}

/// One block of the column: a to-do in its thread's tone with a bar down its leading edge, an
/// event in its calendar's tint or the neutral fill, read only. Its time under the title where the block is tall
/// enough, with "1 of 4" after it when the to-do has to-dos inside.
struct ColumnBlock: View {
    let entry: DayColumn.Entry
    var progress: String? = nil
    /// The link mark and the thing's emoji of a to-do made for a thing, and its line.
    var mark: MadeTimeMark? = nil

    var body: some View {
        let block = entry.block
        let tint = entry.isEvent ? CalendarTint.of(block.color) : nil
        let tone = entry.isEvent ? tint?.inkColor ?? Theme.lineStrong : block.isLate ? Theme.rose : Color(block.tone.tone)
        let ink = entry.isEvent ? tint?.inkColor ?? Theme.text : block.isDone ? Theme.text3 : tone
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if let mark {
                        Image(systemName: "link")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                        Group {
                            if let emoji = mark.emoji { Text(emoji) } else { Image(systemName: mark.symbol).imageScale(.small) }
                        }
                        .accessibilityHidden(true)
                    }
                    Text(block.title)
                        .strikethrough(block.isDone, color: Theme.text3)
                }
                .textStyle(TextStyle(typeface: .text, size: 12, weight: 500))
                .foregroundStyle(ink)
                .lineLimit(1)
                if geo.size.height >= 36 {
                    Text([block.time, progress, mark?.line].compactMap { $0 }.joined(separator: " · "))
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
        .background(entry.isEvent ? tint?.fillColor ?? Theme.line : Color(block.tone.soft), in: shape)
        .overlay(alignment: .leading) { tone.frame(width: 2) }
        .clipShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([block.accessibilityText, mark?.line].compactMap { $0 }.joined(separator: ", "))
    }
}
#endif
