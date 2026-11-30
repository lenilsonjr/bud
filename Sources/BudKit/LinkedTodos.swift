import Foundation

/// How far a to-do is: its done to-dos out of all of them, its own children and the to-dos it
/// links to counted once each.
public struct ProgressRecord: Hashable, Sendable {
    public var done: Int
    public var total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// A to-do holds another to-do by a link on a list line of its body, `- [[Other to-do]]`, the
/// way the core reads one: the linked to-do stays where it lives, and checking the link checks it.
extension Tree {
    /// The to-dos `id` links to from the list lines of its body, in order, each once. A link to
    /// a note, to itself, or to no bud is left out.
    public func linkedTodos(of id: UUID) -> [Bud] {
        var out: [Bud] = []
        for (_, bud) in linkedLines(of: id) where !out.contains(where: { $0.id == bud.id }) {
            out.append(bud)
        }
        return out
    }

    /// Each list-line link of `id` that names a to-do, with the index of its line.
    private func linkedLines(of id: UUID) -> [(line: Int, bud: Bud)] {
        guard let holder = bud(id) else { return [] }
        let index = TitleIndex(self)
        return BudLinks.prose(holder.body).filter(Self.isListLine).flatMap { line in
            BudLinks.links(in: line.blank).compactMap { found -> (line: Int, bud: Bud)? in
                guard let to = resolve(found.link.target, in: index), to != id,
                      let target = bud(to), target.state != nil else { return nil }
                return (line.index, target)
            }
        }
    }

    private static func isListLine(_ line: BudLinks.Line) -> Bool {
        let text = String(line.blank.drop { $0 == " " || $0 == "\t" })
        return ["- ", "* ", "+ "].contains { text.hasPrefix($0) }
    }

    /// Links the to-do `target` inside the to-do `id`: a list line `- [[Title]]` at the end of
    /// its body, by the target's path when its title names more than one bud. The target stays
    /// where it is. False when either is not a to-do or they are the same bud.
    @discardableResult
    public mutating func linkTodo(_ id: UUID, to target: UUID) -> Bool {
        guard id != target, let holder = bud(id), let other = bud(target),
              holder.state != nil, other.state != nil else { return false }
        if linkedTodos(of: id).contains(where: { $0.id == target }) { return true }
        var body = holder.body
        if !body.isEmpty, !body.hasSuffix("\n") { body += "\n" }
        body += "- [[\(LinkPicker.target(for: other, in: self))]]\n"
        setBody(id, body)
        return true
    }

    /// Takes out of `id` every list line that links to `target`. The target is untouched.
    public mutating func unlinkTodo(_ id: UUID, from target: UUID) {
        let gone = Set(linkedLines(of: id).filter { $0.bud.id == target }.map(\.line))
        guard !gone.isEmpty, let holder = bud(id) else { return }
        let kept = BudLinks.lines(holder.body).enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        setBody(id, kept.joined(separator: "\n"))
    }

    /// The to-dos among the children of `id` and the to-dos it links to, done out of all, each
    /// counted once. Nothing here changes the bud's own state.
    public func progress(of id: UUID) -> ProgressRecord {
        var todos = children(of: id).filter { $0.state != nil }
        for bud in linkedTodos(of: id) where !todos.contains(where: { $0.id == bud.id }) {
            todos.append(bud)
        }
        return ProgressRecord(done: todos.filter { $0.state == .done }.count, total: todos.count)
    }
}
