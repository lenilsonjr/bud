import Foundation

extension Bud {
    /// Stamped by a trigger: its `from` key starts with `tpl/`.
    var repeats: Bool { from?.hasPrefix("tpl/") ?? false }
}

/// The two ways a project's page shows the to-dos inside it.
public enum ProjectView: String, CaseIterable, Hashable, Sendable {
    case page = "Page", board = "Board"
}

/// What a project's page draws: where it lives, its title and emoji, how far along it is, the
/// to-dos inside and its note.
public struct ProjectPageParts: Hashable, Sendable {
    public var id: UUID
    public var emoji: String?
    public var title: String
    /// The area with its emoji, the buds between, then the file's name.
    public var path: [String]
    public var done: Bool
    /// "2 of 5 done", and how far along, from 0 to 1.
    public var progress: String
    public var fraction: Double
    public var due: String?
    public var inside: [UUID]
    public var note: String?

    public init?(_ id: UUID, in lookup: TodoLookup, now: Date, calendar: Calendar = .current) {
        let tree = lookup.tree
        guard let bud = tree.bud(id) else { return nil }
        let named = AreaRow(bud)
        self.id = id
        emoji = named.emoji
        title = named.name
        let above = tree.ancestors(of: id).reversed().filter { $0 != rootID && $0 != inboxID }
        let names = above.compactMap(tree.bud).enumerated().map { index, bud -> String in
            let row = AreaRow(bud)
            return index == 0 ? row.shown : row.name
        }
        path = names + [bud.text + ".md"]
        done = bud.isDone
        let counted = lookup.progress(of: id)
        progress = "\(counted.done) of \(counted.total) done"
        fraction = counted.total == 0 ? 0 : Double(counted.done) / Double(counted.total)
        due = bud.due.map { "due " + TodoText.day($0, now: now, calendar: calendar) }
        inside = lookup.inside(id).map(\.id)
        note = lookup.note(of: id)
    }

    /// The Board of the to-dos inside: Open, then Done.
    public static func columns(_ id: UUID, in lookup: TodoLookup) -> [(title: String, done: Bool, todos: [Bud])] {
        let inside = lookup.inside(id)
        return [("Open", false, inside.filter { !$0.isDone }), ("Done", true, inside.filter(\.isDone))]
    }
}
