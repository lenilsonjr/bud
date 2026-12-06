import Foundation

/// One hit in Go anywhere: a bud, its title and the trail above it.
public struct SearchHit: Hashable, Sendable {
    public let id: UUID
    public let title: String
    /// The titles above the bud, root first: "Everything › Launch the newsletter".
    public let trail: [String]

    public init(id: UUID, title: String, trail: [String]) {
        self.id = id
        self.title = title
        self.trail = trail
    }

    public var trailText: String { trail.joined(separator: " › ") }
}

/// What the palette searches. The in-memory tree today, the core's search when the vault lands.
public protocol Searcher {
    func search(_ query: String, limit: Int) -> [SearchHit]
}

/// A case-insensitive substring search over the tree: title hits first, in reading order. An
/// empty query lists the most recently created buds, newest first, so the palette opens on
/// where you were last working.
public struct TreeSearcher: Searcher {
    public let tree: Tree

    /// How many recent buds an empty query lists.
    public static let recentCount = 8

    public init(tree: Tree) { self.tree = tree }

    public func search(_ query: String, limit: Int = 30) -> [SearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = tree.walk(under: rootID) + tree.walk(under: inboxID)
        if needle.isEmpty {
            return all.sorted { $0.created > $1.created }.prefix(Self.recentCount).map(hit)
        }
        var hits: [SearchHit] = []
        for bud in all where bud.text.lowercased().contains(needle) {
            hits.append(hit(bud))
            if hits.count == limit { break }
        }
        return hits
    }

    private func hit(_ bud: Bud) -> SearchHit {
        SearchHit(id: bud.id, title: bud.text, trail: tree.ancestors(of: bud.id).reversed().map { tree.title(of: $0) })
    }
}

/// The homes a bud can be moved to: Everything and every bud under it, except the bud itself and
/// its own branch. An empty query lists them all; otherwise a case-insensitive substring of the
/// title. The inbox is not a home.
public struct MoveTargets {
    public let tree: Tree

    public init(tree: Tree) { self.tree = tree }

    public func matching(_ query: String, for id: UUID) -> [SearchHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let excluded = Set(tree.descendants(of: id) + [id])
        let everything = SearchHit(id: rootID, title: tree.title(of: rootID), trail: [])
        let buds = tree.walk(under: rootID).filter { !excluded.contains($0.id) }.map { bud in
            SearchHit(id: bud.id, title: bud.text, trail: tree.ancestors(of: bud.id).reversed().map { tree.title(of: $0) })
        }
        return ([everything] + buds).filter { needle.isEmpty || $0.title.lowercased().contains(needle) }
    }
}

/// The places and lenses the palette lists beside the buds.
public enum Destination: String, CaseIterable, Sendable {
    case inbox = "Inbox", everything = "Everything", archive = "Archive", trash = "Trash"
    case today = "Today", todos = "To-dos", pinned = "Pinned"

    public var isPlace: Bool { self == .inbox || self == .everything || self == .archive || self == .trash }

    /// The ones that match the query by name; all of them when the query is empty.
    public static func matching(_ query: String) -> [Destination] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allCases.filter { needle.isEmpty || $0.rawValue.lowercased().contains(needle) }
    }
}

/// One row of Go anywhere with nothing typed: a place or a view, a saved view, or a page opened
/// lately, with the few words beside its name.
public struct PaletteEntry: Hashable, Sendable {
    public enum Target: Hashable, Sendable {
        case destination(Destination)
        case savedView(UUID)
        case bud(UUID)
    }

    public let target: Target
    public let title: String
    /// "5 to file", "14 open", "#waiting", "Area › Folder"; nil for none.
    public let detail: String?

    public init(target: Target, title: String, detail: String?) {
        self.target = target
        self.title = title
        self.detail = detail
    }
}

/// One group of Go anywhere with nothing typed, under its heading.
public struct PaletteSection: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case places = "Places", views = "Views", savedViews = "Saved views", recent = "Recent"
    }

    public let kind: Kind
    public let entries: [PaletteEntry]

    public var title: String { kind.rawValue }
}

/// What Go anywhere lists before anything is typed: the places, with how much the Inbox has
/// to file and the Trash holds; the views, with how many to-dos are open; the saved views, each with its chips; and the pages
/// opened lately, newest first, with the crumb above each. A group with nothing in it is left
/// out.
public enum PaletteGroups {
    /// How many recent pages the group lists.
    public static let recentShown = 5

    public static func sections(tree: Tree, views: [SavedView], recent: [UUID]) -> [PaletteSection] {
        let inbox = tree.children(of: inboxID).count
        let trash = tree.trashed.count
        let places: [PaletteEntry] = [
            PaletteEntry(target: .destination(.inbox), title: Destination.inbox.rawValue, detail: inbox == 0 ? nil : "\(inbox) to file"),
            PaletteEntry(target: .destination(.everything), title: Destination.everything.rawValue, detail: nil),
            PaletteEntry(target: .destination(.archive), title: Destination.archive.rawValue, detail: nil),
            PaletteEntry(target: .destination(.trash), title: Destination.trash.rawValue, detail: trash == 0 ? nil : "\(trash)"),
        ]
        // Open to-dos alone ask nothing of the day, so any moment counts them.
        let open = ViewQuery(ViewFilter.opening).todos(in: tree, now: Date()).count
        let lenses: [PaletteEntry] = [
            PaletteEntry(target: .destination(.today), title: Destination.today.rawValue, detail: nil),
            PaletteEntry(target: .destination(.todos), title: Destination.todos.rawValue, detail: open == 0 ? nil : "\(open) open"),
            PaletteEntry(target: .destination(.pinned), title: Destination.pinned.rawValue, detail: nil),
        ]
        let saved = views.map { PaletteEntry(target: .savedView($0.id), title: $0.name, detail: $0.summary) }
        var seen: Set<UUID> = []
        let pages = recent.filter { id in
            let above = tree.ancestors(of: id)
            guard id != rootID, tree.bud(id) != nil, !above.contains(inboxID), !above.contains(warehouseID) else { return false }
            return seen.insert(id).inserted
        }.prefix(recentShown).map { id in
            let crumb = tree.breadcrumb(of: id).joined(separator: " › ")
            return PaletteEntry(target: .bud(id), title: tree.title(of: id), detail: crumb.isEmpty ? nil : crumb)
        }
        let all: [PaletteSection] = [
            PaletteSection(kind: .places, entries: places),
            PaletteSection(kind: .views, entries: lenses),
            PaletteSection(kind: .savedViews, entries: saved),
            PaletteSection(kind: .recent, entries: Array(pages)),
        ]
        return all.filter { !$0.entries.isEmpty }
    }

    /// The pages opened lately after `id` was opened: it goes to the front, once, and the ring
    /// keeps a few.
    public static func recording(_ id: UUID, in ring: [UUID], keep: Int = 12) -> [UUID] {
        Array(([id] + ring.filter { $0 != id }).prefix(keep))
    }
}
