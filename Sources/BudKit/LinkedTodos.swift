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
        guard let holder = bud(id) else { return [] }
        let found = linkedLines(in: holder.body, of: id, index: TitleIndex(self))
        return Self.once(found).compactMap { bud($0) }
    }

    private struct Found {
        var line: Int
        /// The link's characters in its line, brackets included.
        var range: Range<Int>
        var bud: Bud
    }

    /// Each list-line link in `body`, written in `id`, that names another to-do.
    private func linkedLines(in body: String, of id: UUID, index: TitleIndex) -> [Found] {
        BudLinks.prose(body).filter(Self.isListLine).flatMap { line in
            BudLinks.links(in: line.blank).compactMap { found -> Found? in
                guard let to = resolve(found.link.target, in: index), to != id,
                      let target = bud(to), target.state != nil else { return nil }
                return Found(line: line.index, range: found.range, bud: target)
            }
        }
    }

    private static func once(_ found: [Found]) -> [UUID] {
        var out: [UUID] = []
        for f in found where !out.contains(f.bud.id) { out.append(f.bud.id) }
        return out
    }

    /// A list item: `- `, `* ` or `+ ` after any spaces and tabs, as the core reads one.
    private static func isListLine(_ line: BudLinks.Line) -> Bool {
        let text = String(line.blank.drop { $0 == " " || $0 == "\t" })
        return ["- ", "* ", "+ "].contains { text.hasPrefix($0) }
    }

    /// Whether what is left of a list line is only its mark, with or without a checkbox.
    private static func bareItem(_ rest: String) -> Bool {
        let rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mark = rest.first, "-*+".contains(mark) else { return false }
        return ["", "[ ]", "[x]", "[X]"].contains(rest.dropFirst().trimmingCharacters(in: .whitespaces))
    }

    /// The run that closes the fence `body` ends inside; nil when every fence is closed.
    private static func openFence(_ body: String) -> String? {
        var fence: (Character, Int)?
        for line in BudLinks.lines(body) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            func run(_ c: Character) -> Int { trimmed.prefix { $0 == c }.count }
            if let (c, len) = fence {
                if run(c) >= len, trimmed.drop(while: { $0 == c }).allSatisfy(\.isWhitespace) { fence = nil }
                continue
            }
            if let c: Character = ["`", "~"].first(where: { run($0) >= 3 }) { fence = (c, run(c)) }
        }
        return fence.map { String(repeating: $0.0, count: $0.1) }
    }

    /// Links the to-do `target` inside the to-do `id`: a list line `- [[Title]]` at the end of
    /// its body, or `- [[Path/Title.md]]` when the title does not name it alone. The line is read
    /// back before it is written: a target no link can name is refused. A body that ends inside
    /// a code fence has it closed first. The target stays where it is. False when either is not a
    /// to-do, they are the same bud, or no link names the target.
    @discardableResult
    public mutating func linkTodo(_ id: UUID, to target: UUID) -> Bool {
        guard id != target, let holder = bud(id), let other = bud(target),
              holder.state != nil, other.state != nil else { return false }
        let index = TitleIndex(self)
        let before = Self.once(linkedLines(in: holder.body, of: id, index: index))
        if before.contains(target) { return true }
        var base = holder.body
        if !base.isEmpty, !base.hasSuffix("\n") { base += "\n" }
        if let fence = Self.openFence(base) { base += fence + "\n" }
        for name in [other.text, linkPath(of: target) + ".md"] {
            let candidate = base + "- [[\(name)]]\n"
            if Self.once(linkedLines(in: candidate, of: id, index: index)) == before + [target] {
                setBody(id, candidate)
                return true
            }
        }
        return false
    }

    /// Takes out of `id` every link to `target` on its list lines: a line that holds nothing else
    /// goes, and on a line with more in it only the link does. Line endings stay as written. The
    /// target is untouched.
    public mutating func unlinkTodo(_ id: UUID, from target: UUID) {
        guard let holder = bud(id) else { return }
        let found = linkedLines(in: holder.body, of: id, index: TitleIndex(self)).filter { $0.bud.id == target }
        guard !found.isEmpty else { return }
        // Split on "\n" alone, so a "\r" before it stays with its line.
        var lines: [String?] = holder.body.unicodeScalars
            .split(separator: "\n", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
        for (index, links) in Dictionary(grouping: found, by: \.line) {
            guard let text = lines[index] else { continue }
            var chars = Array(text)
            for link in links.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
                chars.removeSubrange(link.range)
            }
            lines[index] = Self.bareItem(String(chars)) ? nil : String(chars)
        }
        setBody(id, lines.compactMap { $0 }.joined(separator: "\n"))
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
