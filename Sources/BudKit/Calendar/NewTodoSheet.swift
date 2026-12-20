#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The new to-do sheet, opened by New to-do on the calendar and on the day's column: the name
/// with its slot beside it, the slot's day, start and length, a search over every open to-do
/// that takes `#tag` and plain words, the to-dos it finds to pick, and Create, which plants one
/// to-do in the Inbox holding a link to each picked one.
struct NewTodoSheet: View {
    @ObservedObject var store: BudStore
    @State var draft: NewTodoDraft
    let close: () -> Void
    /// The search's last answer, kept while the query and the tree stay as they were, so typing
    /// the name searches nothing.
    @State private var cache = SearchCache()
    /// The name takes the keyboard as the sheet opens.
    @FocusState private var naming: Bool

    var body: some View {
        let found = cache.found(draft.query, in: store)
        let picked = draft.pickedTodos(in: store.tree)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                TextField("Name the to-do", text: $draft.name)
                    .textFieldStyle(.plain)
                    .textStyle(TextStyle(typeface: .display, size: 22, weight: 500))
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("new-todo-name")
                    .focused($naming)
                Text(draft.slotLine(now: store.now, calendar: store.calendar))
                    .textStyle(TextStyle(typeface: .mono, size: 12, weight: 400))
                    .foregroundStyle(Theme.text2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.canvas, in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
            }
            slot
            search(count: found.count)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !picked.isEmpty {
                        section("Picked")
                        ForEach(picked, id: \.id) { bud in row(bud, area: found.lookup.area(of: bud.id)) }
                        section("Found")
                    }
                    ForEach(found.results.filter { !draft.picked.contains($0.id) }, id: \.id) { bud in
                        row(bud, area: found.lookup.area(of: bud.id))
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: 300)
            HStack(spacing: 10) {
                Text(draft.summary)
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
                Spacer(minLength: 10)
                Button(action: close) { BudButtonLabel(title: "Cancel") }
                    .buttonStyle(.budSecondary)
                    .keyboardShortcut(.cancelAction)
                Button(action: create) { BudButtonLabel(title: "Create") }
                    .buttonStyle(.budPrimary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.canCreate)
            }
        }
        .padding(20)
        .frame(minWidth: 520)
        .background(Theme.surface)
        .textRole(.body)
        .tint(Theme.leaf)
        .accessibilityIdentifier("new-todo-sheet")
        .defaultFocus($naming, true)
        .takesKeyboard($naming)
    }

    /// The day, the start and the length, as plain controls.
    private var slot: some View {
        HStack(spacing: 12) {
            DatePicker("Day", selection: day, displayedComponents: .date)
                .labelsHidden()
            Picker("Start", selection: $draft.slot.start) {
                ForEach(Array(stride(from: 0, to: 24 * 60, by: HourSlot.step)), id: \.self) { Text(CalendarDays.time($0)).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Picker("Length", selection: $draft.slot.length) {
                ForEach([15, 30, 45, 60, 90, 120, 180, 240], id: \.self) { Text(TodoText.length($0)).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 0)
        }
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .textRole(.eyebrow)
            .foregroundStyle(Theme.text3)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private var day: Binding<Date> {
        Binding(get: { draft.slot.day }, set: { draft.slot.day = store.calendar.startOfDay(for: $0) })
    }

    private func search(count: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.text3)
                .accessibilityHidden(true)
            TextField("Find a to-do, or #tag", text: $draft.query)
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.text)
                .accessibilityIdentifier("new-todo-search")
            Text(count)
                .textStyle(TextStyle(typeface: .mono, size: 11, weight: 400))
                .foregroundStyle(Theme.text3)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).stroke(Theme.leafLine, lineWidth: 1))
    }

    private func row(_ bud: Bud, area: AreaRow?) -> some View {
        let picked = draft.picked.contains(bud.id)
        return Button { draft.toggle(bud.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(picked ? Theme.leaf : Theme.text3)
                    .accessibilityHidden(true)
                Text(bud.text)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let area {
                    Text(area.name)
                        .textRole(.caption)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(bud.text)
        .accessibilityHint(picked ? "Unpick" : "Pick")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func create() {
        guard draft.canCreate else { return }
        store.createTodo(draft)
        close()
    }
}

/// The search's last answer and the query and tree it was read from. A class, so keeping an
/// answer does not redraw the sheet.
final class SearchCache {
    struct Found {
        let results: [Bud]
        let lookup: TodoLookup
        /// "6 open, in 4 areas".
        let count: String
    }

    private var key: (query: String, generation: Int)?
    private var last: Found?

    @MainActor func found(_ query: String, in store: BudStore) -> Found {
        if let last, let key, key.query == query, key.generation == store.treeGeneration { return last }
        let lookup = TodoLookup(store.tree, folders: store.madeFolders)
        let results = TodoSearch(query).results(in: store.tree)
        let found = Found(results: results, lookup: lookup, count: TodoSearch.countLine(results, in: lookup))
        (key, last) = ((query, store.treeGeneration), found)
        return found
    }
}

/// The New to-do link at the top right of a calendar, opening the sheet for `day`; in the
/// rail's head and the phone's calendar head, where room is short, a plus.
struct NewTodoButton: View {
    @ObservedObject var store: BudStore
    let day: Date
    var glyph = false
    /// The button's identifier; nil for the rail's glyph or the calendar's word.
    var identifier: String? = nil
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            if glyph {
                Image(systemName: "plus")
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            } else {
                Text("New to-do")
            }
        }
        .buttonStyle(.plain)
        .textStyle(TextStyle(typeface: .text, size: 13, weight: 500))
        .foregroundStyle(Theme.leaf)
        .help("A to-do for a slot, with to-dos linked inside")
        .accessibilityLabel("New to-do")
        .accessibilityIdentifier(identifier ?? (glyph ? "rail-new-todo" : "calendar-new-todo"))
        .sheet(isPresented: $open) {
            NewTodoSheet(store: store, draft: .on(day, now: store.now, calendar: store.calendar)) { open = false }
        }
    }
}

/// Opens the new to-do sheet, or the new event sheet, for a spot on the calendar. The nearest
/// `NewTodoHost` keeps one for its whole life and puts it in the environment, so the spots under
/// it see the same one on every render and are not drawn again when the host is.
final class NewTodoOpener: ObservableObject {
    /// What a spot opens.
    enum Sheet {
        case todo, event
    }

    struct Pending: Identifiable {
        /// What the open sheet makes: a to-do, or an event in one of these calendars; or the
        /// event it changes.
        enum Content {
            case todo
            case event([SourceStore.EventCalendar])
            case edit(CalendarEvent)
        }

        let id = UUID()
        let here: NewTodoHere
        var content: Content
    }

    @Published var pending: Pending?
    /// The calendar the spots' days are read in, for the menu's preview.
    var calendar = Calendar.current
    /// The calendars a new event can go to, as the host last read them.
    var calendars: [SourceStore.EventCalendar] = [] {
        didSet {
            // An open event sheet follows the calendars offered.
            if case .some(.event) = pending?.content, calendars != oldValue { pending?.content = .event(calendars) }
        }
    }

    func open(_ here: NewTodoHere, as sheet: Sheet = .todo) {
        switch sheet {
        case .todo: pending = Pending(here: here, content: .todo)
        case .event: pending = Pending(here: here, content: .event(calendars))
        }
    }

    /// Opens the event sheet on an event, to change it.
    func edit(_ event: CalendarEvent) {
        pending = Pending(here: NewTodoHere(day: calendar.startOfDay(for: event.start)), content: .edit(event))
    }

    /// Closes the sheet `id` names, and none opened after it.
    func close(_ id: UUID) {
        if pending?.id == id { pending = nil }
    }
}

private struct NewTodoOpenerKey: EnvironmentKey {
    static let defaultValue: NewTodoOpener? = nil
}

private struct NewEventOfferedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var newTodoOpener: NewTodoOpener? {
        get { self[NewTodoOpenerKey.self] }
        set { self[NewTodoOpenerKey.self] = newValue }
    }

    /// Whether the spots offer New event here: a calendar account is read on this device.
    var newEventOffered: Bool {
        get { self[NewEventOfferedKey.self] }
        set { self[NewEventOfferedKey.self] = newValue }
    }
}

/// Holds the new to-do and new event sheets the spots inside it open: one sheet for a whole
/// calendar, so a spot holds no presenter of its own. Nothing without a store.
struct NewTodoHost: ViewModifier {
    let store: BudStore?
    @StateObject private var opener = NewTodoOpener()
    /// Whether a calendar account is read here, so the spots offer New event here.
    @State private var events = false

    func body(content: Content) -> some View {
        if let store {
            content
                .environment(\.newTodoOpener, opener)
                .environment(\.newEventOffered, events)
                .onAppear { opener.calendar = store.calendar }
                // Read again after each read of the sources, not on every render.
                .onReceive(store.$sources) { _ in
                    opener.calendars = store.eventCalendars
                    events = !opener.calendars.isEmpty
                }
                .sheet(item: $opener.pending) { pending in
                    switch pending.content {
                    case .todo:
                        NewTodoSheet(store: store, draft: pending.here.draft(now: store.now, calendar: store.calendar)) {
                            opener.close(pending.id)
                        }
                    case .event(let calendars):
                        EventSheet(
                            store: store, draft: .at(pending.here, calendars: calendars, now: store.now, calendar: store.calendar),
                            calendars: calendars
                        ) { opener.close(pending.id) }
                    case .edit(let event):
                        EventSheet(
                            store: store, draft: NewEventDraft(editing: event, calendar: store.calendar), calendars: opener.calendars,
                            editing: event
                        ) { opener.close(pending.id) }
                    }
                }
        } else {
            content
        }
    }
}

/// An empty stretch of the calendar: a right-click, a control-click or a long-press offers New
/// to-do here, and New event here when a calendar account is read; an option-click on a Mac
/// opens the to-do sheet at once, an option-shift-click the event sheet. A day cell names its one
/// spot; a stretch of hours or days reads the spot under the point with `read`, nil where there
/// is none. On a Mac a stretch of `hours` also takes a press and drag: `making` holds the slot
/// it spans while it moves, and letting go opens the event sheet on it, or the to-do sheet with
/// no calendar account. A day cell of a grid takes a drag across `days` the same way, all day
/// across them. Both reset when the drag ends or is cancelled. Blocks drawn over the stretch
/// keep their own menu and gestures. Nothing outside a host, or in a still picture.
struct NewTodoSpot: ViewModifier {
    @Environment(\.newTodoOpener) private var opener
    @Environment(\.stillPicture) private var still
    @Environment(\.newEventOffered) private var events
    /// The cell's one spot; nil for a stretch read by the point.
    var fixed: NewTodoHere? = nil
    var read: ((CGPoint) -> NewTodoHere?)? = nil
    /// The hours a drag across the stretch reads its slot from; nil takes no drag.
    var hours: DragCreate.Hours? = nil
    /// The slot a drag across the hours spans while it moves, for the view to draw.
    var making: GestureState<HourSlot?>? = nil
    /// The grid of days a drag from the cell reads; nil takes no drag.
    var days: DaySpanDrag? = nil
    #if os(macOS)
    /// Where the pointer last was, for the menu to read when it is chosen. A class, so the
    /// pointer moving draws nothing again.
    @State private var pointer = Pointer()

    final class Pointer {
        var point: CGPoint?
    }
    #endif

    func body(content: Content) -> some View {
        if let opener, !still {
            if let fixed {
                cell(content, here: fixed, opener: opener)
            } else if let read {
                stretch(content, read: read, opener: opener)
            } else {
                content
            }
        } else {
            content
        }
    }

    /// A day cell: the menu, with the day as its preview on a touch screen.
    private func cell(_ content: Content, here: NewTodoHere, opener: NewTodoOpener) -> some View {
        #if os(macOS)
        spanning(
            content
                .contentShape(Rectangle())
                .contextMenu { items({ here }, opener: opener) }
                .gesture(TapGesture().modifiers(.option).onEnded { opener.open(here) })
                .gesture(TapGesture().modifiers([.option, .shift]).onEnded { if events { opener.open(here, as: .event) } }),
            opener: opener
        )
        #else
        content
            .contentShape(Rectangle())
            .contextMenu { items({ here }, opener: opener) } preview: {
                SpotPreview(line: here.line(calendar: opener.calendar))
            }
        #endif
    }

    #if os(macOS)
    private func stretch(_ content: Content, read: @escaping (CGPoint) -> NewTodoHere?, opener: NewTodoOpener) -> some View {
        let pointer = pointer
        let view = content
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point): pointer.point = point
                case .ended: break
                }
            }
            .contextMenu { items({ pointer.point.flatMap(read) }, opener: opener) }
            .gesture(SpatialTapGesture().modifiers(.option).onEnded { value in
                if let here = read(value.location) { opener.open(here) }
            })
            .gesture(SpatialTapGesture().modifiers([.option, .shift]).onEnded { value in
                if events, let here = read(value.location) { opener.open(here, as: .event) }
            })
        return drawingHours(view, read: read, opener: opener)
    }

    /// The press and drag that draws a slot across empty hours and opens the sheet on it; the
    /// stretch as it is with no hours to read.
    @ViewBuilder
    private func drawingHours(_ view: some View, read: @escaping (CGPoint) -> NewTodoHere?, opener: NewTodoOpener) -> some View {
        if let hours, let making {
            view.gesture(
                DragGesture(minimumDistance: DragCreate.threshold)
                    .updating(making) { value, state, _ in
                        state = read(value.startLocation) == nil ? nil : hours.slot(from: value.startLocation, to: value.location)
                    }
                    .onEnded { value in
                        guard read(value.startLocation) != nil, let slot = hours.slot(from: value.startLocation, to: value.location) else { return }
                        opener.open(NewTodoHere(slot), as: events ? .event : .todo)
                    }
            )
        } else {
            view
        }
    }

    /// The press and drag from a day cell across the grid's days, which open the sheet all day
    /// across them; the cell as it is with no grid to read.
    @ViewBuilder
    private func spanning(_ view: some View, opener: NewTodoOpener) -> some View {
        if let days {
            view.gesture(
                DragGesture(minimumDistance: DragCreate.threshold, coordinateSpace: .named(days.space))
                    .updating(days.drawing) { value, state, _ in state = days.span(value.startLocation, value.location) }
                    .onEnded { value in
                        guard let span = days.span(value.startLocation, value.location) else { return }
                        opener.open(DragCreate.here(span), as: events ? .event : .todo)
                    }
            )
        } else {
            view
        }
    }
    #else
    private func stretch(_ content: Content, read: @escaping (CGPoint) -> NewTodoHere?, opener: NewTodoOpener) -> some View {
        content.overlay { TouchSpotMenu(read: read, opener: opener, events: events) }
    }
    #endif

    /// The menu's items; `here` reads the spot when one is chosen.
    @ViewBuilder
    private func items(_ here: @escaping () -> NewTodoHere?, opener: NewTodoOpener) -> some View {
        Button(NewTodoHere.title, systemImage: "plus") { if let spot = here() { opener.open(spot) } }
        if events {
            Button(NewEventDraft.menuTitle, systemImage: "calendar.badge.plus") { if let spot = here() { opener.open(spot, as: .event) } }
        }
    }
}

/// A menu's preview: the spot's day and time, since the spot itself is blank.
private struct SpotPreview: View {
    let line: String

    var body: some View {
        Text(line)
            .textStyle(TextStyle(typeface: .mono, size: 13, weight: 500))
            .foregroundStyle(Theme.leaf)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.surface)
    }
}

#if !os(macOS)
/// The long-press menu of an empty stretch on a touch screen. UIKit's menu says where the
/// finger is, which SwiftUI's does not; its preview is the spot's day and time, since the
/// stretch itself is blank. Pans still scroll the hours under it.
private struct TouchSpotMenu: UIViewRepresentable {
    let read: (CGPoint) -> NewTodoHere?
    let opener: NewTodoOpener
    let events: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.read = read
        context.coordinator.opener = opener
        context.coordinator.events = events
    }

    final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
        var read: ((CGPoint) -> NewTodoHere?)?
        weak var opener: NewTodoOpener?
        var events = false
        private var location: CGPoint = .zero

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let here = read?(location) else { return nil }
            self.location = location
            let line = here.line(calendar: opener?.calendar ?? .current)
            return UIContextMenuConfiguration(identifier: nil, previewProvider: {
                let preview = UIHostingController(rootView: SpotPreview(line: line))
                preview.preferredContentSize = preview.sizeThatFits(in: CGSize(width: 320, height: 80))
                return preview
            }, actionProvider: { [weak self, events] _ in
                var actions = [UIAction(title: NewTodoHere.title, image: UIImage(systemName: "plus")) { _ in self?.opener?.open(here) }]
                if events {
                    actions.append(UIAction(title: NewEventDraft.menuTitle, image: UIImage(systemName: "calendar.badge.plus")) { _ in
                        self?.opener?.open(here, as: .event)
                    })
                }
                return UIMenu(children: actions)
            })
        }

        /// The menu grows from the finger, not from the whole blank stretch.
        func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
            highlightPreviewForItemWithIdentifier identifier: any NSCopying
        ) -> UITargetedPreview? {
            guard let view = interaction.view else { return nil }
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = UIBezierPath(roundedRect: CGRect(x: location.x - 2, y: location.y - 2, width: 4, height: 4), cornerRadius: 2)
            return UITargetedPreview(view: view, parameters: parameters)
        }
    }
}
#endif

extension View {
    /// Hosts the new to-do sheet for the spots inside.
    func newTodoHost(_ store: BudStore?) -> some View { modifier(NewTodoHost(store: store)) }

    /// Makes this an empty stretch whose spots offer New to-do here, read from the point.
    func newTodoSpot(_ read: @escaping (CGPoint) -> NewTodoHere?) -> some View { modifier(NewTodoSpot(read: read)) }

    /// Makes this an empty stretch of `hours` whose spots offer New to-do here, read from the
    /// point, and on a Mac a press and drag across it makes the slot it spans, held in `making`
    /// while it moves.
    func newTodoSpot(
        hours: DragCreate.Hours, making: GestureState<HourSlot?>, _ read: @escaping (CGPoint) -> NewTodoHere?
    ) -> some View {
        modifier(NewTodoSpot(read: read, hours: hours, making: making))
    }

    /// Makes this an empty day cell that offers New to-do here on its day, and on a Mac with
    /// `days`, a press and drag from it across the grid's days.
    func newTodoSpot(_ here: NewTodoHere, days: DaySpanDrag? = nil) -> some View { modifier(NewTodoSpot(fixed: here, days: days)) }
}

/// A grid of days a drag from one of its cells spans: the space the pointer is read in, the
/// day under a point there, each a cell's own midnight and kept to the grid's edge, and the
/// span it lights while it moves.
struct DaySpanDrag {
    let space: String
    let day: (CGPoint) -> Date?
    let drawing: GestureState<ClosedRange<Date>?>

    /// The days from the one pressed to the one under the pointer; nil on one day.
    func span(_ press: CGPoint, _ current: CGPoint) -> ClosedRange<Date>? {
        guard let first = day(press), let now = day(current) else { return nil }
        return DragCreate.days(from: first, to: now)
    }
}

/// Hours that take a dragged to-do: dropped at a point, it gets the slot there. `slot` reads
/// the slot under a point for a to-do of a length. Left off in a still picture, which cannot
/// draw a drop destination.
struct HourDrop: ViewModifier {
    @Environment(\.stillPicture) private var still
    let store: BudStore?
    let slot: (CGPoint, Int?) -> HourSlot?

    func body(content: Content) -> some View {
        if still || store == nil {
            content
        } else {
            content.dropDestination(for: String.self) { items, location in
                guard let store, let id = items.first.flatMap(UUID.init(uuidString:)),
                      let bud = store.tree.bud(id), bud.isTodo,
                      let slot = slot(location, bud.length) else { return false }
                return store.schedule(id, in: slot)
            }
        }
    }
}

/// The bottom edge of a block: dragging it changes a to-do's length, or moves an event's end,
/// by the quarter hour. `perMinute` is how many points a minute takes down the hours;
/// `onPull` writes the whole minutes the edge was pulled down.
struct LengthHandle: View {
    let perMinute: CGFloat
    let onPull: (Int) -> Void

    var body: some View {
        Color.clear
            .frame(height: 6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2).onEnded { value in
                    guard perMinute > 0 else { return }
                    onPull(Int((value.translation.height / perMinute).rounded()))
                }
            )
            .accessibilityHidden(true)
    }
}
#endif
