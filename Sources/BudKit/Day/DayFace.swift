#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Mac's window: the sidebar on the left, the page its open row shows beside it. The canvas,
/// Board, the Files tree and the lenses wait behind `Flags.classic`.
struct DayFace: View {
    @ObservedObject var store: BudStore
    @Environment(\.keys) private var keys

    var body: some View {
        sidebarAndPage
        // ⌥↓ and ⌥↑ step the sidebar from whichever page has the keyboard, never from a text
        // field, where they move the insertion point. ⌘↑ on a project's page that its row
        // opened lights its area, when nothing on the page took the key.
        .onKeyPress(phases: [.down, .repeat]) { press in
            guard !Keys.typing, let key = Key(press) else { return .ignored }
            if let offset = DayKeys.sidebarStep(for: key, in: keys) { return store.stepSidebar(by: offset) ? .handled : .ignored }
            guard press.phase == .down, key == keys.key(for: .upALevel) else { return .ignored }
            return store.upFromProject() ? .handled : .ignored
        }
    }

    /// The sidebar and the page beside it. On the Mac the sidebar moves until its mark sits on
    /// the page bar's line, its ground filling over it.
    @ViewBuilder private var sidebarAndPage: some View {
        #if os(macOS)
        LineBeside(width: DaySidebar.width, line: .pageBarLine) {
            DaySidebar(store: store)
            pageBar
        }
        .background(alignment: .leading) { Theme.hub.frame(width: DaySidebar.width) }
        #else
        HStack(spacing: 0) {
            DaySidebar(store: store)
                .frame(width: DaySidebar.width)
            pageBar
        }
        #endif
    }

    /// Every page under the page bar, with the calendar rail at its right when open.
    private var pageBar: some View {
        PageBar(store: store) { page }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
    }

    /// The page the open row shows, or the project over it; the iPhone pushes it from the rows.
    @ViewBuilder var page: some View {
        if let id = store.project, store.tree.bud(id) != nil {
            Self.projectPage(id, store: store)
        } else {
            Self.rowPage(for: store.opened, page: store.page, store: store)
        }
    }

    /// A project opened from a list, over the row it was opened from, or its document while it
    /// is edited.
    @ViewBuilder static func projectPage(_ id: UUID, store: BudStore) -> some View {
        if store.editingProject {
            DocumentView(id: id, store: store)
                .id(id)
        } else {
            ProjectPage(id: id, store: store)
                .id(id)
        }
    }

    /// The page the row `item` shows, `page` the bud open under it: nil for a page with no row.
    /// The Mac draws the open row's; the iPhone each row it pushed, on top or under a push.
    @ViewBuilder static func rowPage(for item: SidebarItem?, page: UUID?, store: BudStore) -> some View {
        switch item {
        case nil:
            // A page with no row: the Inbox, the Trash, the Warehouse, a lens or Everything.
            FilesPage(store: store)
        case .today:
            DayPage(store: store)
        case .inbox:
            InboxDayPage(store: store)
        case .calendar:
            CalendarView(store: store)
        case .project(let project):
            // A project's row: its page, or a folder or a document inside it.
            if let id = page, id != project {
                switch store.pageKind(id) {
                case .area, .folder:
                    AreaPage(id: id, store: store)
                        .id(id)
                case .project, .document, nil:
                    DocumentView(id: id, store: store)
                        .id(id)
                }
            } else {
                projectPage(project, store: store)
            }
        case .area:
            // The center's page: the area or a folder inside it lists what it holds; a document
            // or a project inside it is its page.
            if let id = page {
                switch store.pageKind(id) {
                case .area, .folder:
                    AreaPage(id: id, store: store)
                        .id(id)
                case .project, .document, nil:
                    DocumentView(id: id, store: store)
                        .id(id)
                }
            } else {
                DayPage(store: store)
            }
        case .archive:
            // The Archive, or a closed thread opened from it, under the same row.
            if let id = page {
                DocumentView(id: id, store: store)
                    .id(id)
            } else {
                ArchivePage(store: store)
            }
        }
    }
}

/// The sidebar: the mark and Go anywhere, Today, the Inbox with its count and Calendar, the
/// projects in no area, each area with its projects under it, New project and New area, and the
/// Archive at the foot. No counts beside the areas or the projects. On the iPhone and the iPad
/// it carries Settings and Capture beside Go anywhere; on the iPhone each area heads its
/// projects with no fold.
struct DaySidebar: View {
    @ObservedObject var store: BudStore
    @Environment(\.goAnywhere) private var goAnywhere
    #if os(macOS)
    @Environment(\.openSettings) private var openSettingsWindow
    @Environment(\.stillPicture) private var still
    /// Where the window's buttons end, from the window's leading edge; nil when it shows none,
    /// in full screen or with them hidden, and the mark takes the sidebar's own margin.
    @State private var controlsEnd: CGFloat? = DaySidebar.controlsFallbackEnd
    #endif

    static let width: CGFloat = 240

    /// Whether an area folds its projects away: everywhere but the iPhone, which shows them all.
    private var folds: Bool { !BudStore.isPhone }

    var body: some View {
        // Read once a draw: the rows, and the rows each one drags among.
        let tree = store.tree, made = store.madeRows
        let items = SidebarItem.items(in: tree, made: made, folded: folds ? store.foldedAreas : [])
        let sections = Self.sections(in: tree, made: made)
        VStack(alignment: .leading, spacing: 0) {
            header
            MaybeScroll {
                VStack(alignment: .leading, spacing: 2) {
                    let rows = items.filter { $0 != .archive }
                    ForEach(Array(rows.enumerated()), id: \.element) { index, item in
                        rowView(item, sections: sections)
                            .padding(.top, Self.startsGroup(item, after: index > 0 ? rows[index - 1] : nil) ? 12 : 0)
                    }
                    newRow("New project") { store.addProject(under: rootID) }
                        .padding(.top, 12)
                    newRow("New area") { store.addArea() }
                }
                .padding(.horizontal, 10)
            }
            ForEach(items.filter { $0 == .archive }, id: \.self) { item in
                HStack(spacing: 4) {
                    rowView(item, sections: sections)
                    #if os(macOS)
                    headerButton("Settings", glyph: "gearshape", ground: true, action: openSettings)
                    #endif
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.hub.ignoresSafeArea())
    }

    /// The rows each row drags among, by the parent they share: the areas under the root's
    /// area key, the loose projects under the root, each area's projects under the area.
    private static func sections(in tree: Tree, made: Set<UUID>) -> Sections {
        let areas = SidebarItem.areas(in: tree, made: made).map(\.id)
        var projects = [rootID: SidebarItem.looseProjects(in: tree, made: made).map(\.id)]
        for area in areas { projects[area] = SidebarItem.projects(of: area, in: tree, made: made).map(\.id) }
        return Sections(areas: areas, projects: projects)
    }

    struct Sections {
        let areas: [UUID]
        /// The projects shown under each parent, the root for the loose ones.
        let projects: [UUID: [UUID]]
    }

    /// Whether a gap sets `item` apart from the row above it: an area, from the projects of the
    /// one before or the loose ones. Calendar keeps its own gap below it.
    private static func startsGroup(_ item: SidebarItem, after previous: SidebarItem?) -> Bool {
        guard case .area = item else { return false }
        return previous != .calendar
    }

    @ViewBuilder private func rowView(_ item: SidebarItem, sections: Sections) -> some View {
        switch item {
        case .today:
            row("Today", glyph: "sun.max", item: item)
                .budDropTarget { store.land($0, on: .today) }
        case .inbox:
            // A bud dropped here moves into the Inbox, its day taken off.
            row("Inbox", glyph: "tray", item: item, count: SidebarItem.count(of: item, in: store.tree))
                .budDropTarget(accepts: { store.takesIntoInbox($0) }) { store.fileInInbox($0) }
        case .calendar:
            // The gap between the views and the projects and areas.
            row("Calendar", glyph: "calendar", item: item).padding(.bottom, 12)
        case .project(let id):
            if let bud = store.tree.bud(id) {
                ProjectSidebarRow(project: AreaRow(bud), section: sections.projects[bud.parent] ?? [], store: store)
            }
        case .area(let id):
            if let bud = store.tree.bud(id) {
                AreaSidebarRow(
                    area: AreaRow(bud), areas: sections.areas, folds: folds && !(sections.projects[id] ?? []).isEmpty,
                    store: store)
            }
        case .archive:
            row("Archive", glyph: "archivebox", item: item, quiet: true)
                .budDropTarget { store.land($0, on: .archive) }
        }
    }

    /// The mark and the search, clear of the window's controls, and the window's grip. On the
    /// Mac the header is the page bar's height, the window's controls at its left, and the
    /// mark's baseline sets the sidebar's line, which `LineBeside` lays on the bar's.
    @ViewBuilder private var header: some View {
        #if os(macOS)
        HStack(spacing: 0) {
            mark.alignmentGuide(.pageBarLine) { $0[.firstTextBaseline] }
            Spacer()
            headerButton("Go anywhere", glyph: "magnifyingglass", action: goAnywhere)
        }
        .padding(.leading, controlsEnd.map { max($0 + Self.controlsGap, 18) } ?? 18)
        .padding(.trailing, 12)
        .frame(height: PageBar<EmptyView>.height)
        .padding(.bottom, 14)
        .windowGrip()
        .background {
            // A still picture cannot hold an AppKit view: it keeps the room a window gives.
            if !still {
                WindowControlsReader { end in if controlsEnd != end { controlsEnd = end } }
            }
        }
        #else
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            mark
            Spacer()
            headerButton("Go anywhere", glyph: "magnifyingglass", action: goAnywhere)
            #if os(iOS)
            headerButton("Settings", glyph: "gearshape", action: openSettings)
            headerButton("Capture", glyph: "plus") { store.perform(.capture) }
            #endif
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.top, 16)
        .padding(.bottom, 14)
        #endif
    }

    /// The mark: the word and its dot.
    private var mark: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text("bud")
                .textRole(.heading)
                .foregroundStyle(Theme.hubInk)
            Circle()
                .fill(Theme.hubAccent)
                .frame(width: 5, height: 5)
        }
    }

    #if os(macOS)
    /// Where the window's close, minimise and zoom buttons end before the window reports them,
    /// and in a still picture, which has no window.
    static let controlsFallbackEnd: CGFloat = 70
    /// The room between the window's buttons and the mark.
    static let controlsGap: CGFloat = 14
    #endif

    /// A glyph button in the sidebar's colours; `ground` gives it a soft square under it, as the
    /// gear at the Archive row's end has.
    private func headerButton(_ name: String, glyph: String, ground: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: glyph)
                .foregroundStyle(Theme.hubMeta)
                .frame(width: 28, height: 28)
                .background(ground ? Theme.hubInk.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    /// Settings: on the Mac the Settings window, as Command-comma opens it, from the gear at the
    /// Archive row's end; on the iPhone and the iPad the card, from the gear in the header.
    private func openSettings() {
        #if os(macOS)
        openSettingsWindow()
        #else
        store.openSettings()
        #endif
    }

    /// New project, a project in no area, and New area: each made under the root, its page
    /// opened with its name field focused.
    private func newRow(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "plus").frame(width: 18)
                Text(name).textRole(.body)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.hubMeta)
            .rowFrame(selected: false)
        }
        .buttonStyle(.plain)
    }

    /// A row of the sidebar: its glyph and name, and at its end `count` when there is one.
    private func row(_ name: String, glyph: String, item: SidebarItem, quiet: Bool = false, count: Int? = nil) -> some View {
        let selected = store.opened == item
        return Button { store.show(item) } label: {
            HStack(spacing: 10) {
                Image(systemName: glyph)
                    .frame(width: 18)
                    .foregroundStyle(quiet ? Theme.hubMeta : Theme.hubInk)
                Text(name)
                    .textRole(.body)
                    .foregroundStyle(quiet ? Theme.hubMeta : Theme.hubInk)
                Spacer(minLength: 0)
                if let count {
                    Text("\(count)")
                        .textRole(.label)
                        .monospacedDigit()
                        .foregroundStyle(Theme.hubMeta)
                }
            }
            .rowFrame(selected: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// An area's row in the sidebar. While a to-do is dragged over it, it draws in the accent and a
/// hint under it names where the drop moves the to-do. An area dragged over it draws a line above
/// or below it, where the drop puts the area among the others; its menu moves it earlier or
/// later too, as the iPhone's way without a drag.
private struct AreaSidebarRow: View {
    let area: AreaRow
    /// Every area's id in the sidebar's order.
    let areas: [UUID]
    /// Whether the row carries the chevron that folds its projects away: an area with projects,
    /// off the iPhone.
    let folds: Bool
    @ObservedObject var store: BudStore
    @State private var targeted = false

    var body: some View {
        let selected = store.opened == .area(area.id)
        Button { store.show(.area(area.id)) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    BudMarkView(mark: area.mark, tint: targeted ? Theme.onLeaf : Theme.hubMeta)
                        .frame(width: 18)
                    Text(area.name)
                        .textRole(.body)
                        .foregroundStyle(targeted ? Theme.onLeaf : Theme.hubInk)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    // The chevron's room, so the name never runs under it.
                    if folds { Color.clear.frame(width: 18, height: 1) }
                }
                if targeted { hint }
            }
            .rowFrame(selected: selected, targeted: targeted)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) { if folds { chevron } }
        .budDraggable(area.id)
        .budMenu(area.id, store: store, reorder: true, onRename: { store.rename(page: area.id) })
        .reorderDrop(area.id, in: areas, store: store, into: area.id, siblingsInto: false, onTarget: { targeted = $0 })
    }

    /// Folds the area's projects away under its row, or shows them again.
    private var chevron: some View {
        let folded = store.foldedAreas.contains(area.id)
        return Button { store.toggleFold(area.id) } label: {
            Image(systemName: folded ? "chevron.right" : "chevron.down")
                .imageScale(.small)
                .foregroundStyle(targeted ? Theme.onLeaf : Theme.hubMeta)
                .frame(width: 26, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(folded ? "Show the projects" : "Hide the projects")
        .accessibilityLabel(folded ? "Show the projects in \(area.name)" : "Hide the projects in \(area.name)")
    }

    /// A second line while a to-do hovers: "Move to", then the area's emoji and name.
    private var hint: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.down.right").imageScale(.small)
            Text("Move to \(area.emoji.map { $0 + " " } ?? "")\(area.name)")
                .textRole(.label)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(Theme.onLeaf)
        .padding(.leading, 28)
        .allowsHitTesting(false)
    }
}

/// A project's row in the sidebar, under its area one step in or among the loose ones: its
/// emoji or the project's glyph, and its name. It opens the project's page under it, lit. It
/// drags among the projects of its section, and onto an area's row to move there.
private struct ProjectSidebarRow: View {
    let project: AreaRow
    /// The projects of its section, its area's or the loose ones, in the sidebar's order.
    let section: [UUID]
    @ObservedObject var store: BudStore

    var body: some View {
        let selected = store.opened == .project(project.id)
        let inArea = store.tree.bud(project.id)?.parent != rootID
        Button { store.show(.project(project.id)) } label: {
            HStack(spacing: 10) {
                BudMarkView(mark: BudMark.of(emoji: project.emoji, kind: .project), tint: Theme.hubMeta)
                    .frame(width: 18)
                Text(project.name)
                    .textRole(.body)
                    .foregroundStyle(Theme.hubInk)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, inArea ? 16 : 0)
            .rowFrame(selected: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .budDraggable(project.id)
        .budMenu(project.id, store: store, reorder: true, onRename: { store.rename(page: project.id) })
        .reorderDrop(project.id, in: section, store: store)
    }
}

private extension View {
    /// A sidebar row's padding and, when open, its lit ground; while a to-do hovers to drop on
    /// it, the accent in place of either.
    func rowFrame(selected: Bool, targeted: Bool = false) -> some View {
        padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                targeted ? Theme.leaf : selected ? Theme.hubInk.opacity(0.12) : .clear,
                in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .contentShape(Rectangle())
    }
}
#endif
