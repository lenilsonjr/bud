import Foundation

/// One of a bud's two days, by its front matter key: what a drag on the calendar moves.
public enum DateKey: String, CaseIterable, Sendable {
    /// The day the bud is scheduled for: a bar's leading edge, the arrow.
    case when
    /// The day it is due: a bar's trailing edge, the flag.
    case due

    /// The date `date` moved onto `day`, keeping its time of day: whole days are added, so a
    /// morning stays a morning across the move.
    public func moved(_ date: Date, toDay day: Date, calendar: Calendar) -> Date {
        Self.moved(date, byDays: Self.days(from: date, to: day, calendar: calendar), calendar: calendar)
    }

    /// Whole days from one date's day to another's.
    public static func days(from: Date, to: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }

    /// The date whole `days` on, keeping its time of day.
    public static func moved(_ date: Date, byDays days: Int, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    /// The symbol the day draws with: the arrow for when, the flag for due.
    public var symbol: String { self == .when ? "arrow.right" : "flag" }
}

/// A bar's end or an item in hand: which bud, which of its days, where the pointer is in the
/// grid, and the day under it, nil off the grid. A still picture sets one to show the move.
/// A bar's body in hand also has the day it was picked up on, and carries both days.
public struct CalendarDrag: Equatable, Sendable {
    public var entry: UUID
    public var key: DateKey
    public var point: CGPoint
    public var over: Date?
    /// The day a bar's body was picked up on: both days move by the days from it to `over`.
    /// Nil for an end or an item, which move one day.
    public var from: Date?

    public init(entry: UUID, key: DateKey, point: CGPoint, over: Date? = nil, from: Date? = nil) {
        self.entry = entry
        self.key = key
        self.point = point
        self.over = over
        self.from = from
    }

    /// Whole days from the day a body was picked up on to the day under the pointer. Nil for an
    /// end or an item, or off the grid.
    public func days(calendar: Calendar) -> Int? {
        guard let from, let over else { return nil }
        return DateKey.days(from: from, to: over, calendar: calendar)
    }
}

extension CalendarEntry {
    /// The entry with one of its days moved onto `day`, at midnight as the grid holds its days;
    /// the other day as it was. What the grid draws while the end is in hand.
    public func moved(_ key: DateKey, toDay day: Date, calendar: Calendar) -> CalendarEntry {
        let midnight = calendar.startOfDay(for: day)
        return CalendarEntry(
            id: id, title: title, thread: thread, tone: tone,
            when: key == .when ? midnight : when, due: key == .due ? midnight : due,
            whenAt: key == .when ? midnight : whenAt, dueAt: key == .due ? midnight : dueAt,
            isDone: isDone, isRoutine: isRoutine
        )
    }

    /// The entry with both its days moved by whole `days`, each keeping its time of day: what
    /// the grid draws while a bar's body is in hand.
    public func shifted(byDays days: Int, calendar: Calendar) -> CalendarEntry {
        func shift(_ date: Date?) -> Date? { date.map { DateKey.moved($0, byDays: days, calendar: calendar) } }
        return CalendarEntry(
            id: id, title: title, thread: thread, tone: tone, when: shift(when), due: shift(due),
            whenAt: shift(whenAt), dueAt: shift(dueAt), isDone: isDone, isRoutine: isRoutine, length: length
        )
    }
}

extension MonthGrid {
    /// The day a drag lands the bud on and which of its days that is: the day under the
    /// pointer for an end or an item; for a bar's body, its `when` (or its due, drawn from that
    /// alone) moved by the days the body was carried. Nil off the grid.
    public func landing(_ drag: CalendarDrag) -> (key: DateKey, day: Date)? {
        guard let over = drag.over else { return nil }
        guard let days = drag.days(calendar: month.calendar) else { return (drag.key, over) }
        guard let entry = entries.first(where: { $0.id == drag.entry }), let day = entry.when ?? entry.due else { return nil }
        return (entry.when != nil ? .when : .due, DateKey.moved(day, byDays: days, calendar: month.calendar))
    }
}

/// The cell under a point in a grid of `rows` by `columns` over `size`, the rows `gap` points
/// apart. Off the grid: nil, or with `clamped` the nearest cell on its edge, as a drag that
/// leaves the grid keeps to it.
func gridCell(under point: CGPoint, in size: CGSize, rows: Int, columns: Int, gap: CGFloat = 0, clamped: Bool) -> (row: Int, column: Int)? {
    guard size.width > 0, size.height > 0, rows > 0, columns > 0 else { return nil }
    if !clamped, point.x < 0 || point.y < 0 || point.x >= size.width || point.y >= size.height { return nil }
    let pitch = (size.height + gap) / CGFloat(rows)
    let column = min(columns - 1, max(0, Int((point.x / (size.width / CGFloat(columns))).rounded(.down))))
    let row = min(rows - 1, max(0, Int((point.y / pitch).rounded(.down))))
    return (row, column)
}

extension CalendarMonth {
    /// The day under a point in the grid of `size`: six rows of seven cells, each the same
    /// size. Nil outside the grid; with `clamped`, the nearest day on its edge.
    public func day(under point: CGPoint, in size: CGSize, clamped: Bool = false) -> Date? {
        guard let cell = gridCell(under: point, in: size, rows: Self.rows, columns: Self.columns, clamped: clamped),
              weeks.indices.contains(cell.row), weeks[cell.row].indices.contains(cell.column) else { return nil }
        return weeks[cell.row][cell.column].date
    }
}

extension SmallMonth {
    /// The day under a point in the month's rows of days over `size`, the rows `gap` points
    /// apart. Nil outside them; with `clamped`, the nearest day on their edge. A blank cell
    /// before the month reads as its first day with `clamped`, one after it as its last.
    public func day(under point: CGPoint, in size: CGSize, gap: CGFloat = 0, clamped: Bool = false) -> Date? {
        guard let cell = gridCell(
            under: point, in: size, rows: weeks.count, columns: weeks.first?.count ?? 7, gap: gap, clamped: clamped
        ), weeks[cell.row].indices.contains(cell.column) else { return nil }
        if let day = weeks[cell.row][cell.column] { return day.date }
        guard clamped else { return nil }
        let before = weeks[cell.row][cell.column...].contains { $0 != nil } && cell.row == weeks.firstIndex { $0.contains { $0 != nil } }
        return (before ? days.first : days.last)?.date
    }
}

extension Array where Element == CalendarEntry {
    /// The entries as they stand with the drag applied: the bud in hand has its day on the one
    /// under the pointer, or nothing moves while the pointer is off the grid.
    public func moving(_ drag: CalendarDrag?, calendar: Calendar) -> [CalendarEntry] {
        guard let drag, let over = drag.over else { return self }
        if drag.from != nil {
            let days = drag.days(calendar: calendar) ?? 0
            return map { $0.id == drag.entry ? $0.shifted(byDays: days, calendar: calendar) : $0 }
        }
        return map { $0.id == drag.entry ? $0.moved(drag.key, toDay: over, calendar: calendar) : $0 }
    }
}

/// A place in the hours a to-do is dropped on: the day, the minute it starts, how long it runs.
/// Starts snap to the quarter hour; a to-do with no length of its own takes an hour.
public struct HourSlot: Hashable, Sendable {
    /// Midnight at the start of the day, in the calendar's zone.
    public var day: Date
    /// Minutes from midnight.
    public var start: Int
    /// Minutes.
    public var length: Int

    /// What a start snaps to, and the shortest length an edge can pull a block to.
    public static let step = 15
    /// What a to-do with no length of its own takes.
    public static let defaultLength = 60

    public init(day: Date, start: Int, length: Int) {
        self.day = day
        self.start = start
        self.length = length
    }

    /// The minute the slot starts, as a `when`.
    public func when(calendar: Calendar) -> Date {
        calendar.date(byAdding: .minute, value: start, to: calendar.startOfDay(for: day)) ?? day
    }

    /// Minutes rounded to the nearest quarter hour.
    public static func snapped(_ minutes: Int) -> Int {
        Int((Double(minutes) / Double(step)).rounded()) * step
    }

    /// A to-do dropped at `minutes` into `day`: the start snapped and kept inside the day, its
    /// own length kept, or an hour when it has none.
    public static func drop(on day: Date, at minutes: Int, length: Int?, calendar: Calendar) -> HourSlot {
        let start = min(max(0, snapped(minutes)), 24 * 60 - step)
        return HourSlot(day: calendar.startOfDay(for: day), start: start, length: length ?? defaultLength)
    }

    /// A to-do dropped `fraction` of the way down hours that run from `firstHour` to `lastHour`.
    /// Nil above or below them.
    public static func drop(
        on day: Date, atFraction fraction: Double, firstHour: Int, lastHour: Int, length: Int?, calendar: Calendar
    ) -> HourSlot? {
        guard fraction >= 0, fraction <= 1 else { return nil }
        let minutes = firstHour * 60 + Int((fraction * Double((lastHour - firstHour) * 60)).rounded())
        return drop(on: day, at: minutes, length: length, calendar: calendar)
    }

    /// How many points a minute takes in hours `span` points tall that show `hours` hours.
    public static func perMinute(span: CGFloat, hours: Int) -> CGFloat {
        span / CGFloat(max(1, hours * 60))
    }

    /// A block's body dragged `minutes` down the hours and onto `day`: the start moved and
    /// snapped to the quarter, kept inside the day, the length it draws with kept.
    public static func moving(_ block: CalendarDays.Block, onto day: Date, by minutes: Int, calendar: Calendar) -> HourSlot {
        drop(on: day, at: block.start + minutes, length: block.end - block.start, calendar: calendar)
    }

    /// The due a to-do keeps when it is dropped into the slot: a due with a time on the slot's
    /// day would end the block there whatever its length, so it keeps its day and loses its
    /// time; any other due is kept as it is.
    public func due(keeping due: Date?, calendar: Calendar) -> Date? {
        guard let due, calendar.isDate(due, inSameDayAs: day), CalendarDays.isTimed(due, calendar: calendar) else { return due }
        return calendar.startOfDay(for: due)
    }

    /// The length a block's bottom edge pulled by `minutes` gives: snapped to the quarter hour,
    /// never under one.
    public static func stretched(_ length: Int, by minutes: Int) -> Int {
        max(step, snapped(length + minutes))
    }
}

extension Bud {
    /// Whether its block's bottom edge sets its length: a to-do with a time on its `when` and
    /// no due with a time that day ending the block instead.
    public func stretches(calendar: Calendar) -> Bool {
        guard isTodo, let when, CalendarDays.isTimed(when, calendar: calendar) else { return false }
        guard let due else { return true }
        return !(calendar.isDate(due, inSameDayAs: when) && CalendarDays.isTimed(due, calendar: calendar))
    }
}

extension Bud {
    /// Whether its block's body drags to another hour: a to-do with a time on its own `when`.
    /// A routine shown on its stamp has no `when` of its own and stays.
    public func movesByHour(calendar: Calendar) -> Bool {
        guard isTodo, let when else { return false }
        return CalendarDays.isTimed(when, calendar: calendar)
    }

    /// The due that ends its block: one with a time on the same day as its `when`. A block
    /// moved takes it along; any other due is a deadline and stays.
    public func blockEnd(calendar: Calendar) -> Date? {
        guard let when, let due, calendar.isDate(due, inSameDayAs: when), CalendarDays.isTimed(due, calendar: calendar) else {
            return nil
        }
        return due
    }
}

extension CalendarDays {
    /// The slot a block's body lands in, dragged by `translation` over columns `columnWidth`
    /// wide with `perMinute` points a minute down: whole columns across, kept inside the days
    /// shown, the start by the quarter hour, the length kept.
    public func slot(moving block: Block, by translation: CGSize, columnWidth: CGFloat, perMinute: CGFloat) -> HourSlot? {
        guard columnWidth > 0, perMinute > 0, !days.isEmpty else { return nil }
        let across = Int((translation.width / columnWidth).rounded())
        let column = min(days.count - 1, max(0, block.column + across))
        let minutes = Int((translation.height / perMinute).rounded())
        return HourSlot.moving(block, onto: days[column].date, by: minutes, calendar: calendar)
    }

    /// The slot under a point in the hours: `x` past the labels' column across `width`, `y` as
    /// a fraction of the hours drawn. Nil off the columns or outside the hours.
    public func slot(atX x: CGFloat, width: CGFloat, fraction: Double, length: Int?) -> HourSlot? {
        guard width > 0, x >= 0, x < width, !days.isEmpty else { return nil }
        let column = min(days.count - 1, Int(x / (width / CGFloat(days.count))))
        return HourSlot.drop(
            on: days[column].date, atFraction: fraction, firstHour: firstHour, lastHour: lastHour, length: length, calendar: calendar
        )
    }
}

/// What a drop on the rail makes time for: a bud with a page of its own (a project, an area, a
/// folder or a document), or a file by its path.
public enum TimeFor: Hashable, Sendable {
    case bud(UUID)
    case file(String)

    /// The word after "links to the": "project", "area", "folder", "document" or "file".
    public static func word(_ kind: PageKind?) -> String {
        switch kind {
        case .project: return "project"
        case .area: return "area"
        case .folder: return "folder"
        case .document, nil: return "document"
        }
    }
}

/// What lands on the rail's hours, read from the text a drag carries: a to-do takes the slot
/// itself; anything else with a page, or a file, gets a new to-do that makes time for it.
public enum RailDrop: Hashable, Sendable {
    /// A to-do, with its own length.
    case schedule(UUID, length: Int?)
    /// A project, an area, a folder, a document or a file, and the name the new to-do takes.
    case makeTime(TimeFor, name: String)

    /// The length the slot under the pointer takes: a to-do's own, half an hour when it has
    /// none; an hour for the to-do made for a thing.
    public var length: Int? {
        switch self {
        case .schedule(_, let length): return length ?? HourSlot.railLength
        case .makeTime: return HourSlot.defaultLength
        }
    }

    /// The name the hint gives the thing, nil for a to-do.
    public var name: String? {
        switch self {
        case .schedule: return nil
        case .makeTime(_, let name): return name
        }
    }

    /// Reads one dragged string. A bud's id: a to-do is scheduled, one holding to-dos linked
    /// from elsewhere too, as the Calendar's hours schedule it; a project (a to-do with to-dos
    /// of its own under it), an area, a folder or a document is made time for. A vault file's
    /// row, `VaultFileDrag`, or a file's address: made time for by its path, inside
    /// `vaultFolder` relative to it. Nil for a done to-do, a place with no page, a bud with no
    /// name to give, or any other text.
    public static func read(_ text: String, in tree: Tree, vaultFolder: URL?) -> RailDrop? {
        if let path = VaultFileDrag.path(from: text) {
            let name = (path as NSString).lastPathComponent
            return name.isEmpty ? nil : .makeTime(.file(path), name: name)
        }
        switch PageDropItem(text) {
        case .bud(let id)?:
            guard id != rootID, id != inboxID, id != warehouseID, let bud = tree.bud(id) else { return nil }
            if !tree.makesTime(for: bud) {
                return bud.isDone ? nil : .schedule(id, length: bud.length)
            }
            let row = AreaRow(bud)
            // A title of an emoji alone, with the emoji kept apart, leaves no name: the emoji
            // stands in.
            guard let name = [row.name, row.emoji ?? ""].first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
            return .makeTime(.bud(id), name: name)
        case .file(let url)?:
            let name = url.lastPathComponent
            guard !name.isEmpty else { return nil }
            return .makeTime(.file(LinkParser.vaultRelative(url.standardizedFileURL.path, in: vaultFolder)), name: name)
        case nil:
            return nil
        }
    }
}

/// A file row of a listing dragged by its path in the vault: a text only the rail reads, so a
/// drop on a page or a folder, which moves a file from outside into it, turns it down.
public enum VaultFileDrag {
    static let prefix = "bud-vault-file:"

    /// The text a file row drags as.
    public static func text(_ path: String) -> String { prefix + path }

    /// The path a dragged text names, nil for any other text.
    public static func path(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(prefix) else { return nil }
        let path = String(trimmed.dropFirst(prefix.count))
        return path.isEmpty ? nil : path
    }
}

extension Tree {
    /// Whether a bud dropped on the rail is made time for rather than scheduled: anything but
    /// a to-do, or a project, a to-do with to-dos of its own under it.
    public func makesTime(for bud: Bud) -> Bool {
        !bud.isTodo || children(of: bud.id).contains(where: \.isTodo)
    }

    /// What `id` opens as, read from the tree alone: a folder as `AreaListing.isFolder` reads
    /// one with no path known, a project as a to-do with to-dos inside. The store, which knows
    /// the paths, passes its own `pageKind` where it has one.
    func pageKind(_ id: UUID, index: TitleIndex) -> PageKind? {
        PageKind.of(
            id, in: self,
            isFolder: { [self] in bud($0).map { AreaListing.isFolder($0, made: false, path: nil) } ?? false },
            isProject: { [self] in bud($0)?.isTodo == true && !todosInside($0, index: index).isEmpty }
        )
    }

    /// Plants a to-do that makes time for `target`: in the Inbox, named `name`, its `when` at
    /// the slot's start and its length the slot's, its body one line linking to the thing,
    /// `[[Title]]`, or to the file, `[name](<path>)`. The link is a line of its own, not a list
    /// line, so the thing is not a to-do inside it: checking the to-do closes nothing else, and
    /// the thing stays where it is. Nil for an empty name or a bud the tree does not hold.
    @discardableResult
    public mutating func makeTime(
        for target: TimeFor, named name: String, in slot: HourSlot, id: UUID = UUID(), created: Date = Date(), calendar: Calendar
    ) -> Bud? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        if case .bud(let thing) = target, bud(thing) == nil { return nil }
        let planted = add(title, todo: true, under: inboxID, id: id, created: created)
        setWhen(id, slot.when(calendar: calendar))
        setLength(id, slot.length)
        switch target {
        case .bud(let thing):
            // Read once the to-do is in: a title it now shares is named by its path instead,
            // with `.md` after it where the path is the title alone, as an area's is.
            let names = [bud(thing).map { LinkPicker.target(for: $0, in: self) }, linkPath(of: thing) + ".md"].compactMap { $0 }
            let link = names.first { resolve($0) == thing } ?? names[0]
            setBody(id, "[[\(link)]]\n")
        case .file(let path):
            let shown = (path as NSString).lastPathComponent.replacingOccurrences(of: "]", with: "")
            setBody(id, "[\(shown)](<\(path)>)\n")
        }
        return bud(id) ?? planted
    }

    /// What the to-do `id` makes time for: a to-do whose body opens with a line holding one
    /// link alone, as `LinkParser.vaultLinks` reads it: a `[[link]]` to another bud the rail
    /// makes time for (never a plain to-do), or a Markdown link to a path, `[name](<path>)`,
    /// which is that bud when it names one the rail makes time for and the file otherwise. Nil
    /// for anything else.
    public func madeTime(for id: UUID) -> TimeFor? {
        madeTime(for: id, index: titles)
    }

    func madeTime(for id: UUID, index: TitleIndex) -> TimeFor? {
        guard let holder = bud(id), holder.isTodo, holder.body.hasPrefix("[") else { return nil }
        guard let link = LinkParser.vaultLinks(in: holder.body).first, link.line == 0, link.alone != nil else { return nil }
        if let to = resolve(link.target, in: index), to != id, let thing = bud(to), makesTime(for: thing) { return .bud(to) }
        return link.wiki ? nil : .file(link.target)
    }
}

/// The mark a to-do made for a thing wears on the rail: the thing's emoji or symbol, and the
/// line after its time, "links to the project".
public struct MadeTimeMark: Hashable, Sendable {
    /// The thing's own emoji; nil draws `symbol`.
    public let emoji: String?
    /// The symbol of the thing's kind.
    public let symbol: String
    /// "links to the project".
    public let line: String

    /// The mark of the to-do `id`, nil when it makes time for nothing. `kind` says what a bud
    /// opens as; nil reads it from the tree alone.
    public init?(_ id: UUID, in tree: Tree, kind: ((UUID) -> PageKind?)? = nil) {
        self.init(id, in: tree, index: tree.titles, kind: kind)
    }

    init?(_ id: UUID, in tree: Tree, index: TitleIndex, kind: ((UUID) -> PageKind?)? = nil) {
        guard let made = tree.madeTime(for: id, index: index) else { return nil }
        switch made {
        case .bud(let thing):
            guard let bud = tree.bud(thing) else { return nil }
            let kind = kind?(thing) ?? tree.pageKind(thing, index: index)
            emoji = AreaRow(bud).emoji
            symbol = (kind ?? .document).symbol
            line = "links to the \(TimeFor.word(kind))"
        case .file:
            emoji = nil
            symbol = "doc"
            line = "links to the file"
        }
    }
}
