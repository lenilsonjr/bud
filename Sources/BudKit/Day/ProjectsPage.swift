#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Projects: every open to-do with to-dos inside, across the areas. The ones on the calendar
/// today first, then each area, then the repeating ones. A row opens the project's page.
struct ProjectsPage: View {
    @ObservedObject var store: BudStore

    var body: some View {
        let now = store.now, calendar = store.calendar
        let lines = store.projectLines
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
                    Text("A to-do with to-dos inside shows here.")
                        .textRole(.body)
                        .foregroundStyle(Theme.text3)
                        .padding(.top, 24)
                }
                ForEach(ProjectSection.sections(lines, in: store.tree, on: now, calendar: calendar)) { section in
                    ProjectSectionView(section: section, now: now, calendar: calendar) { store.openProject($0) }
                        .padding(.top, 24)
                }
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A group's header, its emoji and name, then its rows.
private struct ProjectSectionView: View {
    let section: ProjectSection
    let now: Date
    let calendar: Calendar
    let open: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let emoji = section.emoji { Text(emoji).textRole(.label) }
                Text(section.title)
                    .textRole(.label)
                    .foregroundStyle(Theme.text2)
            }
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
            ForEach(section.lines, id: \.project.id) { line in
                ProjectRow(parts: ProjectRowParts(line, now: now, calendar: calendar)) { open(line.project.id) }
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
                    Text(parts.emoji ?? "")
                        .frame(width: 22)
                        .accessibilityHidden(true)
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
                        if let emoji = parts.emoji { Text(emoji).textRole(.display) }
                        Text(parts.title)
                            .textRole(.display)
                            .foregroundStyle(parts.done ? Theme.text3 : Theme.text)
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
                            TodoList(store: store, focus: focus, ids: parts.inside)
                        case .board:
                            ProjectBoard(id: id, lookup: lookup, now: store.now, onCheck: { store.toggle($0) }) { bud, done in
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
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The Board of a project: its to-dos inside in two columns, Open and Done. A to-do dropped on
/// Done closes, one dropped on Open reopens.
private struct ProjectBoard: View {
    let id: UUID
    let lookup: TodoLookup
    let now: Date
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
                        TodoRow(parts: TodoRowParts(bud, in: lookup, mixesAreas: false, now: now), onCheck: { onCheck(bud.id) })
                            .padding(.horizontal, 12)
                            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                // The light sits between the column and its ground.
                .budDropTarget(cornerRadius: Radius.card) { onDrop($0, column.title == "Done") }
                .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
        }
    }
}
#endif
