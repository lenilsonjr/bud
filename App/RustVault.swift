import Foundation
import BudKit

/// The vault on disk: BudKit's `Vault` over the Rust core, a folder of Markdown files with its
/// index kept apart (ADR-003). The core takes its own lock, so calls need no actor of their own.
///
/// The core's bindings are compiled into the app and share names with BudKit's types: here a bare
/// name is the core's and BudKit's carry their module.
final class RustVault: BudKit.Vault {
    let core: Vault
    /// The folder the pictures are read from, where the core found them.
    private let folder: URL

    /// Opens the vault at `paths`, making its folders when they are not there. The index is read
    /// as it was left, so the tree shows at once; `rescan` brings it up to date with the files.
    init(paths: VaultPaths) throws {
        let files = FileManager.default
        try files.createDirectory(at: paths.vaultFolder, withIntermediateDirectories: true)
        try files.createDirectory(at: paths.indexFolder, withIntermediateDirectories: true)
        let core = try openVault(vaultDir: paths.vaultFolder.path, indexPath: paths.indexFile.path)
        self.core = core
        folder = paths.vaultFolder
    }

    /// Walks the folder and brings the index up to date with the files: a file whose time did
    /// not change is not read again. It holds the core while it walks, so it runs off the main
    /// thread.
    @discardableResult
    func rescan() throws -> ScanSummary {
        try core.rescan()
    }

    var vaultFolder: URL? { folder }

    var inboxPath: String { "Inbox" }
    var warehousePath: String { "Warehouse" }
    var archivePath: String { "Archive" }

    /// A bud that is only a folder gets its file on its first edit.
    func pathAfterEdit(_ path: String) -> String { path.hasSuffix(".md") ? path : path + ".md" }

    func snapshot() async throws -> [BudKit.BudRecord] {
        try core.snapshot().map(Self.record)
    }

    func revision() async throws -> UInt64 { try core.revision() }

    func changesSince(_ rev: UInt64) async throws -> [String]? { try core.changesSince(rev: rev) }

    func bud(_ path: String) async throws -> BudKit.BudRecord? {
        try core.bud(path: path).map(Self.record)
    }

    func create(parent: String?, title: String, kind: BudKit.BudKind, source: String?, preferredPath: String?) async throws -> String {
        try core.create(parent: parent, title: title, kind: kind == .todo ? .todo : .note, source: source)
    }

    func create(
        parent: String?, title: String, kind: BudKit.BudKind, source: String?, created: Date?, preferredPath: String?
    ) async throws -> String {
        let path = try core.create(parent: parent, title: title, kind: kind == .todo ? .todo : .note, source: source)
        if let created { try core.setCreated(path: path, created: ISO8601DateFormatter().string(from: created)) }
        return path
    }

    func plant(parent: String?, title: String, kind: BudKit.BudKind, from: String, preferredPath: String?) async throws -> Planting {
        let planted = try core.plant(parent: parent, title: title, kind: kind == .todo ? .todo : .note, from: from)
        return Planting(path: planted.path, new: planted.new)
    }

    func setBody(_ path: String, _ text: String) async throws { try core.setBody(path: path, text: text) }
    func text(_ path: String) async throws -> String { try core.text(path: path) }

    func setState(_ path: String, _ state: BudKit.BudState?) async throws {
        try core.setState(path: path, state: state.map(Self.state))
    }

    func setWhen(_ path: String, _ when: Date?) async throws { try core.setWhen(path: path, when: when.map { DayText.fileDate($0) }) }
    func setDue(_ path: String, _ due: Date?) async throws { try core.setDue(path: path, due: due.map { DayText.fileDate($0) }) }
    func setPinned(_ path: String, _ pinned: Bool) async throws { try core.setPinned(path: path, pinned: pinned) }
    /// The core's own check, so the app and the files agree on what one emoji is.
    func setEmoji(_ path: String, _ emoji: String?) async throws {
        let emoji = emoji.flatMap { $0.isEmpty ? nil : $0 }
        if let emoji, !isOneEmoji(text: emoji) { throw BudKit.VaultError.refused("Not one emoji: \(emoji)") }
        try core.setEmoji(path: path, emoji: emoji)
    }

    func setLength(_ path: String, _ minutes: Int?) async throws {
        if let minutes, !(1...Int(maxLengthMinutes())).contains(minutes) {
            throw BudKit.VaultError.refused("Not a length in minutes: \(minutes)")
        }
        try core.setLength(path: path, minutes: minutes.map { UInt32($0) })
    }
    func setFromState(_ path: String, _ state: String?) async throws { try core.setFromState(path: path, state: state) }
    func setSort(_ path: String, _ sort: String?) async throws { try core.setSort(path: path, sort: sort) }
    func setClosed(_ path: String, _ closed: Date?, from area: String?) async throws {
        try core.setClosed(path: path, closed: closed.map { DayText.fileDate($0) }, from: area)
    }

    func shared(_ map: SharedMap) async throws -> [String: String] {
        let entries: [SharedEntry]
        switch map {
        case .sources: entries = try core.sources()
        case .leases: entries = try core.leases()
        case .triggers: entries = try core.triggers()
        case .layout: entries = try core.layout()
        case .board: entries = try core.board()
        case .lenses: entries = try core.lenses()
        case .views: entries = try core.views()
        }
        return Dictionary(entries.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    func setShared(_ map: SharedMap, _ key: String, _ value: String?) async throws {
        switch map {
        case .sources: try core.setSource(id: key, settings: value)
        case .leases: try core.setLease(id: key, lease: value)
        case .triggers: try core.setTrigger(id: key, trigger: value)
        case .layout: try core.setLayout(key: key, layout: value)
        case .board: try core.setBoard(key: key, columns: value)
        case .lenses: try core.setLens(id: key, lens: value)
        case .views: try core.setView(id: key, view: value)
        }
    }

    func journal(_ date: Date) async throws -> [BudKit.JournalLine] {
        try core.journal(date: BudKit.JournalLine.day(date)).map { BudKit.JournalLine(time: $0.time, text: $0.text) }
    }

    func addJournalLine(_ text: String, at moment: Date) async throws -> BudKit.JournalLine {
        guard let text = BudKit.JournalLine.clean(text) else { throw BudKit.JournalLine.empty }
        let line = try core.addJournalLine(
            date: BudKit.JournalLine.day(moment), time: BudKit.JournalLine.time(moment), text: text
        )
        return BudKit.JournalLine(time: line.time, text: line.text)
    }

    @discardableResult
    func removeJournalLine(_ line: BudKit.JournalLine, on date: Date) async throws -> Bool {
        try core.removeJournalLine(
            date: BudKit.JournalLine.day(date), line: JournalLineRecord(time: line.time, text: line.text)
        )
    }

    /// The first embed of the bud that the index resolved to a picture, read from the folder.
    func picture(of path: String) async throws -> Data? {
        guard let to = try core.firstEmbed(path: path)?.to else { return nil }
        return try Data(contentsOf: folder.appendingPathComponent(to))
    }
    /// Read from the folder by the core: a bud's file names the folder of its children.
    func listing(_ folder: String?) async throws -> BudKit.ListingRecord {
        let listing = try core.listing(folder: folder ?? "")
        return BudKit.ListingRecord(
            folders: listing.folders, buds: listing.buds,
            files: listing.files.map {
                BudKit.FileRecord(
                    path: $0.path, name: $0.name, fileExtension: $0.extension, size: $0.size,
                    modified: Date(timeIntervalSince1970: TimeInterval($0.mtime)))
            },
            repositories: listing.repositories.map {
                BudKit.RepositoryRecord(
                    path: $0.path, name: $0.name, branch: $0.branch,
                    modified: Date(timeIntervalSince1970: TimeInterval($0.mtime)))
            }
        )
    }

    func rename(_ path: String, to title: String) async throws -> String { try core.rename(path: path, newTitle: title) }
    func move(_ path: String, to parent: String?) async throws -> String { try core.moveTo(path: path, newParent: parent) }

    func reorder(_ paths: [String], under parent: String?) async throws { try core.reorder(paths: paths, under: parent) }
    func clearOrder(under parent: String?, only paths: [String]?) async throws { try core.clearOrder(under: parent, only: paths) }

    func trash(_ path: String) async throws -> String { try core.trash(path: path) }

    func restore(_ path: String) async throws -> String { try core.restore(path: path) }
    func emptyTrash() async throws { try core.emptyTrash() }
    func deleteForever(_ path: String) async throws { try core.deleteForever(path: path) }

    /// Trashes everything, empties the Trash, and plants the records again, parents first.
    /// Empties the Trash first, so trashing a bud cannot meet a name the Trash already holds.
    func reset(to records: [BudKit.BudRecord]) async throws -> [String: String] {
        try core.emptyTrash()
        for bud in try core.snapshot() where bud.parent == nil && bud.place != .trash {
            _ = try core.trash(path: bud.path)
        }
        try core.emptyTrash()
        return plant(records)
    }

    /// Writes records as new files, parents first, the Trash left out. A bud the Inbox held,
    /// whether a capture or under one, stays in the Inbox. A bud that will not plant is left out
    /// and what was under it goes to the top level, so one bad title loses one bud. Returns the
    /// path each planted bud has now, by its record's path.
    @discardableResult
    func plant(_ records: [BudKit.BudRecord]) -> [String: String] {
        var planted: [String: String] = [:]
        for record in records where record.place != .trash {
            let inInbox = record.parent == nil ? record.place == .inbox : record.parent == inboxID.uuidString
            let inWarehouse = record.parent == nil ? record.place == .warehouse : record.parent == warehouseID.uuidString
            let inArchive = record.parent == nil ? record.place == .archive : record.parent == archiveID.uuidString
            let parent = inInbox ? inboxPath : inWarehouse ? warehousePath : inArchive ? archivePath
                : record.parent.flatMap { planted[$0] }
            do {
                let path = try core.create(
                    parent: parent, title: record.title, kind: record.kind == .todo ? .todo : .note, source: record.source
                )
                planted[record.path] = path
                if let state = record.state { try core.setState(path: path, state: Self.state(state)) }
                if let when = record.when { try core.setWhen(path: path, when: DayText.fileDate(when)) }
                if let due = record.due { try core.setDue(path: path, due: DayText.fileDate(due)) }
                if record.pinned { try core.setPinned(path: path, pinned: true) }
                if let emoji = record.emoji, isOneEmoji(text: emoji) { try core.setEmoji(path: path, emoji: emoji) }
                if let length = record.length, BudLength.isValid(length) { try core.setLength(path: path, minutes: UInt32(length)) }
                if let sort = record.sort.flatMap(FolderSort.init(rawValue:)) { try core.setSort(path: path, sort: sort.rawValue) }
                if let created = record.created {
                    try core.setCreated(path: path, created: ISO8601DateFormatter().string(from: created))
                }
                if !record.body.isEmpty { try core.setBody(path: path, text: record.body) }
            } catch {
                NSLog("Bud: \(record.title) did not plant: \(error)")
            }
        }
        // A finished chapter names the area it left by path, which may plant after it.
        for record in records where record.closed != nil || record.closedFrom != nil {
            guard let path = planted[record.path] else { continue }
            let area = record.closedFrom.flatMap { planted[$0] }
            if let from = record.closedFrom, area == nil {
                NSLog("Bud: \(record.title) left an area that did not plant: \(from)")
            }
            do {
                try core.setClosed(path: path, closed: record.closed.map { DayText.fileDate($0) }, from: area)
            } catch {
                NSLog("Bud: \(record.title) did not keep its close: \(error)")
            }
        }
        return planted
    }

    func search(_ query: String, limit: Int) async throws -> [BudKit.HitRecord] {
        try core.search(query: query, limit: UInt64(max(limit, 0))).map {
            BudKit.HitRecord(path: $0.path, title: $0.title, trail: $0.trail, snippet: $0.snippet)
        }
    }

    func today(_ date: Date) async throws -> [BudKit.RowRecord] {
        try core.today(date: Self.day(date)).map(Self.row)
    }

    func day(_ date: Date) async throws -> [BudKit.RowRecord] {
        try core.day(day: Self.bounds(date)).map(Self.row)
    }

    func leftFrom(_ date: Date) async throws -> [BudKit.RowRecord] {
        try core.leftFrom(day: Self.bounds(date)).map(Self.row)
    }

    func dueSoon(_ date: Date) async throws -> [BudKit.RowRecord] {
        try core.dueSoon(day: Self.bounds(date)).map(Self.row)
    }

    func areaNextSteps() async throws -> [BudKit.AreaNextRecord] {
        try core.areaNextSteps().map {
            BudKit.AreaNextRecord(path: $0.path, title: $0.title, next: Self.row($0.next))
        }
    }

    func projects(_ date: Date) async throws -> [BudKit.ProjectRecord] {
        try core.projects(day: Self.bounds(date)).map {
            BudKit.ProjectRecord(
                row: Self.row($0.row), area: $0.area, done: Int($0.done), total: Int($0.total), next: $0.next.map(Self.row)
            )
        }
    }

    func counts(_ path: String) async throws -> BudKit.CountsRecord {
        let counts = try core.counts(path: path)
        return BudKit.CountsRecord(inside: Int(counts.inside), openTodos: Int(counts.openTodos))
    }

    func nextStep(under: String?, date: Date) async throws -> BudKit.RowRecord? {
        try core.nextStep(under: under, date: Self.day(date)).map(Self.row)
    }

    func linkedTodos(_ path: String) async throws -> [BudKit.BudRecord] {
        try core.linkedTodos(path: path).map(Self.record)
    }

    func linkTodo(_ path: String, to target: String) async throws { try core.linkTodo(path: path, target: target) }
    func unlinkTodo(_ path: String, from target: String) async throws { try core.unlinkTodo(path: path, target: target) }

    func checkLinked(_ path: String, _ target: String, _ state: BudKit.BudState) async throws {
        try core.checkLinked(path: path, target: target, state: Self.state(state))
    }

    func progress(_ path: String) async throws -> BudKit.ProgressRecord {
        let progress = try core.progress(path: path)
        return BudKit.ProgressRecord(done: Int(progress.done), total: Int(progress.total))
    }

    func addTag(_ path: String, _ tag: String) async throws { try core.addTag(path: path, tag: tag) }
    func removeTag(_ path: String, _ tag: String) async throws -> BudKit.TagEditRecord? {
        try core.removeTag(path: path, tag: tag).map { BudKit.TagEditRecord(path: $0.path, before: $0.before, after: $0.after) }
    }

    func renameTag(_ from: String, to: String) async throws -> [BudKit.TagEditRecord] {
        try core.renameTag(from: from, to: to).map { BudKit.TagEditRecord(path: $0.path, before: $0.before, after: $0.after) }
    }

    func restoreText(_ path: String, from expected: String, to text: String) async throws -> Bool {
        try core.restoreText(path: path, expected: expected, text: text)
    }

    func watch(_ onChange: @escaping @Sendable () -> Void) async throws -> BudKit.VaultWatch {
        let watch = try core.watch(listener: Listener(onChange: onChange))
        return BudKit.VaultWatch { watch.stop() }
    }

    /// Hears the core's file watcher and tells the store once per batch.
    private final class Listener: VaultListener {
        let onChange: @Sendable () -> Void
        init(onChange: @escaping @Sendable () -> Void) { self.onChange = onChange }
        func changed(paths: [String]) { onChange() }
    }

    // MARK: Records

    private static func record(_ bud: BudRecord) -> BudKit.BudRecord {
        BudKit.BudRecord(
            path: bud.path, parent: bud.parent, title: bud.title, kind: bud.kind == .todo ? .todo : .note,
            state: bud.state.map { $0 == .done ? .done : .open }, when: bud.when.flatMap(date), due: bud.due.flatMap(date),
            pinned: bud.pinned, created: bud.created.flatMap(date), source: bud.source, from: bud.from, fromState: bud.fromState, body: bud.body,
            place: place(bud.place), tags: bud.tags, emoji: bud.emoji, length: bud.length.map(Int.init),
            closed: bud.closed.flatMap(date), closedFrom: bud.closedFrom, order: bud.order.map(Int.init), sort: bud.sort,
            folder: bud.folder
        )
    }

    private static func row(_ row: RowRecord) -> BudKit.RowRecord {
        BudKit.RowRecord(bud: record(row.bud), trail: row.trail)
    }

    private static func place(_ place: BudPlace) -> BudKit.BudPlace {
        switch place {
        case .everything: return .everything
        case .inbox: return .inbox
        case .archive: return .archive
        case .warehouse: return .warehouse
        case .trash: return .trash
        case .journal: return .journal
        }
    }

    private static func state(_ state: BudKit.BudState) -> BudState {
        state == .done ? .done : .open
    }

    /// A day as a query names it, `2026-11-04`, in the device's calendar. `when` and `due` go
    /// through `DayText.fileDate`, which keeps a time of day.
    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The device's day around `date`: its date and the instants it starts and ends at.
    private static func bounds(_ date: Date) -> DayRecord {
        let start = Calendar.current.startOfDay(for: date)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return DayRecord(date: day(date), start: Int64(start.timeIntervalSince1970), end: Int64(end.timeIntervalSince1970))
    }

    /// A date from the files: a day (`2026-11-04`, midnight in the device's calendar) or a moment
    /// (`2026-10-02T11:00:00Z`).
    private static func date(_ text: String) -> Date? { DayText.date(fromFile: text) }
}

/// The core's refusals as a toast says them: a missing bud and a taken name in plain words, any
/// other with the core's own sentence, its kind left off.
extension VaultError: BudKit.VaultFailure {
    public var reason: String {
        switch self {
        case .NoSuchBud: return "it is no longer where Bud last saw it"
        case .Exists: return "a file with that name is already there"
        case .Invalid(let message), .Io(let message), .NotAFolder(let message), .Watch(let message):
            return WriteRefusal.plain(message)
        case .Sqlite: return "the index could not be written"
        }
    }

    public var unknownPath: Bool {
        if case .NoSuchBud = self { return true }
        return false
    }
}
