import Foundation
#if canImport(Combine)
import Combine
#endif

/// What a list of to-dos reads from the tree, built once per render: the titles links resolve
/// against and each bud's parent, so no row walks the whole tree again.
public struct TodoLookup {
    public let tree: Tree
    let index: TitleIndex
    private let parents: [UUID: UUID]
    /// What a link's path is read against beyond the titles.
    let places: VaultPlaces
    /// The folders made where the vault keeps none, as `SidebarItem.isArea` takes them.
    let folders: Set<UUID>

    public init(_ tree: Tree, places: VaultPlaces = VaultPlaces(), folders: Set<UUID> = []) {
        self.tree = tree
        self.places = places
        self.folders = folders
        index = tree.titles
        parents = Dictionary(tree.buds.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
    }

    public func inside(_ id: UUID) -> [Bud] { tree.todosInside(id, index: index) }

    public func progress(of id: UUID) -> ProgressRecord { tree.progress(of: id, index: index) }

    public func note(of id: UUID) -> String? { tree.note(of: id, index: index) }

    public func vaultLink(of id: UUID) -> TodoVaultLink? { tree.vaultLink(of: id, index: index, places: places) }

    /// The area `id` lives in, from the parents read once: the bud right under the root it
    /// lives under, when that is an area as the sidebar tells one. Nil for one in a loose
    /// project or a loose note, and in the Inbox or the Warehouse.
    public func area(of id: UUID) -> AreaRow? {
        var cursor = id
        var seen: Set<UUID> = []
        while let parent = parents[cursor], seen.insert(cursor).inserted {
            if parent == rootID {
                guard let top = tree.bud(cursor), SidebarItem.isArea(top, in: tree, folders: folders) else { return nil }
                return AreaRow(top)
            }
            cursor = parent
        }
        return nil
    }
}

/// What one to-do row draws, each part nil when the to-do has no value for it.
public struct TodoRowParts: Hashable, Sendable {
    public var id: UUID
    public var title: String
    /// Whether it is a to-do: a note, as one shared in is, draws no box.
    public var todo: Bool
    public var done: Bool
    public var hasNote: Bool
    /// "2/5", the to-dos inside done out of all.
    public var count: String?
    /// The first link in its body to something in the vault; the row draws the thing's mark.
    public var vault: TodoVaultLink?
    public var link: URL?
    public var host: String?
    /// What the link is when it points at a GitHub, Linear or ClickUp item; the row shows the
    /// service's mark and the item's id in place of the host.
    public var linked: LinkedItem?
    public var tags: [String]
    /// The area it lives in, kept for the card; the row draws it only when the list mixes areas.
    public var area: AreaRow?
    public var mixesAreas: Bool
    public var time: String?
    public var deadline: DeadlineText?

    /// The area as the row draws it.
    public var shownArea: AreaRow? { mixesAreas ? area : nil }

    public init(_ bud: Bud, in lookup: TodoLookup, mixesAreas: Bool, now: Date, calendar: Calendar = .current) {
        id = bud.id
        // Its own emoji before the name, as a rename from its card keeps one the name starts with.
        title = AreaRow(bud).shown
        todo = bud.isTodo
        done = bud.isDone
        vault = lookup.vaultLink(of: bud.id)
        // A body that is only the link has no note: the link is drawn as its mark.
        hasNote = TodoText.note(lookup.note(of: bud.id), without: vault?.line) != nil
        count = TodoText.count(lookup.progress(of: bud.id))
        link = TodoText.firstURL(in: bud.body) ?? bud.from.flatMap(TodoText.firstURL)
        host = link.flatMap(TodoText.host)
        linked = link.flatMap(LinkParser.parse)
        tags = bud.allTags
        area = lookup.area(of: bud.id)
        self.mixesAreas = mixesAreas
        time = TodoText.time(when: bud.when, length: bud.length, calendar: calendar)
        deadline = bud.due.map { DeadlineText(due: $0, now: now, calendar: calendar) }
    }
}

/// One line of a list of to-dos: a to-do at depth 0, or one level down, under a to-do whose
/// count was clicked. Never deeper: a to-do one level down that holds its own stays folded.
public struct TodoLine: Hashable, Sendable, Identifiable {
    public var bud: Bud
    public var depth: Int
    /// The to-do this line sits under: the list's holder at depth 0, the unfolded one below.
    public var under: UUID?
    public var unfolded: Bool

    /// The line, not the bud: one bud shown twice is two lines.
    public var id: String { Self.id(bud.id, under: under) }

    public static func id(_ bud: UUID, under: UUID?) -> String { "\(under?.uuidString ?? "")/\(bud.uuidString)" }

    /// The lines for `ids` in order, each followed by its to-dos inside when it is unfolded and
    /// not the line open as a card, which shows them itself.
    public static func lines(
        _ ids: [UUID], under holder: UUID? = nil, in lookup: TodoLookup, unfolded: Set<String>, open: String? = nil
    ) -> [TodoLine] {
        ids.compactMap(lookup.tree.bud).flatMap { bud -> [TodoLine] in
            let key = id(bud.id, under: holder)
            let folded = !unfolded.contains(key)
            let top = TodoLine(bud: bud, depth: 0, under: holder, unfolded: !folded)
            guard !folded, open != key else { return [top] }
            return [top] + lookup.inside(bud.id).map { TodoLine(bud: $0, depth: 1, under: bud.id, unfolded: false) }
        }
    }
}

/// One icon in the row at the foot of an open to-do. A set part carries its value; an unset one
/// shows only its icon.
public struct TodoCardPart: Hashable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case when, deadline, tags, area, link, repeats

        /// The parts that give a bud a day, which a note does not show.
        static let days: Set<Kind> = [.when, .deadline, .repeats]
    }

    public var kind: Kind
    public var value: String?

    public var id: Kind { kind }

    /// When, Deadline, tags, area, link and repeat, in that order, from the row's own parts and
    /// the to-do's repeat, if it has one. A note, as one shared in is, takes no day: it shows no
    /// When, Deadline or repeat until it is made a to-do.
    public static func parts(
        for bud: Bud, row: TodoRowParts, now: Date, calendar: Calendar = .current, repeats: Trigger.Rule? = nil
    ) -> [TodoCardPart] {
        Kind.allCases.filter { bud.isTodo || !Kind.days.contains($0) }.map { kind in
            switch kind {
            case .when: return TodoCardPart(kind: kind, value: TodoText.when(bud.when, length: bud.length, now: now, calendar: calendar))
            case .deadline: return TodoCardPart(kind: kind, value: bud.due.map { TodoText.day($0, now: now, calendar: calendar) })
            case .tags: return TodoCardPart(kind: kind, value: row.tags.isEmpty ? nil : row.tags.joined(separator: " "))
            case .area: return TodoCardPart(kind: kind, value: row.area.map(\.shown))
            case .link: return TodoCardPart(kind: kind, value: row.host)
            case .repeats: return TodoCardPart(kind: kind, value: repeats.map(TodoRepeat.text))
            }
        }
    }
}

/// Which line is open in place, which to-do its card shows, and which counts are unfolded,
/// shared by every list on a page, so one card is open at a time.
public final class TodoFocus: ObservableObject {
    /// The open line's id.
    @Published public private(set) var open: String?
    /// The to-do the open card shows: the line's own, or one inside it opened from the card.
    @Published public private(set) var card: UUID?
    /// The ids of the lines whose counts are unfolded.
    @Published public private(set) var unfolded: Set<String> = []
    /// The line the keyboard is on, ringed: ↑ and ↓ move it, ↩ opens it, Space checks it.
    @Published public var selected: String?
    /// The to-do whose card is asked to open its title as a field, by Rename from the menu; the
    /// card clears it once the field shows.
    @Published public var renaming: UUID?
    /// The line whose title is a field in its row, by ⌘E or a to-do just made by a key.
    @Published public var editing: String?
    /// A to-do just made by ⌘N or ⇧⌘N whose first name is still being typed, in its row or its
    /// card. It stops being fresh as soon as that field is left by any route, or its card closes.
    @Published public private(set) var fresh: UUID?
    /// The picker a key asked the open card to show, by ⌘S or ⇧⌘D; the card clears it.
    @Published public var asking: PickerAsk?
    /// Whether the list has the keyboard, so the page draws the ring on its Left from lines too.
    @Published public var listHasKeys = false
    /// How many times the page asked the list to take the keyboard back: a click on empty
    /// room, Esc in the add line.
    @Published public private(set) var keysAsked = 0

    /// A picker asked for on a to-do's card.
    public struct PickerAsk: Equatable, Sendable {
        public var bud: UUID
        public var kind: TodoCardPart.Kind
    }

    public init() {}

    /// Moves the selection `by` lines through `lines`, as `DayKeys.step` does.
    public func step(_ offset: Int, in lines: [TodoLine]) {
        step(offset, through: lines.map(\.id))
    }

    /// Moves the selection `by` steps through the ring's whole order: Left from, then the list.
    public func step(_ offset: Int, through order: [String]) {
        selected = DayKeys.step(selected, by: offset, in: order)
    }

    /// Keeps the ring on its line as one list's lines change from `old` to `new`, and lets it
    /// go once that list loses it. A ring on another list's line, sharing this focus, stays.
    public func keep(was old: [String], now new: [String]) {
        let kept = DayKeys.kept(selected, was: old, now: new)
        if kept != selected { selected = kept }
    }

    /// What leaving a to-do's title field does to it.
    public enum Leaving: Equatable, Sendable {
        /// The name typed lands, nil for nothing to rename.
        case keep(rename: String?)
        /// A fresh to-do left with Esc and its title empty: it goes without a trace.
        case remove
        /// A fresh to-do left with Esc and a title still in it: it goes to the Trash, with Undo.
        case trash
    }

    /// The title field of `bud` is left: with the name typed (Return, a click away, the card
    /// closing, a picker taking the keyboard), or with Esc (`name` nil) and `draft` as the field
    /// held it. Only the fresh to-do's Esc takes it away; leaving clears it either way.
    public func leave(_ bud: UUID, name: String?, draft: String) -> Leaving {
        let wasFresh = fresh == bud
        if wasFresh { fresh = nil }
        if let name { return .keep(rename: name) }
        guard wasFresh else { return .keep(rename: nil) }
        return draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .remove : .trash
    }

    /// Asks the list to take the keyboard.
    public func askKeys() { keysAsked += 1 }

    /// ⌘E: rings `line` and makes its title a field in the row, its card closed.
    public func edit(_ line: TodoLine) {
        if open == line.id { close() }
        if fresh != line.bud.id { fresh = nil }
        selected = line.id
        editing = line.id
    }

    /// The field in the row is left.
    public func endEditing() {
        editing = nil
        fresh = nil
    }

    /// Whether a title field of the list's has the keyboard or is asked for, in a row or a
    /// card: the list asks for no keys then, so it cannot take them from the field.
    public var holdsField: Bool { editing != nil || renaming != nil }

    /// ⌘S or ⇧⌘D: rings `line`, opens its card and asks for the picker `kind`.
    public func ask(_ kind: TodoCardPart.Kind, on line: TodoLine) {
        selected = line.id
        if open != line.id || card != line.bud.id { (open, card) = (line.id, line.bud.id) }
        asking = PickerAsk(bud: line.bud.id, kind: kind)
    }

    /// Rings and edits the to-do `bud` just made at `insertion` from the ringed `line`. Made
    /// inside a line at the top, the line unfolds and the new one is its first line; made inside
    /// one a level down, which never unfolds, its card opens on the new one with the title a
    /// field.
    public func made(_ bud: UUID, at insertion: DayKeys.Insertion, from line: TodoLine) {
        if insertion.holder == line.bud.id, line.depth > 0 {
            renaming = bud
            fresh = bud
            (open, card) = (line.id, bud)
            selected = line.id
            return
        }
        if insertion.holder == line.bud.id {
            if open == line.id { close() }
            unfolded.insert(line.id)
        }
        let id = DayKeys.lineID(of: bud, at: insertion, from: line)
        editing = id
        fresh = bud
        selected = id
    }

    /// The selected line among `lines`, if it is still one of them.
    public func selectedLine(in lines: [TodoLine]) -> TodoLine? {
        lines.first { $0.id == selected }
    }

    /// Moves the selection off `line` as it leaves `lines`, its to-dos inside going with it: to
    /// the next line outside it, else the one before.
    public func letGo(_ line: TodoLine, in lines: [TodoLine]) {
        if open == line.id { close() }
        let staying = lines.filter { $0.id == line.id || $0.under != line.bud.id }
        selected = DayKeys.after(removing: line.id, in: staying.map(\.id))
    }

    /// Rings `line`, a to-do just made elsewhere that shows here at the top, with its title a
    /// field, as one made by ⌘N is: Esc on it while its name is empty takes it away again.
    public func editMade(_ line: TodoLine) {
        if open == line.id { close() }
        fresh = line.bud.id
        selected = line.id
        editing = line.id
    }

    /// Rings and opens the card of a to-do just made at the top level of the list.
    public func openNew(_ bud: Bud) {
        let line = TodoLine(bud: bud, depth: 0, under: nil, unfolded: false)
        selected = line.id
        if open != line.id { toggleOpen(line) }
    }

    /// Opens `line` in place, closing the card open before; opening the open one closes it.
    public func toggleOpen(_ line: TodoLine) {
        if open == line.id { close() } else { (open, card) = (line.id, line.bud.id) }
    }

    /// Goes inside the open card: it shows the to-do `id` in its place.
    public func goInside(_ id: UUID) {
        guard open != nil else { return }
        card = id
    }

    public func close() {
        // A fresh to-do's card closing names it as it stands.
        if let card, fresh == card { fresh = nil }
        (open, card, renaming) = (nil, nil, nil)
    }

    /// Rename from the menu: rings `line` and opens its card, the one open before closing,
    /// with its title asked to be a field.
    public func rename(_ line: TodoLine) {
        selected = line.id
        if open != line.id || card != line.bud.id { (open, card) = (line.id, line.bud.id) }
        renaming = line.bud.id
    }

    /// Unfolds or folds the to-dos inside the line with id `line`.
    public func toggleFold(_ line: String) {
        if unfolded.contains(line) { unfolded.remove(line) } else { unfolded.insert(line) }
    }
}
