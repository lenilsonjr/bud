#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
import QuickLook
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

/// An area or a folder open: its emoji and name with its path under them, the to-dos that sit
/// directly in it, then what it holds. Opening a folder goes inside it, a document or a project
/// opens its page, a file goes to the system's default app; Space previews a file. Files and
/// folders dropped from outside are moved into the folder on disk.
struct AreaPage: View {
    let id: UUID
    @ObservedObject var store: BudStore
    /// What the vault read of the folder: its files and repositories, and its buds' dates.
    @State var contents = FolderContents()

    @StateObject private var focus = TodoFocus()
    @State private var selected: String?
    @State private var preview: URL?
    @State private var dropping = false
    @FocusState private var focused: Bool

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
                table(model.rows)
                #if os(macOS)
                Text("Drop files or folders here. They are moved into \(shownPath).")
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
                    .frame(maxWidth: .infinity)
                #endif
            }
            .padding(.horizontal, 48)
            .padding(.top, 40)
            .padding(.bottom, 48)
        }
        .background(dropping ? Theme.leafSoft : Color.clear)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.space) {
            guard let row = model.rows.first(where: { $0.id == selected }), let path = AreaListing.preview(for: row),
                  let url = fileURL(path) else { return .ignored }
            preview = preview == nil ? url : nil
            return .handled
        }
        .quickLookPreview($preview)
        #if os(macOS)
        .dropDestination(for: URL.self, action: { urls, _ in drop(urls) }, isTargeted: { dropping = $0 })
        #endif
        .task(id: store.tree) { contents = await store.contents(of: id) }
    }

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
                        Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Theme.text3)
                    }
                }
            }
            HStack(alignment: .center, spacing: 18) {
                Group {
                    if let emoji = row?.emoji {
                        Text(emoji).font(Theme.font(TextStyle(typeface: .display, size: 44, weight: 400)))
                    } else {
                        Image(systemName: "folder").font(Theme.font(TextStyle(typeface: .display, size: 36, weight: 400))).foregroundStyle(Theme.text2)
                    }
                }
                .frame(width: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row?.name ?? "").textRole(.display).foregroundStyle(Theme.text).lineLimit(1)
                    Text(shownPath).textRole(.mono).foregroundStyle(Theme.text3).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 16)
                Segmented(
                    selection: Binding(get: { AreaView.list }, set: { _ in }), options: AreaView.allCases,
                    label: \.label, icon: { $0.icon })
                    .accessibilityHint("Gallery comes later")
                newMenu
            }
        }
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
        let name = HStack(spacing: 10) {
            Group {
                if let emoji = row.emoji { Text(emoji) } else { Image(systemName: Self.icon(row.kind)) }
            }
            .foregroundStyle(Theme.text2)
            .frame(width: 20)
            Text(row.name)
                .textRole(row.kind == .project ? .cardTitle : .body)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
        }
        return line(
            name: name,
            kind: Text(row.kindText).textRole(.body).foregroundStyle(Theme.text2),
            count: Text(row.count ?? "").textRole(.body).foregroundStyle(Theme.text2),
            modified: Text(row.modified.map { AreaListing.modified($0, now: store.now) } ?? "").textRole(.mono)
                .foregroundStyle(Theme.text2)
        )
        .padding(.vertical, 10)
        .background(selected == row.id ? Theme.leafSoft : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(row) }
        .onTapGesture {
            selected = row.id
            focused = true
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction { open(row) }
    }

    private func line(name: some View, kind: some View, count: some View, modified: some View) -> some View {
        HStack(spacing: 12) {
            name.frame(maxWidth: .infinity, alignment: .leading)
            kind.frame(width: 200, alignment: .leading)
            count.frame(width: 140, alignment: .leading)
            modified.frame(width: 90, alignment: .leading)
        }
        .padding(.horizontal, 8)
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

    private func open(_ row: ListingRow) {
        switch AreaListing.action(for: row) {
        case .goInside(let folder), .openPage(let folder):
            store.openAsFile(folder)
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

    private func make(_ kind: ListingNew) {
        let taken = store.tree.children(of: id).map(\.text) + contents.listing.folders.map { ($0 as NSString).lastPathComponent }
        let name = AreaListing.freeName(kind.name, taken: taken)
        switch kind {
        case .folder:
            store.addFolder(name, under: id)
        case .todo:
            guard let bud = store.add(name, todo: true, under: id) else { return }
            focus.toggleOpen(TodoLine(bud: bud, depth: 0, under: nil, unfolded: false))
        case .document:
            if let bud = store.add(name, todo: false, under: id) { store.openAsFile(bud.id) }
        }
    }

    #if os(macOS)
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

/// The listing's two views; Gallery comes in its own change.
enum AreaView: CaseIterable, Hashable {
    case list, gallery

    var label: String { self == .list ? "List" : "Gallery" }
    var icon: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}
#endif
