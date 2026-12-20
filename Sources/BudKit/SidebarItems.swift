import Foundation

/// The rows of the Mac's sidebar, top to bottom: Today, the Inbox and Calendar, then the loose
/// projects, then each area with its projects under it, then the Archive. An area is an open bud
/// right under the root that is no to-do and a folder: one the vault calls a folder, one made as
/// a folder here, or one holding something. A project is an open to-do with to-dos inside, right
/// under an area or right under the root. Nothing deeper has a row, and only the Inbox carries a
/// count. `folders` is what `BudStore.madeFolders` holds, the folders made where the vault keeps
/// none; `isProject` is the store's cached test, `isProject(_:in:)` by default.
public enum SidebarItem: Hashable, Sendable {
    case today
    case inbox
    case calendar
    case project(UUID)
    case area(UUID)
    case archive

    /// The rows above the projects and the areas, in their order.
    public static let views: [SidebarItem] = [.today, .inbox, .calendar]

    /// Every row in the order the sidebar draws them, the projects of an area in `folded` left
    /// out: `SidebarSections.items(folded:)`.
    public static func items(in tree: Tree, folders: Set<UUID> = [], folded: Set<UUID> = []) -> [SidebarItem] {
        sections(in: tree, folders: folders).items(folded: folded)
    }

    /// The loose projects and each area with its projects, read in one pass over the levels.
    public static func sections(
        in tree: Tree, folders: Set<UUID> = [], isProject: ((Bud) -> Bool)? = nil
    ) -> SidebarSections {
        let isProject = isProject ?? { Self.isProject($0, in: tree) }
        let projects = { (parent: UUID) in
            tree.children(of: parent).filter { !$0.isDone && isProject($0) }.map(AreaRow.init)
        }
        let areas = Self.areas(in: tree, folders: folders)
        return SidebarSections(loose: projects(rootID), areas: areas.map { ($0, projects($0.id)) })
    }

    /// The number a row shows at its end: what is in the Inbox, `Tree.inboxWaiting`. Nil at
    /// zero and for every other row.
    public static func count(of item: SidebarItem, in tree: Tree) -> Int? {
        guard item == .inbox else { return nil }
        let count = tree.inboxWaitingCount()
        return count > 0 ? count : nil
    }

    /// The areas, in the root level's order. A closed one is in the Archive; an open note that
    /// is no folder and holds nothing is a loose note, and a to-do there a loose project.
    public static func areas(in tree: Tree, folders: Set<UUID> = []) -> [AreaRow] {
        tree.children(of: rootID).filter { isArea($0, in: tree, folders: folders) }.map(AreaRow.init)
    }

    /// The projects in no area, right under the root, in the root level's order.
    public static func looseProjects(in tree: Tree) -> [AreaRow] {
        projects(of: rootID, in: tree)
    }

    /// The open projects right under `parent`, an area or the root, in its level's order.
    public static func projects(of parent: UUID, in tree: Tree) -> [AreaRow] {
        tree.children(of: parent).filter { !$0.isDone && isProject($0, in: tree) }.map(AreaRow.init)
    }

    /// Whether `bud` is an area: right under the root, open, no to-do, and a folder the vault
    /// says is one, one made as a folder here (`folders`), or one holding something. The one
    /// rule the sidebar, `PageKind`, `AreaListing.isFolder`, the lens groups and the area picker
    /// share.
    public static func isArea(_ bud: Bud, in tree: Tree, folders: Set<UUID> = []) -> Bool {
        bud.parent == rootID && !bud.isDone && !bud.isTodo
            && (bud.folder || folders.contains(bud.id) || tree.hasChildren(bud.id))
    }

    /// Whether `bud` is a project wherever it sits: a to-do with to-dos inside, children or
    /// linked.
    public static func isProject(_ bud: Bud, in tree: Tree) -> Bool {
        bud.isTodo && !tree.todosInside(bud.id).isEmpty
    }

    /// The row a bud lives under on the sidebar, with the bud right under the root it lives
    /// under, `top`, so a caller asks no second walk: a project right under an area for itself
    /// and anything under it, else the area; a loose project for itself and anything under it.
    /// A nil row for a loose note, a closed bud at the top and anything under them; nil for the
    /// root, the Inbox and the Warehouse and anything in them. One pass over the tree for the
    /// parents, then one step per level.
    public static func row(
        for id: UUID, in tree: Tree, folders: Set<UUID> = [], isProject: ((Bud) -> Bool)? = nil
    ) -> (row: SidebarItem?, top: Bud)? {
        let isProject = isProject ?? { Self.isProject($0, in: tree) }
        let parents = Dictionary(tree.buds.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        // The bud's line up to the root: itself first, the top last.
        var line: [UUID] = []
        var cursor = id
        var seen: Set<UUID> = []
        while let parent = parents[cursor], seen.insert(cursor).inserted {
            line.append(cursor)
            if parent == rootID { break }
            cursor = parent
        }
        guard let last = line.last, parents[last] == rootID, let top = tree.bud(last) else { return nil }
        if isArea(top, in: tree, folders: folders) {
            if line.count > 1, let inside = tree.bud(line[line.count - 2]), !inside.isDone, isProject(inside) {
                return (.project(inside.id), top)
            }
            return (.area(top.id), top)
        }
        if !top.isDone, isProject(top) { return (.project(top.id), top) }
        return (nil, top)
    }

    /// The bud right under the root a bud lives under: itself when it sits there, else the
    /// ancestor that does. Nil for the root, and for a bud in the Inbox or the Warehouse.
    public static func area(containing id: UUID, in tree: Tree) -> UUID? {
        let parents = Dictionary(tree.buds.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        var cursor = id
        var seen: Set<UUID> = []
        while let parent = parents[cursor], seen.insert(cursor).inserted {
            if parent == rootID { return cursor }
            cursor = parent
        }
        return nil
    }
}

/// The sidebar's rows read once: the loose projects, and each area with its open projects, in
/// their levels' order. A draw reads it once and takes both its rows and the rows each row drags
/// among from it.
public struct SidebarSections: Sendable {
    public let loose: [AreaRow]
    public let areas: [(area: AreaRow, projects: [AreaRow])]

    /// Every row in the order the sidebar draws them: the views, the loose projects, each area
    /// then its projects, and the Archive. The projects of an area in `folded` are left out, as
    /// the sidebar hides them.
    public func items(folded: Set<UUID> = []) -> [SidebarItem] {
        var rows = SidebarItem.views + loose.map { SidebarItem.project($0.id) }
        for (area, projects) in areas {
            rows.append(.area(area.id))
            if !folded.contains(area.id) { rows += projects.map { .project($0.id) } }
        }
        return rows + [.archive]
    }

    /// The projects shown under `parent`, an area or the root for the loose ones.
    public func projects(under parent: UUID) -> [UUID] {
        if parent == rootID { return loose.map(\.id) }
        return areas.first { $0.area.id == parent }?.projects.map(\.id) ?? []
    }

    /// The area a shown project sits under; nil for a loose one or one not shown.
    public func area(of project: UUID) -> UUID? {
        areas.first { $0.projects.contains { $0.id == project } }?.area.id
    }
}

/// An area's row: its emoji and its name, and nothing else.
public struct AreaRow: Hashable, Sendable {
    public let id: UUID
    /// The bud's own emoji, else the emoji the name starts with, when it starts with one. One
    /// emoji only: with its own, one the name starts with is left out of the name.
    public let emoji: String?
    public let name: String

    /// The emoji and the name as one line of text, for a label that draws both together.
    public var shown: String {
        [emoji, name].compactMap { $0 }.joined(separator: " ")
    }

    public init(_ bud: Bud) {
        id = bud.id
        if let own = bud.emoji {
            (emoji, name) = (own, Self.split(bud.text).1)
        } else {
            (emoji, name) = Self.split(bud.text)
        }
    }

    /// The title and own emoji a bud takes when its page renames it to `name`: an emoji the
    /// name starts with becomes its own, else it keeps the one it shows. Nil for an empty name or
    /// the name and emoji it already shows.
    public static func renamed(_ bud: Bud, to name: String) -> (text: String, emoji: String?)? {
        let (lead, rest) = split(name.trimmingCharacters(in: .whitespacesAndNewlines))
        let row = AreaRow(bud)
        let emoji = lead ?? row.emoji
        guard !rest.isEmpty, rest != row.name || emoji != row.emoji else { return nil }
        return (rest, emoji)
    }

    /// The title and own emoji a bud takes when its page picks `emoji` for it, nil to clear: an
    /// emoji its title starts with leaves the title either way. Nil when that changes nothing or
    /// the pick is not one emoji.
    public static func picking(_ emoji: String?, on bud: Bud) -> (text: String, emoji: String?)? {
        let emoji = emoji.flatMap { $0.isEmpty ? nil : $0 }
        guard emoji.map(BudEmoji.isOne) ?? true else { return nil }
        let text = AreaRow(bud).name
        guard text != bud.text || emoji != bud.emoji else { return nil }
        return (text, emoji)
    }

    /// A leading emoji and the rest of the text, trimmed; the whole text when it starts with none.
    static func split(_ text: String) -> (String?, String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, isEmoji(first) else { return (nil, trimmed) }
        let rest = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? (nil, trimmed) : (String(first), rest)
    }

    private static func isEmoji(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return scalar.properties.isEmojiPresentation
            || (scalar.properties.isEmoji && character.unicodeScalars.contains { $0.value == 0xFE0F })
    }
}
