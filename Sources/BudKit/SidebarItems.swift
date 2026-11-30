import Foundation

/// The rows of the Mac's sidebar, top to bottom: Today, Calendar and Projects, then the areas,
/// then the Archive. An area is a bud right under the root and still open; nothing below the
/// root has a row, and no row carries a count.
public enum SidebarItem: Hashable, Sendable {
    case today
    case calendar
    case projects
    case area(UUID)
    case archive

    /// Every row in the order the sidebar draws them.
    public static func items(in tree: Tree) -> [SidebarItem] {
        [.today, .calendar, .projects] + areas(in: tree).map { .area($0.id) } + [.archive]
    }

    /// The areas: the open buds right under the root, in their order. A closed one is in the
    /// Archive.
    public static func areas(in tree: Tree) -> [AreaRow] {
        tree.children(of: rootID).filter { !$0.isDone }.map(AreaRow.init)
    }

    /// The area a bud lives in: itself when it sits right under the root, else the ancestor that
    /// does. Nil for the root, and for a bud in the Inbox or the Warehouse. One pass over the
    /// tree for the parents, then one step per level.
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

    public init(_ bud: Bud) {
        id = bud.id
        if let own = bud.emoji {
            (emoji, name) = (own, Self.split(bud.text).1)
        } else {
            (emoji, name) = Self.split(bud.text)
        }
    }

    /// The text a bud takes when its page renames it to `name`: an emoji the old text starts
    /// with, when the bud has none of its own, stays in front. Nil for an empty name or the name
    /// it already shows.
    public static func text(of bud: Bud, named name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let row = AreaRow(bud)
        guard !name.isEmpty, name != row.name else { return nil }
        if bud.emoji == nil, let lead = row.emoji { return "\(lead) \(name)" }
        return name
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
