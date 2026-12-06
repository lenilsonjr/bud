import Foundation

/// What a line typed in "Add a to-do" makes.
public enum TypedTodo: Equatable, Sendable {
    /// A to-do with this title, and the link it holds when it is a linked item.
    case plant(title: String, link: URL?)
    /// A known link with no title in it: the link is set and the cursor waits in the title.
    case waitForTitle(link: URL, item: LinkedItem)
}

/// A link waiting in the bar for its title, kept with what it points at so it is read once.
public struct WaitingLink: Equatable, Sendable {
    public var url: URL
    public var item: LinkedItem
}

/// A line that types a to-do: the text, and a pasted GitHub, Linear or ClickUp link with no
/// title in it, set and waiting for the title typed next. The canvas bar and the day page's
/// "Add a to-do" line both type through it.
public struct LinkLine: Equatable, Sendable {
    public var text = ""
    public private(set) var waiting: WaitingLink?

    public init() {}

    /// The waiting link's address.
    public var link: URL? { waiting?.url }

    /// Whether Return has anything to take: a line typed, or a link waiting.
    public var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// What Return plants: the title and the link it carries. A line that is only a link Bud
    /// knows, with no title in it, plants nothing yet: the link waits and the line empties for
    /// its title.
    public mutating func take() -> (title: String, link: URL?)? {
        switch InlineAdd.read(text, link: link) {
        case .plant(let title, let link)?:
            return (title, link)
        case .waitForTitle(let found, let item)?:
            waiting = WaitingLink(url: found, item: item)
            text = ""
            return nil
        case nil:
            return nil
        }
    }

    /// A to-do was planted: the line empties and the link goes with it.
    public mutating func planted() {
        text = ""
        waiting = nil
    }

    /// Lets go of a waiting link, as the link mark's clear button does.
    public mutating func dropLink() { waiting = nil }
}

/// The inline bar on the canvas: where the next line lands, which kind it is, and the way back up
/// after going down a level. Pure so it tests on its own; the canvas draws it and plants through
/// the store.
public struct InlineAdd: Equatable, Sendable {
    /// The bud the next line plants under.
    public private(set) var parent: UUID
    /// Whether the next line is a to-do; a note otherwise. A note holds no waiting link, so
    /// switching to one lets the link go.
    public var todo: Bool {
        didSet { if !todo { entry.dropLink() } }
    }
    /// The line being typed and the link waiting for its title.
    public var entry = LinkLine()
    public var text: String {
        get { entry.text }
        set { entry.text = newValue }
    }
    /// The bud planted last at this level, the one Tab goes down into.
    public private(set) var last: UUID?
    /// The parents above this level, nearest last, for going back up.
    public private(set) var trail: [UUID] = []
    /// A pasted GitHub, Linear or ClickUp link that carried no title, and what it points at: it
    /// waits for the title typed next and goes on the to-do planted with it.
    public var waiting: WaitingLink? { entry.waiting }

    /// The waiting link's address.
    public var link: URL? { entry.link }

    /// Nothing typed and no link waiting: the bar can close without losing anything.
    public var isEmpty: Bool { line == nil && waiting == nil }

    public init(under parent: UUID, todo: Bool) {
        self.parent = parent
        self.todo = todo
    }

    /// The line as it would be planted: trimmed, nil when there is nothing to plant.
    public var line: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A line was planted: the bar empties and stays on the same level for the next one.
    public mutating func planted(_ id: UUID) {
        last = id
        entry.planted()
    }

    /// What Return plants: the title and the link it carries. A to-do line that is only a link Bud
    /// knows, with no title in it, plants nothing yet: the link waits in the bar and the field
    /// empties for its title.
    public mutating func take() -> (title: String, link: URL?)? {
        // A note keeps a link as its text; only a to-do becomes a linked item.
        guard todo else { return line.map { ($0, nil) } }
        return entry.take()
    }

    /// Lets go of a waiting link, as the link mark's clear button does.
    public mutating func dropLink() { entry.dropLink() }

    /// What a line typed in "Add a to-do" makes. A line that is only a GitHub, Linear or ClickUp
    /// link makes a linked item: titled from the link when it carries a title, as a Linear link
    /// does, else waiting for one. Any other line is a title, with the link already waiting.
    public static func read(_ text: String, link pending: URL?) -> TypedTodo? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        // A list on a service is not an item: it plants as any other line.
        if let url = TodoLink.url(from: line), let item = LinkParser.parse(url), item.kind != .list {
            if let title = item.title { return .plant(title: title, link: url) }
            return .waitForTitle(link: url, item: item)
        }
        return .plant(title: line, link: pending)
    }

    /// Down a level, under the bud planted last. False when nothing has been planted here yet.
    @discardableResult
    public mutating func nest(todo: Bool) -> Bool {
        guard let last else { return false }
        trail.append(parent)
        parent = last
        self.last = nil
        self.todo = todo
        return true
    }

    /// Back up a level; the bud this level hung from becomes the one Tab goes down into again.
    @discardableResult
    public mutating func rise(todo: Bool) -> Bool {
        guard let up = trail.popLast() else { return false }
        last = parent
        parent = up
        self.todo = todo
        return true
    }

    public var canNest: Bool { last != nil }
    public var canRise: Bool { !trail.isEmpty }

    /// The card the bar sits under: the parent when the canvas shows it, else the nearest
    /// ancestor it shows. Nil when none of them is on the canvas.
    public func anchor(in layout: Layout, tree: Tree) -> UUID? {
        ([parent] + tree.ancestors(of: parent)).first { layout.cards[$0] != nil }
    }

    /// The bar's placeholder: "Add under Launch the newsletter", "Add a thread" on Everything.
    public func placeholder(in tree: Tree) -> String {
        parent == rootID ? "Add a thread" : "Add under \(tree.title(of: parent))"
    }
}

