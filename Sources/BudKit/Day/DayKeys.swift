import Foundation

/// The keys of the sidebar's face, kept pure so they test anywhere: which row ⌘ and a number
/// open, where ⌥↑ and ⌥↓ step the sidebar, where ⌘N makes a to-do, and what a key does in a
/// list of to-dos, on an area's page and in the calendar. The views only forward the key.
public enum DayKeys {
    /// What may give a list of to-dos the keyboard: the list showing, or the ring moved from
    /// outside, onto a line (true) or off every line (false).
    public enum ListKeyCause: Equatable, Sendable {
        case appearing
        case ringed(Bool)
        /// Asked for from outside: a click on empty page room, Esc in the add line, the end of
        /// a title typed in a row.
        case asked
    }

    /// Whether a list of to-dos takes the keyboard for `cause`: on showing only when its page's
    /// list is its own, on a ring from outside always; never while `paused`, as while its page's
    /// title is typed, so a sync that rings a line cannot end the rename.
    public static func listTakesKeys(_ cause: ListKeyCause, takesKeys: Bool, paused: Bool) -> Bool {
        guard !paused else { return false }
        switch cause {
        case .appearing, .asked: return takesKeys
        case .ringed(let onALine): return onALine
        }
    }

    /// Whether a list of to-dos that shares its ring with other lists, as the To-dos view's
    /// groups do, takes the keyboard for `cause`: only the list that holds the ringed line, `ring`
    /// among its `own` lines, so the lists never fight over it. With no ring, the one that takes
    /// keys on showing takes it as it shows or is asked; with one, the list holding it does, also
    /// as it shows again.
    public static func sharedListTakesKeys(
        _ cause: ListKeyCause, ring: String?, own: [String], takesKeys: Bool, paused: Bool
    ) -> Bool {
        guard !paused else { return false }
        let mine = ring.map(own.contains) ?? false
        switch cause {
        case .appearing, .asked: return mine || (ring == nil && takesKeys)
        case .ringed(let onALine): return onALine && mine
        }
    }

    /// Whether ↑ or ↓ (`offset`) on the ringed line leaves the list: the ring is on its last
    /// line going down or its first going up, where a step would hold it. The page around the
    /// list takes the step then, on to what it shows beside the list.
    public static func stepsOut(_ ring: String?, by offset: Int, in order: [String]) -> Bool {
        guard let ring, order.contains(ring) else { return false }
        return step(ring, by: offset, in: order) == ring
    }

    /// The number ⌘ and which the first area opens: the one after the rows above the areas.
    public static var firstAreaNumber: Int { SidebarItem.views.count + 1 }

    /// The rows ⌘ and a number open, in the sidebar's order: the views and the areas, up to
    /// nine. 1 Today, 2 the Inbox, 3 Calendar, then the areas; a project has no number.
    private static func numbered(_ items: [SidebarItem]) -> [SidebarItem] {
        Array(items.filter { item in
            switch item {
            case .today, .inbox, .calendar, .area: return true
            case .project, .archive: return false
            }
        }.prefix(9))
    }

    /// The row ⌘ and a number open, its place in `items` counted from 1. Nil past the last
    /// area, and past 9.
    public static func row(number: Int, in items: [SidebarItem]) -> SidebarItem? {
        let rows = numbered(items)
        return rows.indices.contains(number - 1) ? rows[number - 1] : nil
    }

    /// The number ⌘ takes to open `item`, as `row(number:in:)` reads it back. Nil for the
    /// Archive and an area past ⌘9.
    public static func number(of item: SidebarItem, in items: [SidebarItem]) -> Int? {
        numbered(items).firstIndex(of: item).map { $0 + 1 }
    }

    /// The row a view command opens: Today, the Inbox, Calendar, or the first area.
    /// Nil for any other command, and for the first area when there is none.
    public static func row(for command: Command.ID, in items: [SidebarItem]) -> SidebarItem? {
        switch command {
        case .today: return .today
        case .inbox: return .inbox
        case .dayCalendar: return .calendar
        case .firstArea: return items.first { if case .area = $0 { return true } else { return false } }
        default: return nil
        }
    }

    /// The keys of the first `count` areas: the first area's key, then the digits after it with
    /// the same modifiers, up to 9. A key that is no digit stands for the first area alone.
    public static func areaKeys(first: Key, count: Int) -> [Key] {
        guard count > 0 else { return [] }
        guard case .letter(let character) = first.base, let digit = character.wholeNumberValue, (1...9).contains(digit) else {
            return [first]
        }
        return (0..<min(count, 10 - digit)).map { Key(Character(String(digit + $0)), first.modifiers) }
    }

    /// The item `by` steps from `from`: a sidebar row, a line of a list. Held at either end;
    /// from none, the first item down or the last one up.
    public static func step<Item: Equatable>(_ from: Item?, by offset: Int, in items: [Item]) -> Item? {
        guard !items.isEmpty else { return nil }
        guard let from, let index = items.firstIndex(of: from) else { return offset > 0 ? items.first : items.last }
        return items[max(0, min(items.count - 1, index + offset))]
    }

    /// The line selected once `removed` leaves the list: the one after it, else the one before.
    public static func after(removing removed: String, in ids: [String]) -> String? {
        guard let index = ids.firstIndex(of: removed) else { return nil }
        if index + 1 < ids.count { return ids[index + 1] }
        return index > 0 ? ids[index - 1] : nil
    }

    /// Where ⌘N makes a to-do: Today's add line, the Inbox page's add line, the area or folder
    /// page open (a to-do inside, its card open), the project open, or else the Inbox, through
    /// the capture sheet.
    public enum NewTarget: Equatable, Sendable {
        case today
        case inboxLine
        case area(UUID)
        case project(UUID)
        case inbox

        /// The page that makes the to-do and opens its card; nil for the add lines and the Inbox.
        public var page: UUID? {
            switch self {
            case .area(let id), .project(let id): return id
            case .today, .inboxLine, .inbox: return nil
            }
        }
    }

    /// Where ⌘N makes a to-do, from what the window shows: the project over the row first, then
    /// the row. An area shows Today's page until it has a page of its own, and a document in it
    /// has no list to add to; a project's row lists its to-dos. `listsPage` says whether `page`
    /// is the area or a folder in it.
    public static func newTarget(
        opened: SidebarItem?, project: UUID?, editingProject: Bool, page: UUID?, listsPage: Bool
    ) -> NewTarget {
        if let project { return editingProject ? .inbox : .project(project) }
        switch opened {
        case .today: return .today
        case .inbox: return .inboxLine
        case .area:
            guard let page else { return .today }
            return listsPage ? .area(page) : .inbox
        case .project(let id):
            guard let page, page != id else { return .project(id) }
            return listsPage ? .area(page) : .inbox
        case .calendar, .archive, nil: return .inbox
        }
    }

    /// What a key does in a list of to-dos or of projects.
    public enum ListAction: DayKeyAction {
        /// Selects the line `by` steps away.
        case step(Int)
        /// Opens or closes the selected line's card, or opens its project.
        case open
        /// Closes the open card.
        case close
        case check
        case trash
        /// Closes the project open over the row.
        case closeProject
        /// A new to-do first inside the ringed one.
        case addInside
        /// Moves the ringed line `by` places within its level.
        case move(Int)
        /// The ringed to-do's `when` becomes today; on a Left from line, its Today.
        case today
        /// Opens the ringed to-do's When picker.
        case when
        /// Opens the ringed to-do's Deadline picker.
        case deadline
        /// Move to… for the ringed to-do; on a Left from line, its File.
        case moveTo
        /// Makes the ringed line's title a field, in the row.
        case rename

        public var repeats: Bool {
            switch self {
            case .step, .move: return true
            default: return false
            }
        }
    }

    /// What a key does in a list of to-dos. `ringKeys` adds the keys that act on the ringed line
    /// in place, as Today's list answers them: ⇧⌘N, ⌘↑ and ⌘↓, ⌘T, ⌘S, ⇧⌘D, ⇧⌘M and ⌘E.
    public static func listAction(for key: Key, in keys: KeyLayout, ringKeys: Bool = false) -> ListAction? {
        switch key {
        case keys.key(for: .rowDown): return .step(1)
        case keys.key(for: .rowUp): return .step(-1)
        case keys.key(for: .choose): return .open
        case keys.key(for: .close): return .close
        case keys.key(for: .check): return .check
        case keys.key(for: .trash): return .trash
        case keys.key(for: .closeProject): return .closeProject
        default: break
        }
        guard ringKeys else { return nil }
        switch key {
        case keys.key(for: .addTodoInside): return .addInside
        case keys.key(for: .moveUp): return .move(-1)
        case keys.key(for: .moveDown): return .move(1)
        case keys.key(for: .planToday): return .today
        case keys.key(for: .pickWhen): return .when
        case keys.key(for: .pickDeadline): return .deadline
        case keys.key(for: .moveTo): return .moveTo
        case keys.key(for: .renameLine): return .rename
        default: return nil
        }
    }

    // MARK: The ring on Today

    /// The ring's id for a Left from line, apart from every id a list's line has.
    public static func leftFromID(_ id: UUID) -> String { "left/\(id.uuidString)" }

    /// The Left from to-do a ring is on, nil for a list's line or no ring.
    public static func leftFrom(_ ring: String?) -> UUID? {
        guard let ring, ring.hasPrefix("left/") else { return nil }
        return UUID(uuidString: String(ring.dropFirst(5)))
    }

    /// The lines ↑ and ↓ step through on Today: Left from above, then the list.
    public static func ringOrder(leftFrom: [UUID], lines: [String]) -> [String] {
        leftFrom.map(leftFromID) + lines
    }

    /// The ring once one list's lines change from `old` to `new`, as a reload or a write does:
    /// gone when that list had its line and no longer has it, else kept. Lists that share one
    /// ring each answer for their own lines only.
    public static func kept(_ ring: String?, was old: [String], now new: [String]) -> String? {
        guard let ring else { return nil }
        return old.contains(ring) && !new.contains(ring) ? nil : ring
    }

    /// What a Left from line does on a key: its Today, File and Drop. Nothing else acts on it.
    public enum LeftFromAction: Equatable, Sendable {
        case today, file, drop
    }

    public static func leftFromAction(for action: ListAction) -> LeftFromAction? {
        switch action {
        case .today: return .today
        case .moveTo: return .file
        case .trash: return .drop
        default: return nil
        }
    }

    /// Where a to-do made from the ring lands in the tree: right after a to-do, beside it, or
    /// first or last inside one.
    public enum Insertion: Equatable, Sendable {
        case after(UUID)
        case first(inside: UUID)
        case last(inside: UUID)

        /// The to-do the new one is made inside, nil when it goes beside one.
        public var holder: UUID? {
            switch self {
            case .after: return nil
            case .first(let id), .last(let id): return id
            }
        }
    }

    /// ⌘N on a ringed line: a to-do right after it, on its level. A line one level down that is
    /// only linked from the to-do above it has no place beside it there, so the new one goes
    /// last inside that to-do. `parent` is the ringed to-do's parent in the tree.
    public static func insertion(after line: TodoLine, parent: UUID?) -> Insertion {
        guard line.depth > 0, let under = line.under, parent != under else { return .after(line.bud.id) }
        return .last(inside: under)
    }

    /// Whether ⇧⌘N on a line opens the to-do as its project's page, the new one ringed there: on
    /// a list that holds no projects at its top, as an area's, a to-do at the top that had none
    /// inside leaves the list as it becomes one. Anywhere else the line unfolds in place.
    public static func insideOpensProject(depth: Int, wasProject: Bool, listOpens: Bool) -> Bool {
        listOpens && depth == 0 && !wasProject
    }

    /// ⇧⌘N on a ringed line: a to-do first inside it.
    public static func insertion(inside line: TodoLine) -> Insertion { .first(inside: line.bud.id) }

    /// The id of the line a new to-do shows as, made at `insertion` from the ringed `line`.
    public static func lineID(of new: UUID, at insertion: Insertion, from line: TodoLine) -> String {
        TodoLine.id(new, under: insertion.holder ?? line.under)
    }

    /// What ⌘N does on Today: a to-do after the ringed line while the list has the keyboard and
    /// a line of it is ringed, else the add line, as before.
    public enum NewPlace: Equatable, Sendable {
        case addLine
        case after(String)
    }

    public static func newPlace(ring: String?, listHasKeys: Bool, lines: [String]) -> NewPlace {
        guard listHasKeys, let ring, lines.contains(ring) else { return .addLine }
        return .after(ring)
    }

    /// The to-dos of the ringed line's level, in the order shown, that ⌘↑ and ⌘↓ move it
    /// through: the lines at its depth under the same to-do. Nil on a level the list sorts by
    /// itself (`sortedTop`, Today's, ordered by time and age), where a move would show nothing.
    public static func level(of ring: String, in lines: [TodoLine], sortedTop: Bool) -> [UUID]? {
        guard let line = lines.first(where: { $0.id == ring }) else { return nil }
        if line.depth == 0, sortedTop { return nil }
        return lines.filter { $0.depth == line.depth && $0.under == line.under }.map(\.bud.id)
    }

    /// What a key does on an area's page: the list steps on ↑ and ↓, the gallery on ← and →.
    public enum AreaAction: DayKeyAction {
        case step(Int)
        case open
        case up
        case trash
        case preview

        public var repeats: Bool { if case .step = self { return true } else { return false } }
    }

    /// What a key does on an area's page while a to-do of its list is ringed or not. A ringed
    /// to-do keeps the keys the list answers it with: ↑ and ↓, ↩ and ⌘↓, Space and ⌘⌫ are the
    /// list's then, never the listing's row's. ⌘↑ (up a level) and the gallery's ← and → stay
    /// the page's.
    public static func areaAction(for key: Key, gallery: Bool, ringed: Bool, in keys: KeyLayout) -> AreaAction? {
        guard let action = areaAction(for: key, gallery: gallery, in: keys) else { return nil }
        guard ringed else { return action }
        switch action {
        case .up: return action
        case .step: return gallery ? action : nil
        case .open, .trash, .preview: return nil
        }
    }

    /// Where the selection lands on ↑ or ↓ on an area's page: the to-dos come first, then the
    /// listing's rows, one selection through both. A to-do's line is ringed, a row selected.
    public enum AreaStep: Equatable, Sendable {
        /// The to-do's line `id` is ringed and the listing's row let go.
        case ring(String)
        /// The listing's row `id` is selected, nil for none, and the ring let go.
        case row(String?)
    }

    /// The step `offset` from the ringed line `ring` or the selected row `row` through the
    /// page's `todos` lines then its `rows`. From nothing, ↓ rings the first to-do and ↑ selects
    /// the last row; ↓ from the last to-do selects the first row and ↑ from the first row rings
    /// the last to-do.
    public static func areaStep(row: String?, ring: String?, by offset: Int, todos: [String], rows: [String]) -> AreaStep {
        let from = ring.flatMap { todos.contains($0) ? $0 : nil } ?? row.flatMap { rows.contains($0) ? $0 : nil }
        guard let next = step(from, by: offset, in: todos + rows) else { return .row(nil) }
        return todos.contains(next) ? .ring(next) : .row(next)
    }

    public static func areaAction(for key: Key, gallery: Bool, in keys: KeyLayout) -> AreaAction? {
        switch key {
        case keys.key(for: gallery ? .nextCard : .rowDown): return .step(1)
        case keys.key(for: gallery ? .previousCard : .rowUp): return .step(-1)
        case keys.key(for: .choose), keys.key(for: .openBelow): return .open
        case keys.key(for: .upALevel): return .up
        case keys.key(for: .trash): return .trash
        case keys.key(for: .preview): return .preview
        default: return nil
        }
    }

    /// What a key does in the calendar: a step back or forward through the range, or today.
    public enum CalendarAction: DayKeyAction {
        case shift(Int)
        case today

        public var repeats: Bool { self != .today }
    }

    /// The sidebar's own key: ⌥↓ and ⌥↑ step its rows. Never while a text field has the
    /// keyboard, where they move the insertion point.
    public static func sidebarStep(for key: Key, in keys: KeyLayout) -> Int? {
        switch key {
        case keys.key(for: .nextSidebarRow): return 1
        case keys.key(for: .previousSidebarRow): return -1
        default: return nil
        }
    }

    /// What a key does on the day page: a step to the day before or after, or back to today.
    public enum DayPageAction: DayKeyAction {
        case step(Int)
        case today

        public var repeats: Bool { self != .today }
    }

    /// The day page's keys, ← → and T by default. Never while a text field has the keyboard,
    /// where they move the insertion point or type a letter.
    public static func dayPageAction(for key: Key, typing: Bool, in keys: KeyLayout) -> DayPageAction? {
        guard !typing else { return nil }
        switch key {
        case keys.key(for: .previousDay): return .step(-1)
        case keys.key(for: .nextDay): return .step(1)
        case keys.key(for: .backToToday): return .today
        default: return nil
        }
    }

    public static func calendarAction(for key: Key, in keys: KeyLayout) -> CalendarAction? {
        switch key {
        case keys.key(for: .previousRange): return .shift(-1)
        case keys.key(for: .nextRange): return .shift(1)
        case keys.key(for: .calendarToday): return .today
        default: return nil
        }
    }
}

/// What a key does on the day face. A held key repeats a step and nothing else: an open, a
/// check or a trash happens once per press.
public protocol DayKeyAction: Equatable, Sendable {
    var repeats: Bool { get }
}
