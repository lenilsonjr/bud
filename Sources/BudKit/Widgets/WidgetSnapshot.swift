import Foundation

/// What the widgets show, written by the app into the folder it shares with them: Today's list
/// and tomorrow's, so the day turns over at midnight without the app, how many are left from
/// earlier days, and the Inbox. Made from the tree by `make`, a pure read.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    /// One row of a list as a widget draws it.
    public struct Row: Codable, Hashable, Sendable, Identifiable {
        public var id: UUID
        public var title: String
        public var done: Bool
        /// A note draws no box, as on the Inbox page.
        public var note: Bool
        /// The to-dos inside, children or linked, and how many of them are done.
        public var inside: Int
        public var insideDone: Int

        public init(id: UUID, title: String, done: Bool, note: Bool, inside: Int = 0, insideDone: Int = 0) {
            self.id = id
            self.title = title
            self.done = done
            self.note = note
            self.inside = inside
            self.insideDone = insideDone
        }

        /// "2 of 5" after the title, as the list draws it; nil with nothing inside.
        public var progress: String? { Rail.progress(done: insideDone, total: inside) }

        /// Whether it counts toward a list's number: an open to-do.
        var counts: Bool { !note && !done }
    }

    /// Midnight of the day the snapshot was made for.
    public var day: Date
    public var today: [Row]
    /// The day after's list, shown once midnight has passed and the app has not written again.
    public var tomorrow: [Row]
    /// How many open to-dos are left from earlier days.
    public var leftFrom: Int
    /// The Inbox's first rows, as many as the largest widget draws.
    public var inbox: [Row]
    /// How many rows the Inbox lists in all.
    public var inboxCount: Int

    public init(day: Date, today: [Row] = [], tomorrow: [Row] = [], leftFrom: Int = 0, inbox: [Row] = [], inboxCount: Int = 0) {
        self.day = day
        self.today = today
        self.tomorrow = tomorrow
        self.leftFrom = leftFrom
        self.inbox = inbox
        self.inboxCount = inboxCount
    }

    /// The most Inbox rows kept: the large widget's ten.
    public static let inboxRows = 10

    /// The file the app writes and the widgets read, in the shared folder.
    public static let fileName = "widgets.json"

    /// What a widget shows with no file to read: empty lists, on the day it is drawn.
    public static func empty(on now: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        WidgetSnapshot(day: calendar.startOfDay(for: now))
    }

    /// The snapshot of `tree` on the day `now` falls on.
    public static func make(from tree: Tree, on now: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        let lookup = TodoLookup(tree)
        func rows(_ buds: [Bud]) -> [Row] {
            buds.map { bud in
                let progress = lookup.progress(of: bud.id)
                return Row(
                    id: bud.id, title: AreaRow(bud).shown, done: bud.isDone, note: !bud.isTodo,
                    inside: progress.total, insideDone: progress.done)
            }
        }
        let plan = DayPlan(tree, now: now, calendar: calendar)
        let next = DayPlan.step(now, by: 1, calendar: calendar)
        let waiting = tree.inboxWaiting()
        return WidgetSnapshot(
            day: plan.day,
            today: rows(plan.list),
            tomorrow: rows(tree.day(on: next, calendar: calendar)),
            leftFrom: plan.leftFrom.count,
            inbox: rows(Array(waiting.prefix(inboxRows))),
            inboxCount: waiting.count)
    }

    /// Today as the widget reads it at `date`: the day's own list on the day it was made, the
    /// day after's once midnight has passed, with what was left open moved to Left from, and
    /// nothing on any later day, which the snapshot cannot know.
    public func page(at date: Date, calendar: Calendar = .current) -> Page {
        let shown = calendar.startOfDay(for: date)
        if shown <= day { return Page(rows: today, leftFrom: leftFrom) }
        let open = today.filter(\.counts).count
        if shown == DayPlan.step(day, by: 1, calendar: calendar) {
            return Page(rows: tomorrow, leftFrom: leftFrom + open)
        }
        return Page(rows: [], leftFrom: leftFrom + open + tomorrow.filter(\.counts).count)
    }

    /// One day of the Today widget.
    public struct Page: Hashable, Sendable {
        public var rows: [Row]
        public var leftFrom: Int
        /// The open to-dos on the day: the widget's number.
        public var count: Int { rows.filter(\.counts).count }
    }

    /// The Inbox's number: the open to-dos and the notes it lists, less the to-dos checked since.
    public var inboxOpen: Int { inboxCount - inbox.filter { !$0.note && $0.done }.count }

    /// The snapshot with the rows of `checked` drawn done, as a check from a widget shows at once,
    /// before the app has taken it. A note or a row not there is left as it is.
    public func checking(_ checked: Set<UUID>) -> WidgetSnapshot {
        guard !checked.isEmpty else { return self }
        func mark(_ rows: [Row]) -> [Row] {
            rows.map { row in
                var row = row
                if !row.note, checked.contains(row.id) { row.done = true }
                return row
            }
        }
        var next = self
        next.today = mark(today)
        next.tomorrow = mark(tomorrow)
        next.inbox = mark(inbox)
        return next
    }

    /// The moment a timeline turns to the next day: the midnight after `date`.
    public static func nextMidnight(after date: Date, calendar: Calendar = .current) -> Date {
        DayPlan.step(date, by: 1, calendar: calendar)
    }

    // MARK: The file

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// The snapshot in `data`, or nil when there is none or it cannot be read.
    public static func decoded(_ data: Data?) -> WidgetSnapshot? {
        guard let data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// Writes the snapshot into `folder`, whole or not at all.
    public func write(to folder: URL) throws {
        try encoded().write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// The snapshot kept in `folder`, or nil when it is missing or unreadable.
    public static func read(from folder: URL) -> WidgetSnapshot? {
        decoded(try? Data(contentsOf: folder.appendingPathComponent(fileName)))
    }
}
