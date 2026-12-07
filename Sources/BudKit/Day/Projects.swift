import Foundation

extension Bud {
    /// Stamped by a trigger: its `from` key starts with `tpl/`.
    var repeats: Bool { from?.hasPrefix("tpl/") ?? false }
}

/// One group of the Projects view: the ones on the calendar today, then each area in the
/// sidebar's order, then the ones in no area, then the repeating ones.
public struct ProjectSection: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case today
        case area(UUID)
        case elsewhere
        case repeating
    }

    public var kind: Kind
    public var emoji: String?
    public var title: String
    public var lines: [Tree.ProjectLine]

    public var id: Kind { kind }

    /// An area's group wears the area's mark; the others none.
    public var mark: BudMark? {
        guard case .area = kind else { return nil }
        return BudMark.of(emoji: emoji, kind: .area)
    }

    /// `lines` as the tree's `projects(on:)` gives them, in their order within each group. A
    /// project on the day stays with the day even when it repeats.
    public static func sections(
        _ lines: [Tree.ProjectLine], in tree: Tree, on day: Date, calendar: Calendar = .current
    ) -> [ProjectSection] {
        var today: [Tree.ProjectLine] = [], repeating: [Tree.ProjectLine] = [], elsewhere: [Tree.ProjectLine] = []
        var byArea: [UUID: [Tree.ProjectLine]] = [:]
        for line in lines {
            if Tree.isOn(line.project.when, day, calendar) {
                today.append(line)
            } else if line.repeats {
                repeating.append(line)
            } else if let area = line.area {
                byArea[area.id, default: []].append(line)
            } else {
                elsewhere.append(line)
            }
        }
        var out: [ProjectSection] = []
        if !today.isEmpty { out.append(ProjectSection(kind: .today, title: "On the calendar today", lines: today)) }
        for area in SidebarItem.areas(in: tree) {
            guard let held = byArea[area.id] else { continue }
            out.append(ProjectSection(kind: .area(area.id), emoji: area.emoji, title: area.name, lines: held))
        }
        if !elsewhere.isEmpty { out.append(ProjectSection(kind: .elsewhere, title: "In no area", lines: elsewhere)) }
        if !repeating.isEmpty { out.append(ProjectSection(kind: .repeating, title: "Repeating", lines: repeating)) }
        return out
    }

    /// "8 open, 2 repeating", or "8 open" with none repeating.
    public static func summary(_ lines: [Tree.ProjectLine]) -> String {
        let repeating = lines.filter(\.repeats).count
        let open = "\(lines.count - repeating) open"
        return repeating == 0 ? open : "\(open), \(repeating) repeating"
    }
}

/// What one row of the Projects view draws.
public struct ProjectRowParts: Hashable, Sendable {
    public var id: UUID
    public var emoji: String?
    public var title: String
    /// "2 of 5", and how far along, from 0 to 1.
    public var progress: String
    public var fraction: Double
    public var repeats: Bool
    /// "Next: Draft it", or for a repeating one what lands with each copy.
    public var next: String?
    /// "today 14:00, 1h" on the day, "due 5 Dec" with a deadline, "next 6 Dec" for a repeating
    /// one with a `when`.
    public var trail: String?
    public var tone: DeadlineText.Tone

    public init(_ line: Tree.ProjectLine, now: Date, calendar: Calendar = .current) {
        let bud = line.project, named = AreaRow(bud)
        id = bud.id
        emoji = named.emoji
        title = named.name
        progress = "\(line.done) of \(line.total)"
        fraction = line.total == 0 ? 0 : Double(line.done) / Double(line.total)
        repeats = line.repeats
        if repeats {
            next = "\(line.total) \(line.total == 1 ? "to-do" : "to-dos") inside"
        } else {
            next = line.next.map { "Next: \($0.text)" }
        }
        tone = .plain
        if Tree.isOn(bud.when, now, calendar) {
            trail = (["today"] + [TodoText.time(when: bud.when, length: bud.length, calendar: calendar)].compactMap { $0 })
                .joined(separator: " ")
            tone = .attention
        } else if let due = bud.due {
            trail = "due " + TodoText.day(due, now: now, calendar: calendar)
            tone = DeadlineText(due: due, now: now, calendar: calendar).tone
        } else if repeats, let when = bud.when {
            trail = "next " + TodoText.day(when, now: now, calendar: calendar)
        }
    }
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
