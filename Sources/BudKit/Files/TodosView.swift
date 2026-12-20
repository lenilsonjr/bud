#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The To-dos view: every to-do the chips ask for, grouped by area, drawn with the day's rows.
/// The chips toggle and the list follows; "Save view…" keeps them under a name.
struct TodosView: View {
    @ObservedObject var store: BudStore
    @State private var filters = ViewFilter.opening
    @State private var saving = false
    @StateObject private var focus = TodoFocus()

    var body: some View {
        let found = ViewQuery(filters).todos(in: store.tree, now: store.now, calendar: store.calendar)
        let groups = ViewQuery.groups(of: found, in: store.tree, folders: store.madeFolders)
        let count = found.count
        ViewPageFrame(title: "To-dos", store: store) {
            ViewHead(ViewText.todos(count: count, filters: filters)) {
                Button {
                    saving = true
                } label: {
                    Label("Save view…", systemImage: "bookmark")
                }
                .buttonStyle(.budSecondary)
                .disabled(filters.isEmpty)
                .popover(isPresented: $saving, arrowEdge: .bottom) {
                    SaveViewForm { name in
                        saving = false
                        store.saveView(name, filters: filters)
                    }
                }
            }
            FilterChips(offered: ViewFilter.offered(in: store.tree, on: filters), on: filters, tags: store.tree.tagCounts().map(\.tag)) {
                filters = ViewFilter.toggling($0, in: filters)
            }
            ViewGroups(store: store, focus: focus, groups: groups)
        }
    }
}

/// A saved view's page: its name, the day it was saved, the chips it asks with, and every to-do
/// they find with its crumb above it. "Edit view" lets the chips and the name change, or the
/// view go.
struct SavedViewPage: View {
    @ObservedObject var store: BudStore
    let view: SavedView
    @State private var editing = false
    @State private var name = ""

    var body: some View {
        // A flat list, each row with its crumb, so a to-do inside another that answers shows too.
        let ids = view.query.todos(in: store.tree, now: store.now, calendar: store.calendar).map(\.id)
        ViewPageFrame(title: view.name, store: store) {
            ViewHead(ViewText.saved(view, calendar: store.calendar)) {
                HStack(spacing: 8) {
                    if editing {
                        Button("Delete view", role: .destructive) { store.deleteView(view.id) }
                            .buttonStyle(.budGhost)
                    }
                    Button {
                        if editing { store.editView(view.id, name: name) } else { name = view.name }
                        editing.toggle()
                    } label: {
                        Label(editing ? "Done" : "Edit view", systemImage: editing ? "checkmark" : "slider.horizontal.3")
                    }
                    .buttonStyle(.budSecondary)
                }
            }
            if editing {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .textRole(.heading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).strokeBorder(Theme.leafLine, lineWidth: 1.5))
                    .onSubmit {
                        store.editView(view.id, name: name)
                        editing = false
                    }
                FilterChips(offered: ViewFilter.offered(in: store.tree, on: view.filters), on: view.filters, tags: store.tree.tagCounts().map(\.tag)) {
                    let next = ViewFilter.toggling($0, in: view.filters)
                    store.editView(view.id, filters: next)
                }
            } else {
                FilterChips(offered: view.filters, on: view.filters, tags: nil) { _ in }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(ids, id: \.self) { id in
                    if let bud = store.tree.bud(id) {
                        SavedViewRow(bud: bud, store: store)
                    }
                }
                if ids.isEmpty {
                    Text(ViewText.todosEmpty)
                        .textRole(.body)
                        .foregroundStyle(Theme.text3)
                }
            }
        }
    }
}

/// The page every view shares: the bar with its name on the day face, then the page in the
/// reading column.
struct ViewPageFrame<Content: View>: View {
    let title: String
    @ObservedObject var store: BudStore
    @ViewBuilder var content: () -> Content
    @Environment(\.compact) private var compact

    var body: some View {
        VStack(spacing: 0) {
            if store.dayFace && !compact {
                HStack {
                    Text(title)
                        .textRole(.body)
                        .foregroundStyle(Theme.text2)
                    Spacer()
                }
                .padding(.horizontal, 24)
                .frame(height: 40)
                .rowHairline()
            }
            MaybeScroll {
                VStack(alignment: .leading, spacing: 24) {
                    content()
                }
                .padding(.top, 20)
                .pageColumn()
            }
        }
    }
}

/// The head of a view's page: the eyebrow in the accent, the name, the count or date under it,
/// and the page's own control at the right. The iPhone draws the name and the line alone.
struct ViewHead<Trailing: View>: View {
    let text: ViewHeadText
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.compact) private var compact

    init(_ text: ViewHeadText, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.text = text
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                if !compact {
                    Text(text.eyebrow)
                        .textRole(.eyebrow)
                        .foregroundStyle(Theme.leaf)
                }
                Text(text.title)
                    .textRole(.title)
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                if let line = text.line {
                    Text(line)
                        .textRole(.body)
                        .foregroundStyle(Theme.text3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
    }
}

extension ViewHead where Trailing == EmptyView {
    init(_ text: ViewHeadText) {
        self.init(text) { EmptyView() }
    }
}

/// The row of chips: each one offered, the ones on in the accent with a tick, and "+ Add" with
/// every tag when `tags` is given.
struct FilterChips: View {
    let offered: [ViewFilter]
    let on: [ViewFilter]
    let tags: [String]?
    let toggle: (ViewFilter) -> Void

    var body: some View {
        WrapStack(spacing: 8) {
            ForEach(offered, id: \.self) { filter in
                FilterChip(filter: filter, on: on.contains(filter)) { toggle(filter) }
            }
            if let tags, !tags.isEmpty {
                Menu {
                    ForEach(tags, id: \.self) { tag in
                        let filter = ViewFilter.tag(BudTags.key(tag))
                        Button {
                            toggle(filter)
                        } label: {
                            if on.contains(filter) { Label("#\(tag)", systemImage: "checkmark") } else { Text("#\(tag)") }
                        }
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                        .textRole(.body)
                        .foregroundStyle(Theme.text3)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }
}

/// One chip: its word in a capsule, in the accent with a tick while on.
struct FilterChip: View {
    let filter: ViewFilter
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if on {
                    Image(systemName: "checkmark")
                        .imageScale(.small)
                }
                Text(filter.label)
                    .textRole(.body)
            }
            .foregroundStyle(on ? Theme.leaf : Theme.text2)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(on ? Theme.leafSoft : Theme.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? Theme.leafLine : Theme.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The To-dos view's groups: each area's emoji and name over its to-dos, drawn with the rows the
/// day's list draws, one card open at a time across them. The groups share one ring with the
/// ring's whole table of keys: ↑ and ↓ step on from one group's last line to the next one's
/// first, and the first group takes the keyboard as the page shows.
private struct ViewGroups: View {
    @ObservedObject var store: BudStore
    @ObservedObject var focus: TodoFocus
    let groups: [ViewGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            // Keyed by the area, so a group's list lives on as its to-dos change and keeps its ring
            // and its keyboard.
            ForEach(Array(groups.enumerated()), id: \.element.key) { index, group in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let area = group.area { BudMarkView(mark: area.mark) }
                        Text(group.area?.name ?? group.title)
                    }
                    .textRole(.cardTitle)
                    .foregroundStyle(Theme.text2)
                    // ⌘↑ and ⌘↓ move only the lines under an unfolded to-do: the query orders the
                    // groups' own lines.
                    TodoList(
                        store: store, focus: focus, ids: group.todos, takesKeys: index == 0, ringKeys: true, sortedTop: true,
                        shared: true, opensNewProjects: true, onStepOut: stepOut)
                }
            }
            if groups.isEmpty {
                Text(ViewText.todosEmpty)
                    .textRole(.body)
                    .foregroundStyle(Theme.text3)
            }
        }
    }

    /// ↑ or ↓ past a group's first or last line: the ring goes on through every group's lines,
    /// held at the first and the last.
    private func stepOut(_ offset: Int) -> Bool {
        let lookup = TodoLookup(store.tree, places: store.vaultPlaces, folders: store.madeFolders)
        let order = groups.flatMap { TodoLine.lines($0.todos, in: lookup, unfolded: focus.unfolded, open: focus.open).map(\.id) }
        focus.step(offset, through: order)
        return true
    }
}

private extension ViewGroup {
    /// What keeps a group the same group as its to-dos change: its area, or none.
    var key: String { area?.id.uuidString ?? "none" }
}

/// One row of a saved view: the box, the crumb above the name, and the due chip at the right
/// when the to-do has a deadline. A click opens its page.
private struct SavedViewRow: View {
    let bud: Bud
    @ObservedObject var store: BudStore

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            TodoCheckbox(done: bud.isDone) { store.toggle(bud.id) }
            VStack(alignment: .leading, spacing: 2) {
                let crumbs = store.tree.breadcrumb(of: bud.id)
                if !crumbs.isEmpty {
                    Text(crumbs.joined(separator: " › "))
                        .textRole(.caption)
                        .lineLimit(1)
                        .foregroundStyle(Theme.text3)
                }
                Text(AreaRow(bud).shown)
                    .textRole(.body)
                    .strikethrough(bud.isDone)
                    .foregroundStyle(bud.isDone ? Theme.text3 : Theme.text)
            }
            Spacer(minLength: 12)
            if let due = bud.due {
                Text(ViewText.due(due, calendar: store.calendar))
                    .textRole(.label)
                    .foregroundStyle(Theme.leaf)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.leafSoft, in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 12)
        .rowHairline()
        .contentShape(Rectangle())
        .onTapGesture { store.openPage(bud.id) }
        .budMenu(bud.id, store: store)
    }
}

/// The name a view is saved under, asked in a small form.
private struct SaveViewForm: View {
    let save: (String) -> Void
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .textRole(.body)
                .focused($focused)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).strokeBorder(Theme.leafLine, lineWidth: 1.5))
                .onSubmit { if SavedView.clean(name) != nil { save(name) } }
            HStack {
                Spacer()
                Button("Save") { save(name) }
                    .buttonStyle(.budPrimary)
                    .disabled(SavedView.clean(name) == nil)
            }
        }
        .padding(14)
        .frame(width: 260)
        .onAppear { focused = true }
    }
}
#endif
