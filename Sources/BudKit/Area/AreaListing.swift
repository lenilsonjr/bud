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
    /// A document or a project: its page.
    case openPage(UUID)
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

/// What an area or a folder shows: the to-dos that sit directly in it, then its listing. The
/// buds come from the tree, the files and repositories from the folder on disk.
public struct AreaListing: Hashable, Sendable {
    /// The open to-dos directly in the folder that hold none: they show above the listing.
    public var todos: [UUID]
    /// Folders, projects, documents, then repositories and files.
    public var rows: [ListingRow]

    /// `path` is a bud's path in the vault; `onDisk` says whether the vault is a folder of files,
    /// where a bud with no `.md` is a folder. `modified` reads a bud's file; nil falls back to
    /// when it was made. `describe` names a file's kind from its extension, as the system does.
    public init(
        folder: UUID, tree: Tree, listing: ListingRecord, onDisk: Bool = false,
        path: (UUID) -> String = { $0.uuidString }, modified: (UUID) -> Date? = { _ in nil },
        describe: (String) -> String? = { _ in nil }
    ) {
        let lookup = TodoLookup(tree)
        var todos: [UUID] = [], folders: [ListingRow] = [], projects: [ListingRow] = [], documents: [ListingRow] = []
        for bud in tree.children(of: folder) where !bud.isDone {
            let date = modified(bud.id) ?? bud.created
            let row = AreaRow(bud)
            if bud.isTodo {
                let progress = lookup.progress(of: bud.id)
                if progress.total == 0 {
                    todos.append(bud.id)
                } else {
                    projects.append(ListingRow(
                        target: .bud(bud.id), kind: .project, name: row.name, emoji: row.emoji, kindText: "Project",
                        count: "\(progress.done) of \(progress.total) done", modified: date))
                }
            } else if Self.isFolder(bud, in: tree, path: path(bud.id), onDisk: onDisk) {
                let open = tree.walk(under: bud.id).filter { $0.state == .open }.count
                folders.append(ListingRow(
                    target: .bud(bud.id), kind: .folder, name: row.name, emoji: row.emoji, kindText: "Folder",
                    count: open == 0 ? nil : "\(open) \(open == 1 ? "to-do" : "to-dos")", modified: date))
            } else {
                documents.append(ListingRow(
                    target: .bud(bud.id), kind: .document, name: row.name, emoji: row.emoji, kindText: "Document",
                    count: nil, modified: date))
            }
        }
        let repositories = listing.repositories.sorted { Self.byName($0.name, $1.name) }.map {
            ListingRow(
                target: .path($0.path), kind: .repository, name: $0.name, emoji: nil,
                kindText: $0.branch.map { "Repository · \($0)" } ?? "Repository", count: nil, modified: $0.modified)
        }
        let files = listing.files.sorted { Self.byName($0.name, $1.name) }.map {
            ListingRow(
                target: .path($0.path), kind: .file, name: $0.name, emoji: nil,
                kindText: describe($0.fileExtension) ?? Self.kind(ofExtension: $0.fileExtension), count: nil,
                modified: $0.modified)
        }
        self.todos = todos
        rows = folders + projects + documents + repositories + files
    }

    /// Whether a note is a folder: no text of its own, and buds inside it or, on disk, no file
    /// beside its folder. An area is always one.
    public static func isFolder(_ bud: Bud, in tree: Tree, path: String, onDisk: Bool) -> Bool {
        if bud.parent == rootID { return true }
        guard !bud.isTodo, bud.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if onDisk, !path.hasSuffix(".md") { return true }
        return !tree.children(of: bud.id).isEmpty
    }

    /// What opening `row` does.
    public static func action(for row: ListingRow) -> ListingAction {
        switch (row.kind, row.target) {
        case (.folder, .bud(let id)): return .goInside(id)
        case (_, .bud(let id)): return .openPage(id)
        case (.repository, .path(let path)): return .reveal(path)
        case (_, .path(let path)): return .openFile(path)
        }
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

    /// The folder as the header writes it under the name: "~/Bud/" and its path in the vault,
    /// without the `.md`; for a vault with no folder, the names from the area down.
    public static func shownPath(_ folder: UUID, in tree: Tree, diskPath: String?) -> String {
        if let diskPath {
            return "~/Bud/" + (diskPath.hasSuffix(".md") ? String(diskPath.dropLast(3)) : diskPath)
        }
        return "~/Bud/" + crumbs(folder, in: tree).compactMap { tree.bud($0)?.text }.joined(separator: "/")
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
    /// "Name 2.pdf" when the name is taken. Nil when it is already there, or is the folder or
    /// one that holds it.
    public static func destination(for source: URL, into folder: URL, exists: (URL) -> Bool) -> URL? {
        let from = source.standardizedFileURL.path, into = folder.standardizedFileURL.path
        if source.standardizedFileURL.deletingLastPathComponent().path == into { return nil }
        if into == from || into.hasPrefix(from + "/") { return nil }
        let ext = source.pathExtension, stem = source.deletingPathExtension().lastPathComponent
        var name = source.lastPathComponent
        var n = 1
        while exists(folder.appendingPathComponent(name)) {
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

    private static func byName(_ a: String, _ b: String) -> Bool {
        a.localizedStandardCompare(b) == .orderedAscending
    }
}
