import Foundation

/// Where a dragged bud can land on the day face. Calendar takes nothing, so it has no case: a
/// drag over it shows no highlight.
public enum BudDropTarget: Hashable, Sendable {
    /// The Today row, Today's list and the day page around it. It plans a to-do, never an area,
    /// a project or a note.
    case today
    /// An area row on the sidebar, a folder row or card, a crumb, or the open area's page.
    case into(UUID)
    /// The Archive row.
    case archive
    /// A column of a project's board: Open, or Done.
    case board(project: UUID, done: Bool)
}

/// What a drop does to the bud that lands.
public enum BudDropAction: Hashable, Sendable {
    /// Its `when` becomes today; it stays where it lives.
    case planToday
    /// A block of today's calendar back in the list: its time comes off, its day stays.
    case unschedule
    /// It moves under the place, its branch with it.
    case move(under: UUID)
    /// A to-do closes, and what is open inside with it, and moves to the top level, so it shows
    /// as a finished chapter. An area moves into the Archive place with everything inside it.
    case archive
    case close
    case reopen
}

/// What each target does with the bud dropped on it, told from the tree alone, so every view
/// that takes a drop forwards the id here and the store writes what comes back. Nil means the
/// target turns the bud down and nothing changes.
public enum BudDrag {
    /// Whether the bud menu offers Today: only where a drop on Today would plan the to-do. A
    /// block of today's calendar comes back to the list by a drag alone.
    public static func offersToday(_ id: UUID, in tree: Tree, today: Date, calendar: Calendar) -> Bool {
        action(for: id, on: .today, in: tree, today: today, calendar: calendar) == .planToday
    }

    /// Whether `bud` is an area, or may become one: open, right under the root, no to-do. A
    /// to-do there is a loose project, which a drop moves into an area.
    public static func isArea(_ bud: Bud) -> Bool {
        bud.parent == rootID && !bud.isDone && !bud.isTodo
    }

    public static func action(for id: UUID, on target: BudDropTarget, in tree: Tree, today: Date, calendar: Calendar) -> BudDropAction? {
        guard let bud = tree.bud(id) else { return nil }
        switch target {
        case .today:
            guard bud.isTodo, !bud.isDone, bud.parent != rootID, tree.todosInside(id).isEmpty else { return nil }
            if let when = bud.when, calendar.isDate(when, inSameDayAs: today) {
                // A block on the hours, a length at midnight included, comes back to the list.
                return CalendarDays.isTimed(when, calendar: calendar) || bud.length != nil ? .unschedule : nil
            }
            return .planToday
        case .into(let place):
            // An area stays at the top: it moves among the others, never inside a place.
            guard !isArea(bud), place != id, bud.parent != place, tree.bud(place) != nil,
                  !tree.ancestors(of: place).contains(id) else { return nil }
            return .move(under: place)
        case .archive:
            // Nothing in the Archive place files again: it is there already.
            guard !tree.isInArchive(id) else { return nil }
            if isArea(bud) { return .archive }
            guard bud.isTodo, !(bud.isDone && bud.parent == rootID) else { return nil }
            return .archive
        case .board(let project, let done):
            guard bud.isTodo, tree.ancestors(of: id).contains(project) else { return nil }
            if done { return bud.isDone ? nil : .close }
            return bud.isDone ? .reopen : nil
        }
    }
}

/// What lands on an area's page: a bud dragged by its id, or a file or folder from outside by
/// its address. The page takes both through one drop, so neither hides the other.
public enum PageDropItem: Hashable, Sendable {
    case bud(UUID)
    case file(URL)

    /// Reads one dragged string: a bud's id, or a file's address; nil for anything else.
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: trimmed) {
            self = .bud(id)
        } else if let url = URL(string: trimmed), url.isFileURL {
            self = .file(url)
        } else {
            return nil
        }
    }

    /// The ids and the file addresses among `items`, each in its order.
    public static func split(_ items: [PageDropItem]) -> (buds: [UUID], files: [URL]) {
        var buds: [UUID] = [], files: [URL] = []
        for item in items {
            switch item {
            case .bud(let id): buds.append(id)
            case .file(let url): files.append(url)
            }
        }
        return (buds, files)
    }
}
