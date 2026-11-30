import Foundation

/// The listing's two views.
public enum AreaView: String, CaseIterable, Hashable, Sendable {
    case list, gallery

    var label: String { self == .list ? "List" : "Gallery" }
    var icon: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}

/// The view each folder was last shown in, kept in `UserDefaults` under the folder's path in the
/// vault. A folder never chosen, or a value this version does not know, shows as a list.
public struct ListingViews {
    static let prefix = "bud.listing.view."

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The view the folder at `path` shows in.
    public func view(at path: String) -> AreaView {
        guard let raw = defaults.object(forKey: Self.prefix + path) as? String else { return .list }
        return AreaView(rawValue: raw) ?? .list
    }

    /// Remembers `view` for the folder at `path`. A list is the default, so it is kept as no value.
    public func set(_ view: AreaView, at path: String) {
        if view == .list {
            defaults.removeObject(forKey: Self.prefix + path)
        } else {
            defaults.set(view.rawValue, forKey: Self.prefix + path)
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

    /// The card for `row`, its buds read from `tree`.
    public init(_ row: ListingRow, tree: Tree, now: Date, calendar: Calendar = .current) {
        self.row = row
        let date = row.modified.map { AreaListing.modified($0, now: now, calendar: calendar) }
        func joined(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: " · ") }
        let bud: UUID? = if case .bud(let id) = row.target { id } else { nil }
        switch row.kind {
        case .folder:
            preview = .folder(items: bud.map { tree.children(of: $0).filter { !$0.isDone }.count } ?? 0)
            caption = row.count ?? date ?? ""
        case .project:
            let progress = bud.map { TodoLookup(tree).progress(of: $0) } ?? ProgressRecord(done: 0, total: 0)
            let todos = bud.map { tree.children(of: $0).filter(\.isTodo) } ?? []
            preview = .todos(todos.prefix(Self.todos).map { GalleryTodo(text: AreaRow($0).name, done: $0.isDone) })
            caption = joined(row.kindText, "\(progress.done) of \(progress.total)")
        case .document:
            let body = bud.flatMap { tree.bud($0)?.body } ?? ""
            let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .drop { $0.isEmpty }
            preview = lines.isEmpty ? .icon : .lines(Array(lines.prefix(Self.lines)))
            caption = joined(row.kindText, date)
        case .file:
            if case .path(let path) = row.target { preview = .thumbnail(path) } else { preview = .icon }
            caption = joined(row.kindText, date)
        case .repository:
            preview = .icon
            caption = row.kindText
        }
    }

    /// "6 items" under a folder's icon.
    public static func items(_ count: Int) -> String {
        count == 0 ? "Empty" : "\(count) \(count == 1 ? "item" : "items")"
    }
}

extension AreaListing {
    /// The gallery's cards, in the listing's order.
    public func cards(tree: Tree, now: Date, calendar: Calendar = .current) -> [GalleryCard] {
        rows.map { GalleryCard($0, tree: tree, now: now, calendar: calendar) }
    }
}
