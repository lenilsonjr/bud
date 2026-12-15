import Foundation

/// One row of a folder's listing: a folder, a project, a document, a file or a repository, with
/// its kind and the count beside it.
public struct ListingRow: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable { case folder, project, document, file, repository }

    /// What the row names: a bud by id, or a file or repository by its path in the vault.
    public enum Target: Hashable, Sendable {
        case bud(UUID)
        case path(String)
    }

    public var target: Target
    public var kind: Kind
    public var name: String
    public var emoji: String?
    /// "Folder", "Project", "Document", "PDF", "Repository · main".
    public var kindText: String
    /// "3 to-dos" on a folder, "2 of 5 done" on a project; nil for none.
    public var count: String?
    public var modified: Date?

    public var id: String {
        switch target {
        case .bud(let id): return id.uuidString
        case .path(let path): return path
        }
    }
}

/// What opening a row does.
public enum ListingAction: Hashable, Sendable {
    /// A folder: the page goes inside it.
    case goInside(UUID)
    /// A document: its page.
    case openPage(UUID)
    /// A project: the project's page, as Projects opens it, not its document.
    case openProject(UUID)
    /// A file: the system's default app, by its path in the vault.
    case openFile(String)
    /// A repository: shown where it lives, never opened as buds.
    case reveal(String)
}

/// What New makes in the open folder.
public enum ListingNew: CaseIterable, Hashable, Sendable {
    case folder, todo, document

    /// The menu's word.
    public var label: String {
        switch self {
        case .folder: return "Folder"
        case .todo: return "To-do"
        case .document: return "Document"
        }
    }

    /// The name the new one takes, before it is named.
    public var name: String {
        switch self {
        case .folder: return "New folder"
        case .todo: return "New to-do"
        case .document: return "Untitled"
        }
    }
}

/// What the vault read of one folder: its listing, the modified date of each bud's file, and
/// how much each folder in it holds.
public struct FolderContents: Hashable, Sendable {
    public var listing: ListingRecord
    public var modified: [UUID: Date]
    /// The buds, files and repositories in each folder of the listing, as the vault read them.
    public var items: [UUID: Int]

    public init(listing: ListingRecord = ListingRecord(), modified: [UUID: Date] = [:], items: [UUID: Int] = [:]) {
        self.listing = listing
        self.modified = modified
        self.items = items
    }
}

/// What an area or a folder shows: the to-dos that sit directly in it, then its listing. The
/// buds come from the tree, the files and repositories from the folder on disk.
public struct AreaListing: Hashable, Sendable {
    /// The open to-dos directly in the folder that hold none: they show above the listing.
    public var todos: [UUID]
    /// Folders, projects, documents, then repositories and files.
    public var rows: [ListingRow]
    /// How the rows are sorted, and so whether they drag: only by hand.
    public var sort: FolderSort

    /// `isFolder` says which notes are folders. `modified` is a bud's file's date; nil falls
    /// back to when it was made. `describe` names a file's kind from its extension, as the
    /// system does. `sort` sorts each section of rows; nil is the folder's own, as
    /// `FolderSort.of` reads it. The to-dos keep the folder's order whatever the sort, so ⌘↑
    /// and ⌘↓ and a drag move them where they show.
    public init(
        folder: UUID, tree: Tree, listing: ListingRecord, isFolder: (Bud) -> Bool = { $0.parent == rootID },
        modified: (UUID) -> Date? = { _ in nil }, describe: (String) -> String? = { _ in nil }, sort: FolderSort? = nil
    ) {
        let sort = sort ?? FolderSort.of(folder, in: tree)
        self.sort = sort
        let lookup = TodoLookup(tree)
        // The buds under each one, built once, so counting a folder's to-dos walks only it.
        let under = Dictionary(grouping: tree.buds, by: \.parent)
        func openTodos(_ id: UUID) -> Int {
            var count = 0, stack = [id], seen: Set<UUID> = [id]
            while let next = stack.popLast() {
                for bud in under[next] ?? [] where seen.insert(bud.id).inserted {
                    if bud.state == .open { count += 1 }
                    stack.append(bud.id)
                }
            }
            return count
        }
        var todos: [UUID] = [], folders: [ListingRow] = [], projects: [ListingRow] = [], documents: [ListingRow] = []
        let kids = tree.children(of: folder).filter { !$0.isDone }
        // Each to-do's progress is read once: none inside makes it a to-do above the listing.
        var progress: [UUID: ProgressRecord] = [:]
        for bud in kids where bud.isTodo {
            let read = lookup.progress(of: bud.id)
            if read.total == 0 { todos.append(bud.id) } else { progress[bud.id] = read }
        }
        for bud in sort.arrange(kids, modified: modified) {
            let date = modified(bud.id) ?? bud.created
            let row = AreaRow(bud)
            if bud.isTodo {
                if let progress = progress[bud.id] {
                    projects.append(ListingRow(
                        target: .bud(bud.id), kind: .project, name: row.name, emoji: row.emoji, kindText: "Project",
                        count: "\(progress.done) of \(progress.total) done", modified: date))
                }
            } else if isFolder(bud) {
                let open = openTodos(bud.id)
                folders.append(ListingRow(
                    target: .bud(bud.id), kind: .folder, name: row.name, emoji: row.emoji, kindText: "Folder",
                    count: open == 0 ? nil : "\(open) \(open == 1 ? "to-do" : "to-dos")", modified: date))
            } else {
                documents.append(ListingRow(
                    target: .bud(bud.id), kind: .document, name: row.name, emoji: row.emoji, kindText: "Document",
                    count: nil, modified: date))
            }
        }
        let repositories = sort.arrange(listing.repositories.map {
            ListingRow(
                target: .path($0.path), kind: .repository, name: $0.name, emoji: nil,
                kindText: $0.branch.map { "Repository · \($0)" } ?? "Repository", count: nil, modified: $0.modified)
        })
        let files = sort.arrange(listing.files.map {
            ListingRow(
                target: .path($0.path), kind: .file, name: $0.name, emoji: nil,
                kindText: describe($0.fileExtension) ?? Self.kind(ofExtension: $0.fileExtension), count: nil,
                modified: $0.modified)
        })
        self.todos = todos
        rows = folders + projects + documents + repositories + files
    }

    /// Whether a bud is a folder: an area, one made as a folder, or, on disk, a note with no
    /// text that is a folder: no `.md` of its own, or a folder beside its file as the vault
    /// reports it (`Bud.folder`), so a folder that got a file for its sort or its place stays
    /// one. A note with text is a document, whatever it holds, so its text stays editable.
    /// `path` is nil while it is not known, or off disk.
    public static func isFolder(_ bud: Bud, made: Bool, path: String?) -> Bool {
        if bud.parent == rootID || made { return true }
        guard !bud.isTodo, bud.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let path else { return false }
        return !path.hasSuffix(".md") || bud.folder
    }

    /// What opening `row` does.
    public static func action(for row: ListingRow) -> ListingAction {
        switch (row.kind, row.target) {
        case (.folder, .bud(let id)): return .goInside(id)
        case (.project, .bud(let id)): return .openProject(id)
        case (_, .bud(let id)): return .openPage(id)
        case (.repository, .path(let path)): return .reveal(path)
        case (_, .path(let path)): return .openFile(path)
        }
    }

    /// What a file or a repository says in place of its kind on a device that does not hold it:
    /// only Markdown travels between devices, so the rest stays where it was put.
    public static let awayText = "Not on this device"

    /// How many of the list's columns fit a page `width` wide, from the left: the name with its
    /// kind beside it, then the kind in its column, the modified date, and the count. Nil, a
    /// page not yet laid out, draws them all.
    public static func columns(width: Double?) -> Int {
        guard let width else { return 4 }
        if width < 560 { return 1 }
        if width < 700 { return 2 }
        return width < 860 ? 3 : 4
    }

    /// Whether `row` is a file or a repository this device does not hold. `present` says
    /// whether a path in the vault is on this device.
    public static func isAway(_ row: ListingRow, present: (String) -> Bool) -> Bool {
        guard row.kind == .file || row.kind == .repository, case .path(let path) = row.target else { return false }
        return !present(path)
    }

    /// What opening `row` does on a device that may not hold its file: nothing for one that is
    /// away, else what `action(for:)` says.
    public static func action(for row: ListingRow, present: (String) -> Bool) -> ListingAction? {
        isAway(row, present: present) ? nil : action(for: row)
    }

    /// The file Space previews: a file's path, nil for anything else.
    public static func preview(for row: ListingRow) -> String? {
        guard row.kind == .file, case .path(let path) = row.target else { return nil }
        return path
    }

    /// A file's kind when the system has no name for it: a few common ones, else the extension.
    public static func kind(ofExtension ext: String) -> String {
        switch ext.lowercased() {
        case "": return "File"
        case "pdf": return "PDF"
        case "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "svg": return "Image"
        case "mov", "mp4", "m4v": return "Video"
        case "mp3", "m4a", "wav", "aiff": return "Audio"
        case "pen", "fig", "sketch", "psd", "ai", "xd": return "Design file"
        case "txt": return "Text"
        case "csv", "xlsx", "numbers": return "Spreadsheet"
        case "zip": return "Archive"
        default: return "\(ext.uppercased()) file"
        }
    }

    /// The modified date as a row writes it: "today", the weekday within the week before,
    /// else "12 Nov".
    public static func modified(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let ago = DayText.days(from: date, to: now, calendar: calendar)
        if ago == 0 { return "today" }
        if (1...6).contains(ago) { return DayText.formatter(format: "EEE", calendar: calendar).string(from: date) }
        return DayText.formatter(format: "d MMM", calendar: calendar).string(from: date)
    }

    /// The folder as the header writes it under the name: its folder on disk, with the home
    /// folder as "~"; for a vault with no folder, the names from the area down.
    public static func shownPath(_ folder: UUID, in tree: Tree, disk: URL?, home: String = NSHomeDirectory()) -> String {
        guard let disk else { return crumbs(folder, in: tree).compactMap { tree.bud($0)?.text }.joined(separator: "/") }
        let path = disk.standardizedFileURL.path
        let home = URL(fileURLWithPath: home).standardizedFileURL.path
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// The folders from the area down to `folder`, both included: the breadcrumb.
    public static func crumbs(_ folder: UUID, in tree: Tree) -> [UUID] {
        var chain: [UUID] = []
        var cursor: UUID? = folder
        while let id = cursor, id != rootID, !chain.contains(id) {
            chain.insert(id, at: 0)
            cursor = tree.parent(of: id)
        }
        return chain
    }

    /// Where a file or folder dropped from outside lands in `folder`: under its own name, or
    /// "Name 2.pdf" when the name is taken. A folder `X` beside `X.md`, or `X.md` beside a
    /// folder `X`, would join a bud's children, so it counts as taken too. Nil when it is
    /// already there, or is the folder or one that holds it.
    public static func destination(for source: URL, into folder: URL, exists: (URL) -> Bool) -> URL? {
        let from = source.standardizedFileURL.path, into = folder.standardizedFileURL.path
        if source.standardizedFileURL.deletingLastPathComponent().path == into { return nil }
        if into == from || into.hasPrefix(from + "/") { return nil }
        let ext = source.pathExtension, stem = source.deletingPathExtension().lastPathComponent
        func taken(_ name: String) -> Bool {
            let url = folder.appendingPathComponent(name), stem = (name as NSString).deletingPathExtension
            if exists(url) { return true }
            if (name as NSString).pathExtension.isEmpty { return exists(folder.appendingPathComponent(name + ".md")) }
            return (name as NSString).pathExtension.lowercased() == "md" && exists(folder.appendingPathComponent(stem))
        }
        var name = source.lastPathComponent
        var n = 1
        while taken(name) {
            n += 1
            name = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
        }
        return folder.appendingPathComponent(name)
    }

    /// `base`, or "base 2" and on when a name in `taken` has it, case aside.
    public static func freeName(_ base: String, taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        var name = base, n = 1
        while used.contains(name.lowercased()) {
            n += 1
            name = "\(base) \(n)"
        }
        return name
    }
}
