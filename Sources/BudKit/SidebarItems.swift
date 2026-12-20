import Foundation

/// The rows of the Mac's sidebar, top to bottom: Today, the Inbox and Calendar, then the loose
/// projects, then each area with its projects under it, then the Archive. An area is an open bud
/// right under the root that is no to-do and holds something, or one made as an area this
/// session; a project is an open to-do with to-dos inside, or one made as a project this
/// session, right under an area or right under the root. Nothing deeper has a row, and only the
/// Inbox carries a count.
public enum SidebarItem: Hashable, Sendable {
    case today
    case inbox
    case calendar
    case project(UUID)
    case area(UUID)
    case archive

    /// The rows above the projects and the areas, in their order.
    public static let views: [SidebarItem] = [.today, .inbox, .calendar]

    /// Every row in the order the sidebar draws them: the views, the loose projects in the root
    /// level's order, each area then its projects in the area level's order, and the Archive.
    /// `made` holds the buds made as areas or projects this session, which show before they
    /// hold anything; the projects of an area in `folded` are left out, as the sidebar hides
    /// them.
    public static func items(in tree: Tree, made: Set<UUID> = [], folded: Set<UUID> = []) -> [SidebarItem] {
        var rows = views + looseProjects(in: tree, made: made).map { SidebarItem.project($0.id) }
        for area in areas(in: tree, made: made) {
            rows.append(.area(area.id))
            if !folded.contains(area.id) { rows += projects(of: area.id, in: tree, made: made).map { .project($0.id) } }
        }
        return rows + [.archive]
    }

    /// The number a row shows at its end: what is in the Inbox, `Tree.inboxWaiting`. Nil at
    /// zero and for every other row.
    public static func count(of item: SidebarItem, in tree: Tree) -> Int? {
        guard item == .inbox else { return nil }
        let count = tree.inboxWaitingCount()
        return count > 0 ? count : nil
    }

    /// The areas, in the root level's order. A closed one is in the Archive; an open note with
    /// nothing inside is a loose note, and a to-do there a loose project.
    public static func areas(in tree: Tree, made: Set<UUID> = []) -> [AreaRow] {
        tree.children(of: rootID).filter { isArea($0, in: tree, made: made) }.map(AreaRow.init)
    }

    /// The projects in no area, right under the root, in the root level's order.
    public static func looseProjects(in tree: Tree, made: Set<UUID> = []) -> [AreaRow] {
        projects(of: rootID, in: tree, made: made)
    }

    /// The open projects right under `parent`, an area or the root, in its level's order.
    public static func projects(of parent: UUID, in tree: Tree, made: Set<UUID> = []) -> [AreaRow] {
        tree.children(of: parent).filter { !$0.isDone && isProject($0, in: tree, made: made) }.map(AreaRow.init)
    }

    /// Whether `bud` is an area: right under the root, open, no to-do, and a folder, holding
    /// something, or made as an area this session.
    public static func isArea(_ bud: Bud, in tree: Tree, made: Set<UUID> = []) -> Bool {
        bud.parent == rootID && !bud.isDone && !bud.isTodo
            && (bud.folder || made.contains(bud.id) || tree.hasChildren(bud.id))
    }

    /// Whether `bud` is a project wherever it sits: a to-do with to-dos inside, or one made as a
    /// project this session.
    public static func isProject(_ bud: Bud, in tree: Tree, made: Set<UUID> = []) -> Bool {
        bud.isTodo && (made.contains(bud.id) || !tree.todosInside(bud.id).isEmpty)
    }

    /// The row a bud belongs to on the sidebar: the area for anything under an area, the
    /// project for itself and anything under a loose project. Nil for the root, the Inbox, the
    /// Warehouse, a loose note and a closed bud at the top, and for anything under them. One
    /// pass over the tree for the parents, then one step per level.
    public static func row(for id: UUID, in tree: Tree, made: Set<UUID> = []) -> SidebarItem? {
        guard let top = area(containing: id, in: tree), let bud = tree.bud(top) else { return nil }
        if isArea(bud, in: tree, made: made) { return .area(top) }
        if !bud.isDone, isProject(bud, in: tree, made: made) { return .project(top) }
        return nil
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
