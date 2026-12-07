#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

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
        let lookup = TodoLookup(store.tree)
        let results = TodoSearch(query).results(in: store.tree)
        let found = Found(results: results, lookup: lookup, count: TodoSearch.countLine(results, in: lookup))
        (key, last) = ((query, store.treeGeneration), found)
        return found
    }
}

/// The New to-do link at the top right of a calendar, opening the sheet for `day`; in the
/// rail's head, where room is short, a plus.
struct NewTodoButton: View {
    @ObservedObject var store: BudStore
    let day: Date
    var glyph = false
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
        .accessibilityIdentifier(glyph ? "rail-new-todo" : "calendar-new-todo")
        .sheet(isPresented: $open) {
            NewTodoSheet(store: store, draft: .on(day, now: store.now, calendar: store.calendar)) { open = false }
        }
    }
}

/// Opens the new to-do sheet for a spot on the calendar; the nearest `NewTodoHost` sets it.
private struct NewTodoHereKey: EnvironmentKey {
    static let defaultValue: ((NewTodoHere) -> Void)? = nil
}

extension EnvironmentValues {
    var newTodoHere: ((NewTodoHere) -> Void)? {
        get { self[NewTodoHereKey.self] }
        set { self[NewTodoHereKey.self] = newValue }
    }
}

/// Holds the new to-do sheet the spots inside it open: one sheet for a whole calendar, so a
/// spot holds no presenter of its own. Nothing without a store.
struct NewTodoHost: ViewModifier {
    let store: BudStore?
    @State private var pending: Pending?

    struct Pending: Identifiable {
        let id = UUID()
        let draft: NewTodoDraft
    }

    func body(content: Content) -> some View {
        if let store {
            content
                .environment(\.newTodoHere, { here in
                    pending = Pending(draft: here.draft(now: store.now, calendar: store.calendar))
                })
                .sheet(item: $pending) { pending in
                    NewTodoSheet(store: store, draft: pending.draft) { self.pending = nil }
                }
        } else {
            content
        }
    }
}

/// An empty spot on the calendar: a right-click, a control-click or a long-press offers New
/// to-do here, and an option-click on a Mac opens the sheet at once. Blocks drawn over the spot
/// keep their own menu. Nothing outside a host, or in a still picture.
struct NewTodoSpot: ViewModifier {
    @Environment(\.newTodoHere) private var open
    @Environment(\.stillPicture) private var still
    let here: NewTodoHere

    func body(content: Content) -> some View {
        if let open, !still {
            content
                .contentShape(Rectangle())
                .contextMenu {
                    Button(NewTodoHere.title, systemImage: "plus") { open(here) }
                }
                #if os(macOS)
                .gesture(TapGesture().modifiers(.option).onEnded { open(here) })
                #endif
        } else {
            content
        }
    }
}

extension View {
    /// Hosts the new to-do sheet for the spots inside.
    func newTodoHost(_ store: BudStore?) -> some View { modifier(NewTodoHost(store: store)) }

    /// Makes this an empty spot that offers New to-do here.
    func newTodoSpot(_ here: NewTodoHere) -> some View { modifier(NewTodoSpot(here: here)) }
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

/// The bottom edge of a to-do's block: dragging it changes the to-do's length by the quarter
/// hour. `perMinute` is how many points a minute takes down the hours.
struct LengthHandle: View {
    let store: BudStore
    let block: CalendarDays.Block
    let perMinute: CGFloat

    var body: some View {
        Color.clear
            .frame(height: 6)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2).onEnded { value in
                    guard perMinute > 0 else { return }
                    let minutes = Int((value.translation.height / perMinute).rounded())
                    store.resize(block.entry, to: HourSlot.stretched(block.end - block.start, by: minutes))
                }
            )
            .accessibilityHidden(true)
    }
}
#endif
