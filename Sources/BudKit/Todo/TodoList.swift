import Foundation
#if canImport(Combine)
import Combine
#endif

extension Tree {
    /// The to-dos inside `id`, one level down: its children that are to-dos, then the to-dos it
    /// links to, each once.
    public func todosInside(_ id: UUID) -> [Bud] {
        var todos = children(of: id).filter(\.isTodo)
        for bud in linkedTodos(of: id) where !todos.contains(where: { $0.id == bud.id }) {
            todos.append(bud)
        }
        return todos
    }
}

/// What one to-do row draws, each part nil when the to-do has no value for it.
public struct TodoRowParts: Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var done: Bool
    public var hasNote: Bool
    /// "2/5", the to-dos inside done out of all.
    public var count: String?
    public var link: URL?
    public var host: String?
    public var tags: [String]
    /// Drawn only when the list mixes areas.
    public var area: AreaRow?
    public var time: String?
    public var deadline: DeadlineText?

    public init(_ bud: Bud, in tree: Tree, mixesAreas: Bool, now: Date, calendar: Calendar = .current) {
        id = bud.id
        title = bud.text
        done = bud.isDone
        hasNote = TodoText.note(bud.body) != nil
        count = TodoText.count(tree.progress(of: bud.id))
        link = TodoText.firstURL(in: bud.body) ?? bud.from.flatMap(TodoText.firstURL)
        host = link.flatMap(TodoText.host)
        tags = bud.allTags
        area = mixesAreas ? SidebarItem.area(containing: bud.id, in: tree).flatMap(tree.bud).map(AreaRow.init) : nil
        time = TodoText.time(when: bud.when, length: bud.length, calendar: calendar)
        deadline = bud.due.map { DeadlineText(due: $0, now: now, calendar: calendar) }
    }
}

/// One line of a list of to-dos: a to-do at depth 0, or one level down, under a to-do whose
/// count was clicked. Never deeper: a to-do one level down that holds its own stays folded.
public struct TodoLine: Hashable, Sendable, Identifiable {
    public var bud: Bud
    public var depth: Int
    /// The to-do this line sits under, for one a level down.
    public var under: UUID?
    public var unfolded: Bool

    public var id: String { "\(under?.uuidString ?? "")/\(bud.id.uuidString)" }

    /// The lines for `ids` in order, each followed by its to-dos inside when it is in `unfolded`.
    public static func lines(_ ids: [UUID], in tree: Tree, unfolded: Set<UUID>) -> [TodoLine] {
        ids.compactMap(tree.bud).flatMap { bud -> [TodoLine] in
            let open = unfolded.contains(bud.id)
            let top = TodoLine(bud: bud, depth: 0, under: nil, unfolded: open)
            guard open else { return [top] }
            return [top] + tree.todosInside(bud.id).map { TodoLine(bud: $0, depth: 1, under: bud.id, unfolded: false) }
        }
    }
}

/// One icon in the row at the foot of an open to-do. A set part carries its value; an unset one
/// shows only its icon.
public struct TodoCardPart: Hashable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable { case when, deadline, tags, area, link, repeats }

    public var kind: Kind
    public var value: String?

    public var id: Kind { kind }

    /// When, Deadline, tags, area, link and repeat, in that order.
    public static func parts(for bud: Bud, in tree: Tree, now: Date, calendar: Calendar = .current) -> [TodoCardPart] {
        let link = TodoText.firstURL(in: bud.body) ?? bud.from.flatMap(TodoText.firstURL)
        let area = SidebarItem.area(containing: bud.id, in: tree).flatMap(tree.bud).map(AreaRow.init)
        let tags = bud.allTags
        return Kind.allCases.map { kind in
            switch kind {
            case .when: return TodoCardPart(kind: kind, value: TodoText.when(bud.when, length: bud.length, now: now, calendar: calendar))
            case .deadline: return TodoCardPart(kind: kind, value: bud.due.map { TodoText.day($0, now: now, calendar: calendar) })
            case .tags: return TodoCardPart(kind: kind, value: tags.isEmpty ? nil : tags.joined(separator: " "))
            case .area: return TodoCardPart(kind: kind, value: area.map { [$0.emoji, $0.name].compactMap { $0 }.joined(separator: " ") })
            case .link: return TodoCardPart(kind: kind, value: link.flatMap(TodoText.host))
            case .repeats: return TodoCardPart(kind: kind, value: nil)
            }
        }
    }
}

/// Which to-do is open in place and which counts are unfolded, shared by every list on a page,
/// so one card is open at a time.
public final class TodoFocus: ObservableObject {
    @Published public private(set) var open: UUID?
    @Published public private(set) var unfolded: Set<UUID> = []

    public init(open: UUID? = nil) { self.open = open }

    /// Opens `id` in place, closing the card open before; opening the open one closes it.
    public func toggleOpen(_ id: UUID) {
        open = open == id ? nil : id
    }

    public func close() { open = nil }

    /// Unfolds or folds the to-dos inside `id`.
    public func toggleFold(_ id: UUID) {
        if unfolded.contains(id) { unfolded.remove(id) } else { unfolded.insert(id) }
    }
}
