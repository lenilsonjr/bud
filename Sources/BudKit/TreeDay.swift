import Foundation

/// The day page, the Inbox, Pull from and Projects, asked of the tree. Each day is a calendar day: a `when`
/// with a time falls on the day it is in, in the calendar's zone. Ties break as the core breaks
/// them: oldest created, then the title, then the path.
extension Tree {
    /// A project and what the Projects view shows beside it.
    public struct ProjectLine: Hashable, Sendable {
        public let project: Bud
        /// The root area of Everything it sits in, itself at the root; nil outside Everything.
        public let area: Bud?
        public let done: Int
        public let total: Int
        public let next: Bud?
        /// A copy a repeat landed, or a to-do a repeat was set on.
        public var repeats = false
    }

    /// Every bud a to-do list may show, with the root area it sits in: one walk of Everything,
    /// then the Inbox. A finished thread at the root is the Archive and gives no area; the
    /// Warehouse holds templates, not to-dos.
    private func listed(_ index: [UUID: [Bud]]) -> [(bud: Bud, area: Bud?)] {
        var out: [(bud: Bud, area: Bud?)] = []
        var seen: Set<UUID> = [rootID, inboxID]
        func visit(_ top: [Bud], area: (Bud) -> Bud?) {
            var stack = top.reversed().map { ($0, area($0)) }
            while let (bud, area) = stack.popLast() {
                guard seen.insert(bud.id).inserted else { continue }
                out.append((bud, area))
                stack.append(contentsOf: (index[bud.id] ?? []).reversed().map { ($0, area) })
            }
        }
        visit(index[rootID] ?? []) { $0.isDone ? nil : $0 }
        visit(index[inboxID] ?? []) { _ in nil }
        return out
    }

    /// Whether `date` falls on the calendar day of `day`.
    static func isOn(_ date: Date?, _ day: Date, _ calendar: Calendar) -> Bool {
        date.map { calendar.isDate($0, inSameDayAs: day) } ?? false
    }

    /// The core's tie break: oldest created, then the title, then the path.
    static func tie(_ a: Bud, _ b: Bud) -> Bool {
        (a.created, a.text.lowercased(), a.path) < (b.created, b.text.lowercased(), b.path)
    }

    /// Earliest `when` first.
    static func byWhen(_ a: Bud, _ b: Bud) -> Bool {
        a.when != b.when ? (a.when ?? .distantFuture) < (b.when ?? .distantFuture) : tie(a, b)
    }

    /// Soonest due, then soonest scheduled, then the tie break.
    static func byUrgency(_ a: Bud, _ b: Bud) -> Bool {
        comesFirst(a, before: b) || (!comesFirst(b, before: a) && tie(a, b))
    }

    /// What the Inbox page lists: the buds right in the Inbox that are open, newest first: every
    /// note, which has no day to go to and counts as open, and the to-dos with no `when`. A day,
    /// an area or a project, Done or the Trash takes a bud out; what sits inside one of them
    /// stays with it.
    public func inboxWaiting() -> [Bud] {
        children(of: inboxID).filter(Self.waitsInInbox).sorted(by: Self.newestFirst)
    }

    /// How many buds `inboxWaiting` lists, counted without sorting them.
    public func inboxWaitingCount() -> Int {
        children(of: inboxID).reduce(0) { $0 + (Self.waitsInInbox($1) ? 1 : 0) }
    }

    /// Whether a bud right in the Inbox stays on its page: a note always, a to-do while open
    /// with no `when`.
    static func waitsInInbox(_ bud: Bud) -> Bool {
        bud.isTodo ? bud.state == .open && bud.when == nil : true
    }

    /// Newest created first, then the core's tie break.
    static func newestFirst(_ a: Bud, _ b: Bud) -> Bool {
        a.created != b.created ? a.created > b.created : tie(a, b)
    }

    /// The to-dos, open or done, whose `when` falls on the day, and no other.
    public func day(on day: Date, calendar: Calendar = .current) -> [Bud] {
        listed(childIndex()).map(\.bud)
            .filter { $0.isTodo && Self.isOn($0.when, day, calendar) }.sorted(by: Self.byWhen)
    }

    /// The open to-dos whose `when` falls before the day, oldest first.
    public func leftFrom(on day: Date, calendar: Calendar = .current) -> [Bud] {
        let start = calendar.startOfDay(for: day)
        return listed(childIndex()).map(\.bud)
            .filter { $0.state == .open && ($0.when.map { $0 < start } ?? false) }.sorted(by: Self.byWhen)
    }

    /// The open to-dos due no later than seven days after the day, overdue included, soonest first.
    public func dueSoon(on day: Date, calendar: Calendar = .current) -> [Bud] {
        guard let end = calendar.date(byAdding: .day, value: 8, to: calendar.startOfDay(for: day)) else { return [] }
        return listed(childIndex()).map(\.bud)
            .filter { $0.state == .open && ($0.due.map { $0 < end } ?? false) }.sorted(by: Self.byUrgency)
    }

    /// Each root area with an open to-do under it, oldest first, and the one to do next there.
    public func areaNextSteps() -> [(area: Bud, next: Bud)] {
        var best: [UUID: (area: Bud, next: Bud)] = [:]
        for (bud, area) in listed(childIndex()) {
            guard let area, area.id != bud.id, bud.state == .open else { continue }
            if let held = best[area.id], !Self.byUrgency(bud, held.next) { continue }
            best[area.id] = (area, bud)
        }
        return best.values.sorted { Self.tie($0.area, $1.area) }
    }

    /// Every open to-do with to-dos inside, children or linked: its area, how many of them are
    /// done, and the one to do next among them. Those whose `when` falls on the day come first
    /// and the repeating ones last, then by urgency. `repeating` are the to-dos a repeat was set on.
    public func projects(on day: Date, calendar: Calendar = .current, repeating: Set<UUID> = []) -> [ProjectLine] {
        let index = childIndex(), titles = self.titles
        let lines: [ProjectLine] = listed(index).compactMap { bud, area in
            guard bud.state == .open else { return nil }
            // A linked to-do in the Warehouse is a template, as the core leaves it out; one in the
            // Archive is put away with its area.
            let inside = todosInside(bud.id, index: titles).filter { todo in
                let above = ancestors(of: todo.id)
                return !above.contains(warehouseID) && !above.contains(archiveID)
            }
            guard !inside.isEmpty else { return nil }
            return ProjectLine(
                project: bud, area: area, done: inside.filter(\.isDone).count, total: inside.count,
                next: inside.filter { $0.state == .open }.min(by: Self.byUrgency),
                repeats: bud.repeats || repeating.contains(bud.id)
            )
        }
        return lines.sorted { a, b in
            let (onA, onB) = (Self.isOn(a.project.when, day, calendar), Self.isOn(b.project.when, day, calendar))
            if onA != onB { return onA }
            let (repeatsA, repeatsB) = (a.repeats, b.repeats)
            return repeatsA != repeatsB ? repeatsB : Self.byUrgency(a.project, b.project)
        }
    }
}
