import Foundation

/// The rows of the Mac's sidebar, top to bottom: Today, the Inbox, Calendar and Projects, then
/// the areas, then the Archive. An area is a bud right under the root and still open; nothing
/// below the root has a row, and only the Inbox carries a count.
public enum SidebarItem: Hashable, Sendable {
    case today
    case inbox
    case calendar
    case projects
    case area(UUID)
    case archive

    /// The rows above the areas, in their order.
    public static let views: [SidebarItem] = [.today, .inbox, .calendar, .projects]

    /// Every row in the order the sidebar draws them.
    public static func items(in tree: Tree) -> [SidebarItem] {
        views + areas(in: tree).map { .area($0.id) } + [.archive]
    }

    /// The number a row shows at its end: what is in the Inbox, `Tree.inboxWaiting`. Nil at
    /// zero and for every other row.
    public static func count(of item: SidebarItem, in tree: Tree) -> Int? {
        guard item == .inbox else { return nil }
        let count = tree.inboxWaitingCount()
        return count > 0 ? count : nil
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
