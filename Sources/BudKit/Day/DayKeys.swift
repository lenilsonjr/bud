import Foundation

/// The keys of the sidebar's face, kept pure so they test anywhere: which row ⌘ and a number
/// open, where ⌥↑ and ⌥↓ step the sidebar, where ⌘N makes a to-do, and what a key does in a
/// list of to-dos, on an area's page and in the calendar. The views only forward the key.
public enum DayKeys {
    /// The row ⌘ and a number open: 1 Today, 2 Calendar, 3 Projects, then from 4 the areas in
    /// the sidebar's order, up to 9. Nil past the last area.
    public static func row(number: Int, in items: [SidebarItem]) -> SidebarItem? {
        switch number {
        case 1: return .today
        case 2: return .calendar
        case 3: return .projects
        case 4...9:
            let areas = items.filter { if case .area = $0 { return true } else { return false } }
            let index = number - 4
            return areas.indices.contains(index) ? areas[index] : nil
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

    /// The sidebar row `by` steps from `from`, held at either end; from no row, the first row
    /// down or the last one up.
    public static func step(_ from: SidebarItem?, by offset: Int, in items: [SidebarItem]) -> SidebarItem? {
        guard !items.isEmpty else { return nil }
        guard let from, let index = items.firstIndex(of: from) else { return offset > 0 ? items.first : items.last }
        return items[max(0, min(items.count - 1, index + offset))]
    }

    /// The line `by` steps from `selected` in a list, held at either end; with none selected,
    /// the first line down or the last one up.
    public static func step(_ selected: String?, by offset: Int, in ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let selected, let index = ids.firstIndex(of: selected) else { return offset > 0 ? ids.first : ids.last }
        return ids[max(0, min(ids.count - 1, index + offset))]
    }

    /// The line selected once `removed` leaves the list: the one after it, else the one before.
    public static func after(removing removed: String, in ids: [String]) -> String? {
        guard let index = ids.firstIndex(of: removed) else { return nil }
        if index + 1 < ids.count { return ids[index + 1] }
        return index > 0 ? ids[index - 1] : nil
    }

    /// Where ⌘N makes a to-do: Today's add line, the area or folder page open (a to-do inside,
    /// its card open), the project open, or else the Inbox.
    public enum NewTarget: Equatable, Sendable {
        case today
        case area(UUID)
        case project(UUID)
        case inbox
    }

    /// Where ⌘N makes a to-do, from what the window shows: the project over the row first, then
    /// the row. An area shows Today's page until it has a page of its own, and a document in it
    /// has no list to add to. `listsPage` says whether `page` is the area or a folder in it.
    public static func newTarget(
        opened: SidebarItem?, project: UUID?, editingProject: Bool, page: UUID?, listsPage: Bool
    ) -> NewTarget {
        if let project { return editingProject ? .inbox : .project(project) }
        switch opened {
        case .today: return .today
        case .area:
            guard let page else { return .today }
            return listsPage ? .area(page) : .inbox
        case .calendar, .projects, .archive, nil: return .inbox
        }
    }

    /// What a key does in a list of to-dos or of projects.
    public enum ListAction: Equatable, Sendable {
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
    }

    public static func listAction(for key: Key, in keys: KeyLayout) -> ListAction? {
        switch key {
        case keys.key(for: .rowDown): return .step(1)
        case keys.key(for: .rowUp): return .step(-1)
        case keys.key(for: .choose): return .open
        case keys.key(for: .close): return .close
        case keys.key(for: .check): return .check
        case keys.key(for: .trash): return .trash
        case keys.key(for: .closeProject): return .closeProject
        default: return nil
        }
    }

    /// What a key does on an area's page: the list steps on ↑ and ↓, the gallery on ← and →.
    public enum AreaAction: Equatable, Sendable {
        case step(Int)
        case open
        case up
        case trash
        case preview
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
    public enum CalendarAction: Equatable, Sendable {
        case shift(Int)
        case today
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
