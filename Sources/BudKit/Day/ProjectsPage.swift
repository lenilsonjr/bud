#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Projects: every open to-do with to-dos inside, across the areas. The ones on the calendar
/// today first, then each area, then the repeating ones. A row opens the project's page; ↑ and
/// ↓ ring one and ↩ opens it.
struct ProjectsPage: View {
    @ObservedObject var store: BudStore
    @Environment(\.keys) private var keys
    @State private var selected: UUID?
    @FocusState private var hasKeys: Bool

    var body: some View {
        let now = store.now, calendar = store.calendar
        let lines = store.projectLines
        let sections = ProjectSection.sections(lines, in: store.tree, on: now, calendar: calendar)
        let order = sections.flatMap { $0.lines.map(\.project.id) }
        MaybeScroll {
            VStack(alignment: .leading, spacing: 0) {
                Text("Projects")
                    .textRole(.display)
                    .foregroundStyle(Theme.text)
                Text(ProjectSection.summary(lines))
                    .textRole(.body)
                    .foregroundStyle(Theme.text2)
                    .padding(.top, 2)
                if lines.isEmpty {
                    Text("No projects yet.")
                        .textRole(.body)
                        .foregroundStyle(Theme.text3)
                        .padding(.top, 24)
                }
                ForEach(sections) { section in
                    ProjectSectionView(section: section, store: store, now: now, calendar: calendar, selected: hasKeys ? selected : nil) { store.openProject($0) }
                        .padding(.top, 24)
                }
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .focusable()
        .focused($hasKeys)
        .focusEffectDisabled()
        .onDayKeys({ DayKeys.listAction(for: $0, in: keys) }) { action in
            switch action {
            case .step(let offset):
                selected = DayKeys.step(selected, by: offset, in: order)
            case .open:
                guard let selected else { return false }
                store.openProject(selected)
            default:
                return false
            }
            return true
        }
        .onAppear { hasKeys = true }
    }
}

/// A group's header, its emoji and name, then its rows.
private struct ProjectSectionView: View {
    let section: ProjectSection
    /// The store each row's bud menu writes to.
    let store: BudStore
    let now: Date
    let calendar: Calendar
    /// The project the keyboard rings, if it is in this group.
    var selected: UUID?
    let open: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let mark = section.mark { BudMarkView(mark: mark).textRole(.label) }
                Text(section.title)
                    .textRole(.label)
                    .foregroundStyle(Theme.text2)
            }
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
            ForEach(section.lines, id: \.project.id) { line in
                ProjectRow(parts: ProjectRowParts(line, now: now, calendar: calendar)) { open(line.project.id) }
                    .budMenu(line.project.id, store: store, template: false)
                    .selectionRing(selected == line.project.id)
            }
        }
    }
}

/// One project: emoji and title, progress, its next to-do, and on the right its day or deadline.
private struct ProjectRow: View {
    let parts: ProjectRowParts
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 16) {
                HStack(spacing: 10) {
                    BudMarkView(mark: BudMark.of(emoji: parts.emoji, kind: .project))
                        .frame(width: 22)
                    Text(parts.title)
                        .textRole(.heading)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                }
                .frame(width: 300, alignment: .leading)
                Group {
                    if parts.repeats {
                        Image(systemName: "repeat")
                            .foregroundStyle(Theme.text3)
                            .accessibilityLabel("Repeating")
                    } else {
                        HStack(spacing: 10) {
                            ProjectBar(fraction: parts.fraction).frame(width: 110)
                            Text(parts.progress).textRole(.mono).foregroundStyle(Theme.text3)
                        }
                    }
                }
                .frame(width: 180, alignment: .leading)
                if let next = parts.next {
                    Text(next)
                        .textRole(.body)
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                if let trail = parts.trail {
                    Text(trail)
                        .textRole(.mono)
                        .foregroundStyle(parts.tone == .plain ? Theme.text3 : TodoDeadlineInk.color(parts.tone))
                }
            }
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// A thin bar of how far a project is.
struct ProjectBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule().fill(Theme.leaf).frame(width: proxy.size.width * max(0, min(1, fraction)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// A to-do with to-dos inside, as its own page: where it lives, its title, how far along it is,
/// the to-dos inside as a list or a board, then its note.
struct ProjectPage: View {
    let id: UUID
    @ObservedObject var store: BudStore
    @StateObject private var focus = TodoFocus()
    @State private var view: ProjectView = .page
    @Environment(\.keys) private var keys
    /// Whether the page has the keyboard, for Esc and ⌘[ to close it when its list has not.
    @FocusState private var pageKeys: Bool
    /// Whether the title is a field, its name being typed: every key is the name's own then.
    @State private var naming = false

    var body: some View {
        let lookup = TodoLookup(store.tree)
        if let parts = ProjectPageParts(id, in: lookup, now: store.now, calendar: store.calendar) {
            MaybeScroll {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center) {
                        Text(parts.path.joined(separator: "  ›  "))
                            .textRole(.mono)
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        // The title and the note are written in the document.
                        Button("Edit") { store.editProject() }
                            .buttonStyle(.plain)
                            .textRole(.label)
                            .foregroundStyle(Theme.text2)
                            .help("Edit the title and the note")
                        Segmented(selection: $view, options: ProjectView.allCases) { $0.rawValue }
                    }
                    HStack(spacing: 12) {
                        TodoCheckbox(done: parts.done) { store.toggle(id) }
                        PageTitle(
                            name: parts.title, emoji: parts.emoji, color: parts.done ? Theme.text3 : Theme.text,
                            lineLimit: nil, asked: store.naming == id, editing: $naming, onTaken: { store.naming = nil },
                            onRename: { store.rename(id, to: $0) }, onPickEmoji: { store.pickEmoji(id, $0) })
                    }
                    .padding(.top, 24)
                    HStack(spacing: 12) {
                        ProjectBar(fraction: parts.fraction).frame(width: 190)
                        Text(parts.progress).textRole(.body).foregroundStyle(Theme.text2)
                        if let due = parts.due {
                            Text(due).textRole(.mono).foregroundStyle(Theme.text3)
                        }
                    }
                    .padding(.top, 12)
                    Group {
                        switch view {
                        case .page:
                            // While the title is typed the list takes no keys, so it cannot end the rename.
                            // The ring's whole table of keys, as on Today; ⌘↑ and ⌘↓ move a line
                            // through the project's own order.
                            TodoList(
                                store: store, focus: focus, ids: parts.inside, takesKeys: true, paused: naming, ringKeys: true,
                                reorderUnder: id)
                        case .board:
                            ProjectBoard(id: id, lookup: lookup, now: store.now, store: store, onCheck: { store.toggle($0) }) { bud, done in
                                store.land(bud, on: .board(project: id, done: done))
                            }
                        }
                    }
                    .padding(.top, 24)
                    if let note = parts.note {
                        Text("Notes")
                            .textRole(.title)
                            .foregroundStyle(Theme.text)
                            .padding(.top, 32)
                        RenderedBody(source: note, tree: store.tree)
                            .padding(.top, 12)
                    }
                }
                .padding(.horizontal, 48)
                .padding(.vertical, 40)
                .frame(maxWidth: 880, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background { emptyRoom }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .focusable(!naming)
            .focused($pageKeys)
            .focusEffectDisabled()
            .onDayKeys({ naming ? nil : DayKeys.listAction(for: $0, in: keys) }) { action in
                // Esc or ⌘[ closes the project, back to the row it was opened over.
                guard action == .close || action == .closeProject else { return false }
                store.closeProject()
                return true
            }
            .onChange(of: view) { _, now in if now == .board { pageKeys = true } }
            // A to-do made inside this one from a list as it became a project: rung here, its
            // title a field.
            .onAppear { editMade(parts.inside) }
            .onChange(of: store.lastCommand) { _, now in
                if now?.command == .newTodo, now?.bud == id { newTodo(parts.inside) }
            }
        }
    }

    /// The page's empty room: a click there gives the list the keyboard back.
    private var emptyRoom: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { if view == .page { focus.askKeys() } }
    }

    /// ⌘N on the page: a to-do right after the ringed one while the list has the keyboard, else
    /// one at the foot of the project with its card open.
    private func newTodo(_ inside: [UUID]) {
        let lines = TodoList.lines(inside, store: store, focus: focus).1
        if !TodoList.addAfterRing(lines, store: store, focus: focus, listHasKeys: view == .page) { addTodo() }
    }

    /// Rings the to-do the store asked this page to edit as it opened, its title a field.
    private func editMade(_ inside: [UUID]) {
        guard let made = store.editOnOpen else { return }
        store.editOnOpen = nil
        guard inside.contains(made), let bud = store.tree.bud(made) else { return }
        view = .page
        focus.editMade(TodoLine(bud: bud, depth: 0, under: nil, unfolded: false))
    }

    /// Makes a to-do at the foot of the project, named as an area's New to-do is, its card open.
    private func addTodo() {
        let name = AreaListing.freeName(ListingNew.todo.name, taken: store.tree.children(of: id).map(\.text))
        guard let bud = store.add(name, todo: true, under: id) else { return }
        view = .page
        focus.openNew(bud)
    }
}

/// The Board of a project: its to-dos inside in two columns, Open and Done. A to-do dropped on
/// Done closes, one dropped on Open reopens.
private struct ProjectBoard: View {
    let id: UUID
    let lookup: TodoLookup
    let now: Date
    /// The store each card's bud menu writes to.
    let store: BudStore
    let onCheck: (UUID) -> Void
    /// A to-do dropped on a column, and whether the column is Done.
    let onDrop: (UUID, Bool) -> Bool

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(ProjectPageParts.columns(id, in: lookup), id: \.title) { column in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(column.title)  \(column.todos.count)")
                        .textRole(.label)
                        .foregroundStyle(Theme.text2)
                    ForEach(column.todos) { bud in
                        TodoRow(
                            parts: TodoRowParts(bud, in: lookup, mixesAreas: false, now: now), onCheck: { onCheck(bud.id) },
                            onLink: { _ = store.open($0) })
                            .padding(.horizontal, 12)
                            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                            .budMenu(bud.id, store: store, template: false)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                // The light sits between the column and its ground.
                .budDropTarget(cornerRadius: Radius.card) { onDrop($0, column.done) }
                .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
        }
    }
}
#endif
