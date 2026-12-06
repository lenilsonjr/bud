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
    /// What the vault read of the folder: its files and repositories, and its buds' dates.
    @State var contents = FolderContents()
    /// Where each folder's view is remembered.
    var views = ListingViews()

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
    @FocusState private var fileNaming: Bool
    /// The file Move to… is picking a folder for.
    @State private var movingFile: ListingRow?

    var body: some View {
        let model = store.areaListing(id, contents: contents, describe: Self.describe)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if !model.todos.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("To-dos").textRole(.label).foregroundStyle(Theme.text2)
                        TodoList(store: store, focus: focus, ids: model.todos)
                    }
                }
                if shown == .gallery {
                    gallery(model.cards(tree: store.tree, items: contents.items, now: store.now))
                } else {
                    table(model.rows)
                }
                #if os(macOS)
                Text("Drop files or folders here. They are moved into \(shownPath).")
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
                    .frame(maxWidth: .infinity)
                #endif
            }
            .padding(.horizontal, compact ? 20 : 48)
            .padding(.top, compact ? 20 : 40)
            .padding(.bottom, 48)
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
        .onDayKeys({ naming || renamingFile != nil ? nil : DayKeys.areaAction(for: $0, gallery: shown == .gallery, in: keys) }) { perform($0, rows: model.rows) }
        // One selection on the page: a ringed to-do clears the listing's row, a row the to-do's
        // ring. The to-dos' list takes the keys while it has the keyboard and leaves the rest
        // (⌘↑, the rows' keys) to the page.
        .onChange(of: focus.selected) { _, now in if now != nil { selected = nil } }
        .onChange(of: store.lastCommand) { _, now in
            if now?.command == .newTodo, now?.bud == id { make(.todo) }
        }
        .onAppear { focused = true }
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

    private var header: some View {
        let bud = store.tree.bud(id)
        let row = bud.map(AreaRow.init)
        let crumbs = AreaListing.crumbs(id, in: store.tree).dropLast()
        return VStack(alignment: .leading, spacing: 10) {
            if !crumbs.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(crumbs), id: \.self) { crumb in
                        Button(store.tree.bud(crumb).map { AreaRow($0).name } ?? "") { store.openAsFile(crumb) }
                            .buttonStyle(.plain)
                            .textRole(.label)
                            .foregroundStyle(Theme.text2)
                            .budMenu(crumb, store: store, template: false)
                            .budDropTarget { store.land($0, on: .into(crumb)) }
                        Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Theme.text3)
                    }
                }
            }
            HStack(alignment: .center, spacing: 18) {
                PageTitle(
                    name: row?.name ?? "", emoji: row?.emoji, slot: .large(placeholder: "folder"),
                    asked: store.naming == id, editing: $naming, onTaken: { store.naming = nil },
                    onRename: { store.rename(id, to: $0) }, onPickEmoji: { store.pickEmoji(id, $0) }
                ) {
                    Text(shownPath).textRole(.mono).foregroundStyle(Theme.text3).lineLimit(1).truncationMode(.middle)
                }
                if !compact {
                    Spacer(minLength: 16)
                    controls
                }
            }
            if compact {
                HStack(spacing: 12) {
                    controls
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// List or Gallery, and New.
    @ViewBuilder private var controls: some View {
        Segmented(
            selection: Binding(get: { shown }, set: { choose($0) }), options: AreaView.allCases,
            label: \.label, icon: { $0.icon })
        newMenu
    }

    private var newMenu: some View {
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

    private func table(_ rows: [ListingRow]) -> some View {
        VStack(spacing: 0) {
            line(name: Text("Name"), kind: Text("Kind"), count: Text(""), modified: Text("Modified"))
                .textRole(.eyebrow)
                .foregroundStyle(Theme.text3)
                .padding(.bottom, 8)
            Rectangle().fill(Theme.line).frame(height: 1)
            ForEach(rows) { row in
                rowView(row)
                Rectangle().fill(Theme.line).frame(height: 1)
            }
        }
    }

    private func rowView(_ row: ListingRow) -> some View {
        let gone = isAway(row)
        let name = HStack(spacing: 10) {
            Group {
                if let emoji = row.emoji { Text(emoji) } else { Image(systemName: Self.icon(row.kind)) }
            }
            .foregroundStyle(Theme.text2)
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
        .modifier(Opens(row: row, select: { select(row) }, open: { open(row) }))
        .modifier(Drags(row: row, store: store))
        .modifier(menu(row))
        .accessibilityHint(gone ? AreaListing.awayText : "")
    }

    /// A bud's row or card drags by its id, and a folder's takes a bud dropped on it. A file
    /// or a repository stays where it is.
    private struct Drags: ViewModifier {
        let row: ListingRow
        let store: BudStore

        func body(content: Content) -> some View {
            if case .bud(let id) = row.target {
                if row.kind == .folder {
                    content.budDraggable(id).budDropTarget { store.land($0, on: .into(id)) }
                } else {
                    content.budDraggable(id)
                }
            } else {
                content
            }
        }
    }

    /// Selecting a row or a card on a tap, opening it on a double tap, as List and Gallery share.
    private struct Opens: ViewModifier {
        let row: ListingRow
        let select: () -> Void
        let open: () -> Void

        func body(content: Content) -> some View {
            content
                #if os(macOS)
                .onTapGesture(count: 2, perform: open)
                .onTapGesture(perform: select)
                #else
                // A tap opens on a touch screen; it selects as well, so Space previews from a
                // keyboard.
                .onTapGesture {
                    select()
                    open()
                }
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
                Group {
                    if let emoji = row.emoji { Text(emoji) } else { Image(systemName: Self.icon(row.kind)) }
                }
                .foregroundStyle(Theme.text2)
                rowName(row, role: .body)
            }
            Text(card.caption).textRole(.mono).foregroundStyle(Theme.text3).lineLimit(1)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(selected == row.id ? Theme.leafSoft : Color.clear))
        .contentShape(Rectangle())
        .modifier(Opens(row: row, select: { select(row) }, open: { open(row) }))
        .modifier(Drags(row: row, store: store))
        .modifier(menu(row))
    }

    /// A row's or a card's name, or the field it becomes while a file is renamed: Return
    /// renames it on disk, Escape or leaving it keeps the name it has.
    @ViewBuilder
    private func rowName(_ row: ListingRow, role: TextRole) -> some View {
        if renamingFile == row.id {
            TextField("Name", text: $fileDraft)
                .textFieldStyle(.plain)
                .textRole(role)
                .foregroundStyle(Theme.text)
                .focused($fileNaming)
                .onSubmit { commitFileName(row) }
                #if os(macOS)
                .onExitCommand { renamingFile = nil }
                #else
                .submitLabel(.done)
                .onKeyPress(.escape) {
                    renamingFile = nil
                    return .handled
                }
                #endif
                .onChange(of: fileNaming) { _, now in if !now, renamingFile == row.id { renamingFile = nil } }
                .onAppear { fileNaming = true }
        } else {
            Text(row.name)
                .textRole(role)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
        }
    }

    private func commitFileName(_ row: ListingRow) {
        guard renamingFile == row.id, case .path(let path) = row.target else { return }
        renamingFile = nil
        store.renameFile(path, to: fileDraft)
    }

    /// The menu a row or a card carries: the bud menu for a bud, the file menu for a file or a
    /// repository.
    private func menu(_ row: ListingRow) -> some ViewModifier {
        RowMenu(
            row: row, store: store, items: FileMenuModel.items(for: row, mac: Self.mac, away: isAway(row)),
            perform: { perform($0, on: row) })
    }

    #if os(macOS)
    static let mac = true
    #else
    static let mac = false
    #endif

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
            select(row)
            fileDraft = row.name
            renamingFile = row.id
        case .moveTo:
            movingFile = row
        case .trash:
            if selected == row.id { selected = nil }
            store.trashFile(path)
        case .copyPath:
            guard let url = fileURL(path) else { return }
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
            #elseif os(iOS)
            UIPasteboard.general.string = url.path
            #endif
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
                content.contextMenu {
                    ForEach(items, id: \.self) { item in
                        if item == .trash { Divider() }
                        Button(Self.title(item), systemImage: Self.icon(item), role: item == .trash ? .destructive : nil) {
                            perform(item)
                        }
                    }
                }
            }
        }

        static func title(_ item: FileMenuItem) -> String {
            switch item {
            case .open: return "Open"
            case .preview: return "Preview"
            case .reveal: return "Reveal in Finder"
            case .rename: return "Rename…"
            case .moveTo: return "Move to…"
            case .trash: return "Trash"
            case .copyPath: return "Copy path"
            }
        }

        static func icon(_ item: FileMenuItem) -> String {
            switch item {
            case .open: return "arrow.up.left.and.arrow.down.right"
            case .preview: return "eye"
            case .reveal: return "folder"
            case .rename: return "pencil"
            case .moveTo: return "arrow.turn.down.right"
            case .trash: return "trash"
            case .copyPath: return "doc.on.doc"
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
            Image(systemName: Self.icon(row.kind)).font(Theme.font(TextStyle(typeface: .text, size: 32, weight: 300)))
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
        case .folder: return "folder"
        case .project: return "checklist"
        case .document: return "doc.text"
        case .file: return "doc"
        case .repository: return "arrow.triangle.branch"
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

    /// Runs a key's action on the selected row; false leaves the key to the window.
    private func perform(_ action: DayKeys.AreaAction, rows: [ListingRow]) -> Bool {
        let row = rows.first { $0.id == selected }
        switch action {
        case .step(let offset):
            selected = DayKeys.step(selected, by: offset, in: rows.map(\.id))
            focus.selected = nil
        case .open:
            guard let row else { return false }
            open(row)
        case .up:
            guard let parent = AreaListing.crumbs(id, in: store.tree).dropLast().last else { return false }
            store.openAsFile(parent)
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

    /// Moves each dropped file or folder into the open folder on disk; the vault's watch picks
    /// the change up.
    private func drop(_ urls: [URL]) -> Bool {
        guard store.vaultFolder != nil else { return false }
        guard let folder = store.folderURL(of: id) else {
            store.toasts.show(Undoable(message: "Still saving. Drop again in a moment", systemImage: "clock"))
            return false
        }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        var moved = false
        for url in urls where url.isFileURL {
            guard let target = AreaListing.destination(for: url, into: folder, exists: { files.fileExists(atPath: $0.path) }) else { continue }
            moved = (try? files.moveItem(at: url, to: target)) != nil || moved
        }
        guard moved else { return false }
        // The vault's watch reloads the buds; the files are read here.
        Task { contents = await store.contents(of: id) }
        return true
    }
    #endif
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
