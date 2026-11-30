import Foundation

/// The listing's two views.
public enum AreaView: String, CaseIterable, Hashable, Sendable {
    case list, gallery

    var label: String { self == .list ? "List" : "Gallery" }
    var icon: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}

/// The view each folder was last shown in, kept in `UserDefaults` under the folder's id, which
/// stays when the folder is renamed or moved. A folder never chosen, or a value this version does
/// not know, shows as a list.
public struct ListingViews {
    static let prefix = "bud.listing.view."

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The view the folder `id` shows in.
    public func view(of id: UUID) -> AreaView {
        guard let raw = defaults.object(forKey: Self.prefix + id.uuidString) as? String else { return .list }
        return AreaView(rawValue: raw) ?? .list
    }

    /// Remembers `view` for the folder `id`. A list is the default, so it is kept as no value.
    public func set(_ view: AreaView, of id: UUID) {
        if view == .list {
            defaults.removeObject(forKey: Self.prefix + id.uuidString)
        } else {
            defaults.set(view.rawValue, forKey: Self.prefix + id.uuidString)
        }
    }

    /// Forgets the choices of folders that are gone: those `exists` no longer knows.
    public func forget(unless exists: (UUID) -> Bool) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) {
            if UUID(uuidString: String(key.dropFirst(Self.prefix.count))).map(exists) != true {
                defaults.removeObject(forKey: key)
            }
        }
    }
}

/// One to-do as a project's card shows it.
public struct GalleryTodo: Hashable, Sendable {
    public var text: String
    public var done: Bool
}

/// One card of the gallery: the row it shows, its preview, and the line under its name.
public struct GalleryCard: Hashable, Sendable, Identifiable {
    public enum Preview: Hashable, Sendable {
        /// A folder: how many it holds.
        case folder(items: Int)
        /// A document: its first lines.
        case lines([String])
        /// A project: its first to-dos.
        case todos([GalleryTodo])
        /// A file: the system's thumbnail of it, by its path in the vault; its icon and its kind
        /// while there is none.
        case thumbnail(String)
        /// No preview: its icon and its kind.
        case icon
    }

    public var row: ListingRow
    public var preview: Preview
    /// "3 to-dos", "Project · 2 of 5", "Document · 23 Nov", "PDF · 3 Sep", "Repository · main".
    public var caption: String

    public var id: String { row.id }

    /// The lines a document's card shows, the to-dos a project's card shows.
    static let lines = 6, todos = 5

    /// The card for `row`, its buds read through `lookup`. `items` is how much each folder
    /// holds on disk; a folder it does not know counts its buds.
    public init(_ row: ListingRow, lookup: TodoLookup, items: [UUID: Int] = [:], now: Date, calendar: Calendar = .current) {
        self.row = row
        let tree = lookup.tree
        let date = row.modified.map { AreaListing.modified($0, now: now, calendar: calendar) }
        func joined(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: " · ") }
        let bud: UUID? = if case .bud(let id) = row.target { id } else { nil }
        switch row.kind {
        case .folder:
            preview = .folder(items: bud.map { items[$0] ?? tree.children(of: $0).filter { !$0.isDone }.count } ?? 0)
            caption = row.count ?? date ?? ""
        case .project:
            let progress = bud.map { lookup.progress(of: $0) } ?? ProgressRecord(done: 0, total: 0)
            let todos = bud.map { lookup.inside($0) } ?? []
            preview = .todos(todos.prefix(Self.todos).map { GalleryTodo(text: AreaRow($0).name, done: $0.isDone) })
            caption = joined(row.kindText, "\(progress.done) of \(progress.total)")
        case .document:
            let lines = Self.readable(bud.flatMap { tree.bud($0)?.body } ?? "")
            preview = lines.isEmpty ? .icon : .lines(lines)
            caption = joined(row.kindText, date)
        case .file:
            if case .path(let path) = row.target { preview = .thumbnail(path) } else { preview = .icon }
            caption = joined(row.kindText, date)
        case .repository:
            preview = .icon
            caption = row.kindText
        }
    }

    /// A document's first lines as a reader sees them: no heading or list marks, links as their
    /// words, no empty lines.
    static func readable(_ body: String) -> [String] {
        var lines: [String] = []
        for raw in body.split(separator: "\n") where lines.count < Self.lines {
            var line = raw.trimmingCharacters(in: .whitespaces)
            line = line.replacingOccurrences(of: #"^(#{1,6}\s+|[-*+]\s+(\[[ xX]\]\s+)?|\d+[.)]\s+|>\s*)"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: #"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]"#, with: "$1", options: .regularExpression)
            line = line.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            line = line.replacingOccurrences(of: #"(\*\*|__|`)"#, with: "", options: .regularExpression)
            line = line.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty, line != "---" { lines.append(line) }
        }
        return lines
    }

    /// "6 items" under a folder's icon.
    public static func items(_ count: Int) -> String {
        count == 0 ? "Empty" : "\(count) \(count == 1 ? "item" : "items")"
    }
}

extension AreaListing {
    /// The gallery's cards, in the listing's order. `items` is how much each folder holds.
    public func cards(tree: Tree, items: [UUID: Int] = [:], now: Date, calendar: Calendar = .current) -> [GalleryCard] {
        let lookup = TodoLookup(tree)
        return rows.map { GalleryCard($0, lookup: lookup, items: items, now: now, calendar: calendar) }
    }
}

extension ListingRecord {
    /// How much the folder holds: its buds, its files and its repositories.
    public var items: Int { buds.count + files.count + repositories.count }
}
