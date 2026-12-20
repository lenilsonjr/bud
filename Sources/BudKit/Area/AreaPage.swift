#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import CoreTransferable
#if canImport(QuickLookThumbnailing)
import QuickLookThumbnailing
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// An area or a folder open: its emoji and name with its path under them, the to-dos that sit
/// directly in it, then what it holds. Opening a folder goes inside it, a document or a project
/// opens its page, a file goes to the system's default app; Space previews a file. Files and
/// folders dropped from outside are moved into the folder on disk; a bud dragged in by its id
/// moves under it, and one dropped on a folder row, a card or a crumb moves there. Each folder shows as a list
/// or a gallery, as it was shown last. On the iPhone and the iPad a tap opens a row, a file opens
/// in a preview, and a file this device does not hold says so and stays shut. The list drops
/// its columns from the right as the page narrows, down to the name and the kind. From the
/// keyboard, ↑ and ↓ (← and → in the gallery) move the selection, ↩ or ⌘↓ opens it, ⌘↑ goes up a
/// crumb and ⌘⌫ trashes it; ⌘N makes a to-do and opens its card.
struct AreaPage: View {
    let id: UUID
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact
    @Environment(\.keys) private var keys
    @Environment(\.stillPicture) private var still
    /// What the vault read of the folder: its files and repositories, and its buds' dates.
    @State var contents = FolderContents()
    /// Where each folder's view is remembered.
    var views = ListingViews()
    /// Whether the Sort menu shows open as the page appears: a still picture's way to draw it,
    /// which cannot draw a popover.
    var sortShown = false

    /// The view chosen while this folder is open, so a choice shows before the defaults are read
    /// again.
    @State private var picked: AreaView?

    @StateObject private var focus = TodoFocus()
    @State private var selected: String?
    @State private var preview: URL?
    @State private var dropping = false
    /// The paths of the files and repositories listed that this device does not hold, read with
    /// the listing.
    @State private var away: Set<String> = []
    /// The page's width, once laid out; nil until then, which draws every column.
    @State private var width: CGFloat?
    @FocusState private var focused: Bool
    /// Whether the title is a field, its name being typed.
    @State private var naming = false
    /// The file whose name is a field, by its row's id, and the name as it is typed.
    @State private var renamingFile: String?
    @State private var fileDraft = ""
    /// The file Move to… is picking a folder for.
    @State private var movingFile: ListingRow?
    /// Whether the Sort menu is open.
    @State private var sorting = false

    var body: some View {
        let model = store.areaListing(id, contents: contents, describe: Self.describe)
        // The page's keys sit on a container around the scroll view, as on Today: the scroll
        // view itself is never the focusable view, so a right click on a to-do row inside it
        // reaches the row's bud menu.
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    // Over what follows, for the Sort menu a still picture draws under its button.
                    header(sort: model.sort).zIndex(1)
                    if !model.todos.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("To-dos").textRole(.label).foregroundStyle(Theme.text2)
                            // The ring's whole table of keys, as on Today; ↓ past the last to-do steps
                            // on to the listing's first row. ⌘↑ and ⌘↓ move a line through the
                            // area's own order; where none moves, ⌘↑ goes up a level. A to-do
                            // checked done leaves the list, so Space moves the ring on first.
                            TodoList(
                                store: store, focus: focus, ids: model.todos, takesKeys: true,
                                paused: naming || renamingFile != nil, ringKeys: true, opensNewProjects: true, leavesWhenDone: true,
                                onStepOut: { stepOut($0, rows: model.rows, todos: model.todos) },
                                reorderUnder: id, page: id)
                        }
                    }
                    if shown == .gallery {
                        gallery(model.cards(tree: store.tree, items: contents.items, now: store.now))
                    } else {
                        table(model.rows, manual: model.sort == .manual)
                    }
                }
                .padding(.horizontal, compact ? 20 : 48)
                .padding(.top, compact ? 20 : 40)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background { emptyRoom(hasTodos: !model.todos.isEmpty) }
            }
        }
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { width = geo.size.width }
                .onChange(of: geo.size.width) { _, now in width = now }
        })
        .background(dropping ? Theme.leafSoft : Color.clear)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        // Every key is the name's own while it is typed.
        // A ringed to-do keeps the keys the list answers it with; the rest (⌘↑, the gallery's)
        // stay the page's.
        .onDayKeys({ key in
            guard !naming, renamingFile == nil else { return nil }
            return DayKeys.areaAction(for: key, gallery: shown == .gallery, ringed: ringed(model.todos), in: keys)
        }) { perform($0, rows: model.rows, todos: model.todos) }
        // One selection on the page: a ringed to-do clears the listing's row, a row the to-do's
        // ring. The to-dos' list takes the keys while it has the keyboard and leaves the rest
        // (⌘↑, the rows' keys) to the page; once the ring goes, by Esc or with its last to-do,
        // the page takes the keyboard back for the rows.
        .onChange(of: focus.selected) { old, now in
            if now != nil {
                selected = nil
            } else if old != nil, !naming, renamingFile == nil {
                focused = true
            }
        }
        .onChange(of: store.lastCommand) { _, now in
            if now?.command == .newTodo, now?.bud == id { newTodo(model.todos) }
        }
        // The list takes the keyboard as it shows; with no to-dos the page holds it for the rows.
        .onAppear { if model.todos.isEmpty { focused = true } }
        // The list gone with its last to-do, by a check, a trash or a sync: its ring goes with
        // it, and the page takes the keyboard for the rows.
        .onChange(of: model.todos.isEmpty) { _, empty in
            guard empty else { return }
            focus.selected = nil
            if !naming, renamingFile == nil { focused = true }
        }
        .quickLookPreview($preview)
        #if os(macOS)
        .dropDestination(for: PageDrop.self, action: { items, _ in drop(items) }, isTargeted: { dropping = $0 })
        #else
        // Only the Mac moves files in from outside; here the page takes buds alone.
        .budDrop(onTarget: { dropping = $0 }) { store.land($0, on: .into(id)) }
        #endif
        .task(id: store.tree) {
            contents = await store.contents(of: id)
            away = await missing(contents.listing)
        }
        // The listing takes the keyboard back as a file's name stops being typed.
        .onChange(of: renamingFile) { _, now in if now == nil { focused = true } }
        // A file renamed, moved or trashed from its menu, or put back, is no change to the tree.
        .onChange(of: store.filesChanged) { _, _ in
            Task {
                contents = await store.contents(of: id)
                away = await missing(contents.listing)
            }
        }
        .sheet(item: $movingFile) { row in
            if case .path(let path) = row.target { MoveToPicker(store: store, file: row.name, at: path) }
        }
        .onChange(of: id) { _, _ in picked = nil }
        .onAppear { [views, tree = store.tree] in views.forget { tree.bud($0) != nil } }
    }

    /// The view the open folder shows in.
    private var shown: AreaView { picked ?? views.view(of: id) }

    private var shownPath: String { AreaListing.shownPath(id, in: store.tree, disk: store.folderURL(of: id)) }

    // MARK: header

    /// Opens a crumb: the Archive's page for the Archive place, else the folder's.
    private func openCrumb(_ crumb: UUID) {
        if crumb == archiveID { store.openArchive() } else { store.openAsFile(crumb) }
    }

    private func header(sort: FolderSort) -> some View {
        let bud = store.tree.bud(id)
        let row = bud.map(AreaRow.init)
        let crumbs = AreaListing.crumbs(id, in: store.tree).dropLast()
        return VStack(alignment: .leading, spacing: 10) {
            if !crumbs.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(crumbs), id: \.self) { crumb in
                        if crumb == archiveID {
                            // An archived area's page leads back to the Archive, a place with no
                            // menu that takes no drop.
                            Button(store.tree.title(of: crumb)) { openCrumb(crumb) }
                                .buttonStyle(.plain)
                                .textRole(.label)
                                .foregroundStyle(Theme.text2)
                        } else {
                            Button(store.tree.bud(crumb).map { AreaRow($0).name } ?? "") { openCrumb(crumb) }
                                .buttonStyle(.plain)
                                .textRole(.label)
                                .foregroundStyle(Theme.text2)
                                .budMenu(crumb, store: store, template: false)
                                .budDropTarget(accepts: { store.takes($0, into: crumb) }) { store.land($0, on: .into(crumb)) }
                        }
                        Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Theme.text3)
                    }
                }
            }
            HStack(alignment: .center, spacing: 18) {
                PageTitle(
                    name: row?.name ?? "", emoji: row?.emoji, slot: .large(kind: store.pageKind(id) == .area ? .area : .folder),
                    asked: store.naming == id, editing: $naming, onTaken: { store.naming = nil },
                    onRename: { store.rename(id, to: $0) }, onPickEmoji: { store.pickEmoji(id, $0) }
                ) {
                    Text(shownPath).textRole(.mono).foregroundStyle(Theme.text3).lineLimit(1).truncationMode(.middle)
                }
                if !compact {
                    Spacer(minLength: 16)
                    controls(sort: sort)
                }
            }
            if compact {
                HStack(spacing: 12) {
                    controls(sort: sort)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// List or Gallery, Sort, and New.
    @ViewBuilder private func controls(sort: FolderSort) -> some View {
        Segmented(
            selection: Binding(get: { shown }, set: { choose($0) }), options: AreaView.allCases,
            label: \.label, icon: { $0.icon })
        sortMenu(sort)
        newMenu
    }

    /// The folder's sort: its word on the button, and Sort by with Name, Newest, Oldest and
    /// Manual under it. The picture renderer cannot draw a popover, so a still picture asked
    /// for it draws the menu under the button instead.
    private func sortMenu(_ current: FolderSort) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
        return Button { sorting.toggle() } label: {
            Label(current.label, systemImage: "arrow.up.arrow.down")
                .textRole(.label)
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.raised, in: shape)
                .overlay(shape.stroke(Theme.lineStrong, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Sort by")
        .accessibilityLabel("Sort by \(current.label)")
        .accessibilityIdentifier("area-sort")
        .popover(isPresented: still ? .constant(false) : $sorting, arrowEdge: .bottom) {
            SortMenu(current: current) { sort in
                sorting = false
                store.setSort(id, sort)
            }
            #if os(iOS)
            .presentationCompactAdaptation(.popover)
            #endif
        }
        .overlay(alignment: .topTrailing) {
            if still && sortShown {
                SortMenu(current: current) { _ in }
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                    .shadow(color: Theme.shadowStrong, radius: 16, y: 6)
                    .fixedSize()
                    .offset(y: 38)
            }
        }
        .zIndex(1)
    }

    /// New and its kinds. The system's menu button is an AppKit control the picture renderer
    /// cannot draw, so a still picture draws its label alone, framed as the Sort button is.
    @ViewBuilder private var newMenu: some View {
        if still {
            let shape = RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
            Label("New", systemImage: "plus")
                .textRole(.label)
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.raised, in: shape)
                .overlay(shape.stroke(Theme.lineStrong, lineWidth: 1))
                .fixedSize()
        } else {
            liveNewMenu
        }
    }

    private var liveNewMenu: some View {
        Menu {
            ForEach(ListingNew.allCases, id: \.self) { kind in
                Button(kind.label) { make(kind) }
            }
        } label: {
            Label("New", systemImage: "plus").textRole(.label).foregroundStyle(Theme.text)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .fixedSize()
    }

    // MARK: table

    /// The list. Sorted by hand, a bud's row drags among the rows of its own kind: folders among
    /// folders, projects among projects, documents among documents.
    private func table(_ rows: [ListingRow], manual: Bool) -> some View {
        let sections = manual ? Self.sections(rows) : [:]
        return MaybeLazyVStack(spacing: 0) {
            line(name: Text("Name"), kind: Text("Kind"), count: Text(""), modified: Text("Modified"))
                .textRole(.eyebrow)
                .foregroundStyle(Theme.text3)
                .padding(.bottom, 8)
            Rectangle().fill(Theme.line).frame(height: 1)
            ForEach(rows) { row in
                rowView(row, section: sections[row.kind])
                Rectangle().fill(Theme.line).frame(height: 1)
            }
        }
    }

    /// The ids of the buds' rows of each kind, in the order shown: what a row drags among.
    static func sections(_ rows: [ListingRow]) -> [ListingRow.Kind: [UUID]] {
        var sections: [ListingRow.Kind: [UUID]] = [:]
        for row in rows {
            if case .bud(let id) = row.target { sections[row.kind, default: []].append(id) }
        }
        return sections
    }

    private func rowView(_ row: ListingRow, section: [UUID]? = nil) -> some View {
        let gone = isAway(row)
        let name = HStack(spacing: 10) {
            BudMarkView(mark: BudMark.of(row))
                .frame(width: 20)
            rowName(row, role: row.kind == .project ? .cardTitle : .body)
        }
        return line(
            name: name,
            kind: Text(gone ? AreaListing.awayText : row.kindText).textRole(.body).foregroundStyle(Theme.text2),
            count: Text(row.count ?? "").textRole(.body).foregroundStyle(Theme.text2),
            modified: Text(row.modified.map { AreaListing.modified($0, now: store.now) } ?? "").textRole(.mono)
                .foregroundStyle(Theme.text2)
        )
        .padding(.vertical, 10)
        .opacity(gone ? 0.5 : 1)
        .background(selected == row.id ? Theme.leafSoft : Color.clear)
        .contentShape(Rectangle())
        .modifier(Opens(row: row, renaming: renamingFile == row.id, select: { select(row) }, open: { open(row) }))
        .modifier(Drags(row: row, store: store, section: section, page: id))
        .modifier(menu(row))
        .accessibilityHint(gone ? AreaListing.awayText : "")
    }

    /// A bud's row or card drags by its id, and a folder's takes a bud dropped on it. A file
    /// drags by its path in the vault, which only the calendar's hours take, to make time for
    /// it; a repository stays where it is. A row with a `section`, in a list sorted by hand,
    /// also takes a drag of a row of its section and puts it before or after itself; a folder's
    /// still takes one dropped over its middle, and any other bud lands where the page, `page`,
    /// would put it.
    private struct Drags: ViewModifier {
        let row: ListingRow
        let store: BudStore
        var section: [UUID]? = nil
        var page: UUID? = nil
        @State private var targeted = false

        func body(content: Content) -> some View {
            if case .bud(let id) = row.target, let section, let page {
                let folder = row.kind == .folder
                content
                    .budDraggable(id)
                    .background { DropHighlight(on: targeted) }
                    .overlay { DropHighlight(on: targeted, filled: false) }
                    .reorderDrop(
                        id, in: section, store: store, into: folder ? id : nil, page: folder ? nil : page,
                        onTarget: { if targeted != $0 { targeted = $0 } })
            } else if case .bud(let id) = row.target {
                if row.kind == .folder {
                    content.budDraggable(id).budDropTarget(accepts: { store.takes($0, into: id) }) { store.land($0, on: .into(id)) }
                } else {
                    content.budDraggable(id)
                }
            } else if row.kind == .file, case .path(let path) = row.target {
                content.textDraggable(VaultFileDrag.text(path))
            } else {
                content
            }
        }
    }

    /// Selecting a row or a card on a tap, opening it on a double tap, as List and Gallery share.
    /// While the row's name is a field, the field takes every click and the row none.
    private struct Opens: ViewModifier {
        let row: ListingRow
        var renaming = false
        let select: () -> Void
        let open: () -> Void

        func body(content: Content) -> some View {
            let mask: GestureMask = renaming ? .subviews : .all
            content
                #if os(macOS)
                .gesture(TapGesture(count: 2).onEnded(open), including: mask)
                .gesture(TapGesture().onEnded(select), including: mask)
                #else
                // A tap opens on a touch screen; it selects as well, so Space previews from a
                // keyboard.
                .gesture(TapGesture().onEnded {
                    select()
                    open()
                }, including: mask)
                #endif
                .accessibilityElement(children: .combine)
                .accessibilityAction { open() }
        }
    }

    private func select(_ row: ListingRow) {
        selected = row.id
        focus.selected = nil
        focused = true
    }

    private func line(name: some View, kind: some View, count: some View, modified: some View) -> some View {
        let columns = compact ? 1 : AreaListing.columns(width: width.map(Double.init))
        return HStack(spacing: 12) {
            name.frame(maxWidth: .infinity, alignment: .leading)
            if columns == 1 {
                kind.lineLimit(1)
            } else {
                kind.frame(width: 200, alignment: .leading)
            }
            if columns >= 4 { count.frame(width: 140, alignment: .leading) }
            if columns >= 3 { modified.frame(width: 90, alignment: .leading) }
        }
        .padding(.horizontal, 8)
    }

    // MARK: gallery

    private func gallery(_ cards: [GalleryCard]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 320), spacing: 24, alignment: .top)], spacing: 28) {
            ForEach(cards) { card in
                cardView(card)
            }
        }
    }

    private func cardView(_ card: GalleryCard) -> some View {
        let row = card.row
        return VStack(alignment: .leading, spacing: 8) {
            preview(card)
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 8) {
                BudMarkView(mark: BudMark.of(row))
                rowName(row, role: .body)
            }
            Text(card.caption).textRole(.mono).foregroundStyle(Theme.text3).lineLimit(1)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected == row.id ? Theme.leafSoft : Color.clear))
        .contentShape(Rectangle())
        .modifier(Opens(row: row, renaming: renamingFile == row.id, select: { select(row) }, open: { open(row) }))
        .modifier(Drags(row: row, store: store))
        .modifier(menu(row))
    }

    /// A row's or a card's name, or the field it becomes while a file is renamed: Return
    /// renames it on disk, Escape or leaving it keeps the name it has.
    @ViewBuilder
    private func rowName(_ row: ListingRow, role: TextRole) -> some View {
        if renamingFile == row.id {
            NameField(text: $fileDraft, role: role, onCommit: { commitFileName(row) }, onCancel: { renamingFile = nil })
        } else {
            Text(row.name)
                .textRole(role)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
        }
    }

    /// Renames the file from its field, Return or leaving it alike; an empty name or the one it
    /// has only ends the field.
    private func commitFileName(_ row: ListingRow) {
        guard renamingFile == row.id, case .path(let path) = row.target else { return }
        renamingFile = nil
        let typed = fileDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, typed != row.name else { return }
        store.renameFile(path, to: typed)
    }

    /// The menu a row or a card carries: the bud menu for a bud, the file menu for a file or a
    /// repository.
    private func menu(_ row: ListingRow) -> some ViewModifier {
        RowMenu(
            row: row, store: store, items: FileMenuModel.items(for: row, mac: Platform.mac, away: isAway(row)),
            perform: { perform($0, on: row) })
    }

    /// What a file's or a repository's menu item does.
    private func perform(_ item: FileMenuItem, on row: ListingRow) {
        guard case .path(let path) = row.target else { return }
        switch item {
        case .open:
            open(row)
        case .preview:
            if let url = fileURL(path) { preview = url }
        case .reveal:
            #if os(macOS)
            if let url = fileURL(path) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            #else
            break
            #endif
        case .rename:
            // Ringed without taking the keyboard, which the field takes as it shows.
            selected = row.id
            focus.selected = nil
            fileDraft = row.name
            renamingFile = row.id
        case .moveTo:
            movingFile = row
        case .trash:
            if selected == row.id { selected = nil }
            store.trashFile(path)
        case .copyPath:
            guard let url = fileURL(path) else { return }
            Platform.copy(url.path)
        }
    }

    /// The bud menu on a bud's row or card; on a file's or a repository's, its own items, and
    /// none on one this device does not hold.
    private struct RowMenu: ViewModifier {
        let row: ListingRow
        let store: BudStore
        let items: [FileMenuItem]
        let perform: (FileMenuItem) -> Void

        func body(content: Content) -> some View {
            if case .bud(let id) = row.target {
                content.budMenu(id, store: store, template: false)
            } else if items.isEmpty {
                content
            } else {
                content.contextMenu { MenuButtons(items: items, perform: perform) }
            }
        }
    }

    @ViewBuilder
    private func preview(_ card: GalleryCard) -> some View {
        switch card.preview {
        case .folder(let items):
            VStack(spacing: 10) {
                Image(systemName: "folder").font(Theme.font(TextStyle(typeface: .text, size: 36, weight: 300)))
                    .foregroundStyle(Theme.text2)
                Text(GalleryCard.items(items)).textRole(.mono).foregroundStyle(Theme.text3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
        case .todos(let todos):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(todos.enumerated()), id: \.offset) { _, todo in
                    HStack(spacing: 8) {
                        TodoCheckbox(done: todo.done) {}
                            .allowsHitTesting(false)
                        Text(todo.text).textRole(.caption).foregroundStyle(todo.done ? Theme.text3 : Theme.text).lineLimit(1)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(framed)
        case .lines(let lines):
            Text(lines.joined(separator: "\n"))
                .textRole(.caption)
                .foregroundStyle(Theme.text2)
                .lineLimit(GalleryCard.lines)
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(framed)
        case .thumbnail(let path):
            ThumbnailPreview(url: fileURL(path), modified: card.row.modified) { iconPreview(card.row) }
        case .icon:
            iconPreview(card.row)
        }
    }

    /// What a card with no preview shows: its icon and its kind.
    func iconPreview(_ row: ListingRow) -> some View {
        VStack(spacing: 10) {
            Image(systemName: BudMark.of(row).symbol ?? Self.icon(row.kind)).font(Theme.font(TextStyle(typeface: .text, size: 32, weight: 300)))
                .foregroundStyle(Theme.text2)
            Text(row.kindText).textRole(.mono).foregroundStyle(Theme.text3).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
    }

    private var framed: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Theme.card)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }

    static func icon(_ kind: ListingRow.Kind) -> String {
        switch kind {
        case .folder: return PageKind.folder.symbol
        case .project: return PageKind.project.symbol
        case .document: return PageKind.document.symbol
        case .file: return PageKind.symbol(forFile: "")
        case .repository: return PageKind.repositorySymbol
        }
    }

    /// A file's kind as the system names it.
    static func describe(_ ext: String) -> String? {
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
        return type.localizedDescription
    }

    // MARK: actions

    private func fileURL(_ path: String) -> URL? {
        store.vaultFolder?.appendingPathComponent(path)
    }

    /// Whether `row` is a file or repository this device does not hold.
    private func isAway(_ row: ListingRow) -> Bool {
        AreaListing.isAway(row, present: { !away.contains($0) })
    }

    /// The files and repositories in `listing` this device does not hold: none on the Mac, which
    /// holds every one it lists, and none while the vault's folder is not known.
    private func missing(_ listing: ListingRecord) async -> Set<String> {
        #if os(macOS)
        return []
        #else
        guard let root = store.vaultFolder else { return [] }
        let paths = listing.files.map(\.path) + listing.repositories.map(\.path)
        return await Task.detached {
            Set(paths.filter { !FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) })
        }.value
        #endif
    }

    private func open(_ row: ListingRow) {
        guard let action = AreaListing.action(for: row, present: { !away.contains($0) }) else { return }
        switch action {
        case .goInside(let folder), .openPage(let folder):
            store.openAsFile(folder)
        case .openProject(let project):
            store.openProject(project)
        case .openFile(let path):
            guard let url = fileURL(path) else { return }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            preview = url
            #endif
        #if os(macOS)
        case .reveal(let path):
            if let url = fileURL(path) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        #else
        case .reveal:
            break
        #endif
        }
    }

    /// The page's empty room: a click there lets the row go and gives the to-dos' list the
    /// keyboard back, or the page when it has no to-dos.
    private func emptyRoom(hasTodos: Bool) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {
                selected = nil
                if hasTodos { focus.askKeys() } else { focused = true }
            }
    }

    /// The ids of the lines the to-dos' list draws, as it reads them.
    private func todoLineIDs(_ todos: [UUID]) -> [String] {
        // With nothing unfolded the lines are the to-dos themselves, read with no lookup.
        guard !focus.unfolded.isEmpty else { return todos.map { TodoLine.id($0, under: nil) } }
        return TodoList.lines(todos, store: store, focus: focus).1.map(\.id)
    }

    /// Whether a to-do line the list shows is ringed: a ring left on a line that is gone holds
    /// no key back from the rows.
    private func ringed(_ todos: [UUID]) -> Bool {
        guard let ring = focus.selected else { return false }
        return todoLineIDs(todos).contains(ring)
    }

    /// ⌘N on the page: a to-do right after the ringed one while the list has the keyboard, in
    /// this area, else one at the foot with its card open.
    private func newTodo(_ todos: [UUID]) {
        if !TodoList.addAfterRing(TodoList.lines(todos, store: store, focus: focus).1, store: store, focus: focus) { make(.todo) }
    }

    /// Moves the selection `offset` steps through the to-dos then the rows, ringing a to-do or
    /// selecting a row; the page takes the keyboard for a row, the list for a ring.
    private func step(_ offset: Int, rows: [ListingRow], todos: [UUID]) {
        switch DayKeys.areaStep(row: selected, ring: focus.selected, by: offset, todos: todoLineIDs(todos), rows: rows.map(\.id)) {
        case .ring(let line):
            selected = nil
            focus.selected = line
        case .row(let row):
            selected = row
            focus.selected = nil
            focused = true
        }
    }

    /// ↑ or ↓ past the to-dos' first or last line, from the list.
    private func stepOut(_ offset: Int, rows: [ListingRow], todos: [UUID]) -> Bool {
        guard shown != .gallery else { return false }
        step(offset, rows: rows, todos: todos)
        return true
    }

    /// Runs a key's action on the selected row; false leaves the key to the window.
    private func perform(_ action: DayKeys.AreaAction, rows: [ListingRow], todos: [UUID]) -> Bool {
        let row = rows.first { $0.id == selected }
        switch action {
        case .step(let offset):
            guard shown != .gallery else {
                selected = DayKeys.step(selected, by: offset, in: rows.map(\.id))
                focus.selected = nil
                return true
            }
            step(offset, rows: rows, todos: todos)
        case .open:
            guard let row else { return false }
            open(row)
        case .up:
            guard let parent = AreaListing.crumbs(id, in: store.tree).dropLast().last else { return false }
            openCrumb(parent)
        case .trash:
            guard let row, case .bud(let bud) = row.target else { return false }
            selected = DayKeys.after(removing: row.id, in: rows.map(\.id))
            store.trash(bud)
        case .preview:
            guard let row, let path = AreaListing.preview(for: row), !away.contains(path), let url = fileURL(path) else { return false }
            preview = preview == nil ? url : nil
        }
        return true
    }

    private func choose(_ view: AreaView) {
        picked = view
        views.set(view, of: id)
    }

    private func make(_ kind: ListingNew) {
        let taken = store.tree.children(of: id).map(\.text) + contents.listing.folders.map { ($0 as NSString).lastPathComponent }
        let name = AreaListing.freeName(kind.name, taken: taken)
        switch kind {
        case .folder:
            store.addFolder(name, under: id)
        case .todo:
            guard let bud = store.add(name, todo: true, under: id) else { return }
            focus.openNew(bud)
        case .document:
            // Opens with its name ready to type over, as a new area does.
            if let bud = store.add(name, todo: false, under: id) { store.rename(page: bud.id) }
        }
    }

    #if os(macOS)
    /// Moves each bud dropped by its id under the open folder, and each file or folder dropped
    /// from outside into it on disk.
    private func drop(_ items: [PageDrop]) -> Bool {
        let split = PageDropItem.split(items.compactMap(\.item))
        var landed = false
        for bud in split.buds { landed = store.land(bud, on: .into(id)) || landed }
        if !split.files.isEmpty { landed = drop(split.files) || landed }
        return landed
    }

    /// Moves each dropped file or folder into the open folder on disk, says so and offers to put
    /// them back; the vault's watch picks the change up.
    private func drop(_ urls: [URL]) -> Bool {
        guard store.vaultFolder != nil else { return false }
        guard let folder = store.folderURL(of: id) else {
            store.toasts.show(Undoable(message: "Still saving. Drop again in a moment", systemImage: "clock"))
            return false
        }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        var moved: [(from: URL, to: URL)] = []
        for url in urls where url.isFileURL {
            guard let target = AreaListing.destination(for: url, into: folder, exists: { files.fileExists(atPath: $0.path) }) else { continue }
            if (try? files.moveItem(at: url, to: target)) != nil { moved.append((url, target)) }
        }
        guard !moved.isEmpty else { return false }
        // The vault's watch reloads the buds; the files are read here.
        Task { contents = await store.contents(of: id) }
        let done = moved
        let what = done.count == 1 ? done[0].to.lastPathComponent : "\(done.count) items"
        store.toasts.show(Undoable(message: "Moved \(what) into \(store.tree.title(of: id))", systemImage: "folder") { [store] in
            Task { @MainActor in
                let files = FileManager.default
                for item in done.reversed() where !files.fileExists(atPath: item.from.path) {
                    if (try? files.moveItem(at: item.to, to: item.from)) == nil {
                        store.toasts.show(Undoable(message: "Could not put back “\(item.to.lastPathComponent)”", systemImage: "exclamationmark.triangle"))
                    }
                }
                store.filesChanged += 1
            }
        })
        return true
    }
    #endif
}

/// The Sort menu of a folder: Sort by, then Name, Newest, Oldest and Manual, the one the folder
/// sorts by checked.
struct SortMenu: View {
    let current: FolderSort
    let choose: (FolderSort) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Sort by")
                .textRole(.label)
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 2)
            ForEach(FolderSort.allCases, id: \.self) { sort in
                Button { choose(sort) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark")
                            .imageScale(.small)
                            .foregroundStyle(Theme.text)
                            .opacity(sort == current ? 1 : 0)
                            .frame(width: 14)
                        Text(sort.label).textRole(.body).foregroundStyle(Theme.text)
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(sort == current ? .isSelected : [])
            }
        }
        .padding(5)
        .frame(width: 180, alignment: .leading)
        .accessibilityIdentifier("sort-menu")
    }
}

#if os(macOS)
/// What lands on an area's page through its one drop on the Mac: a file from outside by its
/// address, or a bud by its id. A file is read first, so a Finder drag never reads as text.
private struct PageDrop: Transferable {
    let item: PageDropItem?

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in PageDrop(item: url.isFileURL ? .file(url) : nil) })
        ProxyRepresentation(importing: { (text: String) in PageDrop(item: PageDropItem(text)) })
    }
}
#endif

/// A file's card while the system draws its thumbnail, and after: its icon and kind until the
/// thumbnail arrives, so only this card draws again when it does.
private struct ThumbnailPreview<Placeholder: View>: View {
    let url: URL?
    let modified: Date?
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.surface)
            } else {
                placeholder()
            }
        }
        .task(id: Thumbnails.key(url?.path ?? "", modified)) {
            guard let url else { return }
            image = await Thumbnails.shared.image(of: url, modified: modified)
        }
    }
}

/// The system's thumbnails of files, kept by path and modified date, so a file changed on disk
/// is drawn again and an unchanged one is not. A newer date drops the path's older thumbnail; a
/// failed or cancelled request is asked again next time.
@MainActor
final class Thumbnails {
    static let shared = Thumbnails()

    private final class Box {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.totalCostLimit = 40 * 1024 * 1024
        return cache
    }()
    /// The key each path was last asked under.
    private var latest: [String: String] = [:]
    private var asking: [String: Task<CGImage?, Never>] = [:]

    static func key(_ path: String, _ modified: Date?) -> String {
        "\(path)|\(modified?.timeIntervalSinceReferenceDate ?? 0)"
    }

    /// `url`'s thumbnail as of `modified`; nil when the system has none for it.
    func image(of url: URL, modified: Date?) async -> CGImage? {
        let key = Self.key(url.path, modified)
        if let old = latest[url.path], old != key { cache.removeObject(forKey: old as NSString) }
        latest[url.path] = key
        if let box = cache.object(forKey: key as NSString) { return box.image }
        let task = asking[key] ?? Task { await Self.generate(url) }
        asking[key] = task
        let image = await task.value
        asking[key] = nil
        if let image {
            cache.setObject(Box(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
        }
        return image
    }

    private nonisolated static func generate(_ url: URL) async -> CGImage? {
        #if canImport(QuickLookThumbnailing)
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: 320, height: 150), scale: 2, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        #else
        return nil
        #endif
    }
}
#endif
