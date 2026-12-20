import Foundation

/// Whether a bud is a note or a to-do, as the vault's record says.
public enum BudKind: String, Codable, Sendable {
    case note, todo
}

/// Where a bud lives: Everything's tree, the Inbox, the Archive (a finished thread) or the Trash.
/// The journal's days are in a place of their own and never come back as buds.
public enum BudPlace: String, Codable, Sendable {
    case everything, inbox, archive, warehouse, trash, journal
}

/// One bud as a vault has it, flat. It mirrors the record the Rust bindings export, with dates
/// kept as `Date` so a round trip through the in-memory tree loses nothing.
public struct BudRecord: Codable, Hashable, Sendable {
    /// Where the bud is in the vault. The memory vault uses the bud's id.
    public var path: String
    /// The path of the bud above; nil for a top-level bud.
    public var parent: String?
    public var title: String
    public var kind: BudKind
    public var state: BudState?
    public var when: Date?
    public var due: Date?
    public var pinned: Bool
    public var created: Date?
    public var source: String?
    /// The source item a planted bud came from, as in `mail:M1234`.
    public var from: String?
    /// How a planted bud stands with its source, as in `moved 2026-11-05T21:00:00Z`.
    public var fromState: String?
    public var body: String
    public var place: BudPlace
    /// The tags in the bud's own list: its frontmatter `tags`, not the `#tags` in its body.
    public var tags: [String]
    /// One emoji shown before its name, as in `🚀`: its frontmatter `emoji`.
    public var emoji: String?
    /// How long it takes, in minutes: its frontmatter `length`.
    public var length: Int?
    /// The day it was closed into the Archive: its frontmatter `closed`.
    public var closed: Date?
    /// The path of the area it left for the Archive: its frontmatter `closed-from`.
    public var closedFrom: String?
    /// Where it stands among its siblings, numbered from 1 per level. Nil sorts it by name after
    /// the numbered ones. Kept in the vault's tree document, never in the file.
    public var order: Int?
    /// How a folder sorts what it holds: `name`, `newest`, `oldest` or `manual`. Nil when it
    /// never chose. Kept in the vault's tree document, never in the file.
    public var sort: String?
    /// A folder: no file of its own, or a file the app made for it, which the vault's tree
    /// document keeps a folder. Never a file the person made.
    public var folder: Bool

    public init(
        path: String, parent: String? = nil, title: String, kind: BudKind = .note, state: BudState? = nil,
        when: Date? = nil, due: Date? = nil, pinned: Bool = false, created: Date? = nil, source: String? = nil,
        from: String? = nil, fromState: String? = nil, body: String = "", place: BudPlace = .everything, tags: [String] = [],
        emoji: String? = nil, length: Int? = nil, closed: Date? = nil, closedFrom: String? = nil, order: Int? = nil,
        sort: String? = nil, folder: Bool = false
    ) {
        self.folder = folder
        self.sort = sort
        self.order = order
        self.closed = closed
        self.closedFrom = closedFrom
        self.emoji = emoji
        self.length = length
        self.from = from
        self.fromState = fromState
        self.path = path
        self.parent = parent
        self.title = title
        self.kind = kind
        self.state = state
        self.when = when
        self.due = due
        self.pinned = pinned
        self.created = created
        self.source = source
        self.body = body
        self.place = place
        self.tags = tags
    }
}

/// Where a planted item went, and whether planting made that bud or found the one it made before.
public struct Planting: Hashable, Sendable {
    public var path: String
    public var new: Bool

    public init(path: String, new: Bool) {
        self.path = path
        self.new = new
    }
}

/// A bud with the titles above it, root first.
public struct RowRecord: Hashable, Sendable {
    public var bud: BudRecord
    public var trail: [String]

    public init(bud: BudRecord, trail: [String]) {
        self.bud = bud
        self.trail = trail
    }
}

/// A root area of Everything and the open to-do to do next in it.
public struct AreaNextRecord: Hashable, Sendable {
    public var path: String
    public var title: String
    public var next: RowRecord

    public init(path: String, title: String, next: RowRecord) {
        self.path = path
        self.title = title
        self.next = next
    }
}

/// An open to-do that has to-dos inside: the root area it sits in (itself at the root, nil
/// outside Everything), how many of the to-dos inside are done and the one to do next.
public struct ProjectRecord: Hashable, Sendable {
    public var row: RowRecord
    public var area: String?
    public var done: Int
    public var total: Int
    public var next: RowRecord?

    public init(row: RowRecord, area: String?, done: Int, total: Int, next: RowRecord?) {
        self.row = row
        self.area = area
        self.done = done
        self.total = total
        self.next = next
    }
}

/// A search result.
public struct HitRecord: Hashable, Sendable {
    public var path: String
    public var title: String
    public var trail: [String]
    public var snippet: String

    public init(path: String, title: String, trail: [String], snippet: String) {
        self.path = path
        self.title = title
        self.trail = trail
        self.snippet = snippet
    }
}

/// What is under a bud: every descendant, and the open to-dos among them.
public struct CountsRecord: Hashable, Sendable {
    public var inside: Int
    public var openTodos: Int

    public init(inside: Int, openTodos: Int) {
        self.inside = inside
        self.openTodos = openTodos
    }
}

/// A file that is not Markdown, as a folder listing has it. It stays on the device that has it:
/// other devices do not get it by sync.
public struct FileRecord: Hashable, Sendable {
    public var path: String
    public var name: String
    /// The extension in lower case, without the dot; empty when the name has none.
    public var fileExtension: String
    public var size: UInt64
    public var modified: Date

    public init(path: String, name: String, fileExtension: String, size: UInt64, modified: Date) {
        self.path = path
        self.name = name
        self.fileExtension = fileExtension
        self.size = size
        self.modified = modified
    }
}

/// A folder that holds `.git`: one row with its branch, never opened as buds and never synced.
public struct RepositoryRecord: Hashable, Sendable {
    public var path: String
    public var name: String
    /// The branch it is on, or the short commit of a detached one; nil when it cannot be read.
    public var branch: String?
    public var modified: Date

    public init(path: String, name: String, branch: String?, modified: Date) {
        self.path = path
        self.name = name
        self.branch = branch
        self.modified = modified
    }
}

/// What one folder holds: its sub-folders and its buds by path, its files that are not Markdown
/// and its repositories.
public struct ListingRecord: Hashable, Sendable {
    public var folders: [String]
    public var buds: [String]
    public var files: [FileRecord]
    public var repositories: [RepositoryRecord]

    public init(folders: [String] = [], buds: [String] = [], files: [FileRecord] = [], repositories: [RepositoryRecord] = []) {
        self.folders = folders
        self.buds = buds
        self.files = files
        self.repositories = repositories
    }
}

public enum VaultError: Error, Equatable, Sendable {
    /// No bud at that path.
    case notFound(String)
    /// The vault refuses the change, such as a move under the bud's own branch.
    case refused(String)
}

/// What `watch` hands back; cancelling stops the callbacks.
public final class VaultWatch: @unchecked Sendable {
    private let stop: @Sendable () -> Void

    public init(stop: @escaping @Sendable () -> Void) { self.stop = stop }

    public func cancel() { stop() }
}

/// Where BudKit reads and writes buds. The app plugs in a vault; a view never touches a file.
/// Paths name buds; a vault that renames or moves a bud returns the new path.
public protocol Vault: Sendable {
    /// The path the Inbox goes by, as a parent.
    var inboxPath: String { get }
    /// Where templates are kept: the parent path of a bud at the top of the Warehouse.
    var warehousePath: String { get }
    /// Where archived areas are kept: the parent path of a bud at the top of the Archive.
    var archivePath: String { get }
    /// The path a bud has after its body or a property is written: a vault on disk gives a bud
    /// that is only a folder a file of its own then.
    func pathAfterEdit(_ path: String) -> String

    /// Every bud, parents before children, siblings in their order, the Trash's buds last.
    func snapshot() async throws -> [BudRecord]
    /// The newest revision of the vault's change log; 0 while nothing changed.
    func revision() async throws -> UInt64
    /// The paths whose bud was made, changed or removed after revision `rev`, each once. Nil when
    /// the log no longer reaches back to `rev`: the caller takes a whole snapshot then.
    func changesSince(_ rev: UInt64) async throws -> [String]?
    /// The bud at `path` with its body, as the snapshot would have it; nil when none is there.
    func bud(_ path: String) async throws -> BudRecord?
    /// `records` in the order `snapshot` would hand them back, so a snapshot patched with the
    /// buds that changed reads as a fresh one.
    func ordered(_ records: [BudRecord]) async throws -> [BudRecord]

    /// Returns the new bud's path. A nil parent is the top level. `preferredPath` is the path the
    /// caller would like the bud to have; a vault that names its own buds may ignore it.
    func create(parent: String?, title: String, kind: BudKind, source: String?, preferredPath: String?) async throws -> String
    /// As `create`, with the moment the bud was first made when that was elsewhere and earlier,
    /// as a line said on the watch; nil is now.
    func create(parent: String?, title: String, kind: BudKind, source: String?, created: Date?, preferredPath: String?) async throws -> String
    /// Plants a source item under `parent` (nil is the top level) as a bud carrying `from`, or
    /// finds the bud it was planted as before, outside the Trash. `preferredPath` is as in `create`.
    func plant(parent: String?, title: String, kind: BudKind, from: String, preferredPath: String?) async throws -> Planting
    func setBody(_ path: String, _ text: String) async throws
    /// The bud's file as the vault holds it, front matter and body: what the Source panel shows.
    /// A bud that is only a folder has no file yet, and no text.
    func text(_ path: String) async throws -> String
    /// A nil state makes the bud a note.
    func setState(_ path: String, _ state: BudState?) async throws
    func setWhen(_ path: String, _ when: Date?) async throws
    func setDue(_ path: String, _ due: Date?) async throws
    /// How a planted bud stands with its source; nil clears it.
    func setFromState(_ path: String, _ state: String?) async throws
    func setPinned(_ path: String, _ pinned: Bool) async throws
    /// One emoji shown before the bud's name; nil or an empty text clears it. A text that is not
    /// one emoji (`BudEmoji.isOne`) is refused and the old one kept.
    func setEmoji(_ path: String, _ emoji: String?) async throws
    /// How long the bud takes, in minutes; nil clears it. A length `BudLength.isValid` refuses is
    /// refused and the old one kept.
    func setLength(_ path: String, _ minutes: Int?) async throws
    /// The day a finished chapter was closed into the Archive and the path of the area it left;
    /// nil clears each.
    func setClosed(_ path: String, _ closed: Date?, from area: String?) async throws
    /// Returns the new path.
    func rename(_ path: String, to title: String) async throws -> String
    /// Gives the bud and its branch a new parent, last among its children; nil is the top level.
    /// Returns the new path.
    func move(_ path: String, to parent: String?) async throws -> String
    /// Puts a parent's children in the order of `paths`, numbering them from 1; nil is the top
    /// level. A vault on disk keeps the order in its tree document and writes no file. A path
    /// that is gone, or not a child of the parent, is skipped.
    func reorder(_ paths: [String], under parent: String?) async throws
    /// Takes the numbers off a parent's children, so they sort by name: every child, or only the
    /// ones `paths` names. Nil is the top level.
    func clearOrder(under parent: String?, only paths: [String]?) async throws
    /// How a folder sorts what it holds: `name`, `newest`, `oldest` or `manual`; nil removes the
    /// choice. Any other word is refused. Kept beside the files: none is written.
    func setSort(_ path: String, _ sort: String?) async throws
    /// Returns the path in the Trash.
    @discardableResult
    func trash(_ path: String) async throws -> String
    /// Returns the restored path.
    func restore(_ path: String) async throws -> String
    func emptyTrash() async throws
    func deleteForever(_ path: String) async throws
    /// Replaces everything, the Trash included, with these records: a fresh start, empty or seeded.
    /// Returns the path each record's bud has now, by the record's path.
    @discardableResult
    func reset(to records: [BudRecord]) async throws -> [String: String]

    func search(_ query: String, limit: Int) async throws -> [HitRecord]
    /// The open to-dos due on or before the day, and the buds scheduled for it.
    func today(_ date: Date) async throws -> [RowRecord]
    /// The to-dos, open or done, whose `when` falls on the day, and no other: nothing rolls forward.
    func day(_ date: Date) async throws -> [RowRecord]
    /// Left from: the open to-dos whose `when` falls before the day, oldest first.
    func leftFrom(_ date: Date) async throws -> [RowRecord]
    /// Due soon: the open to-dos due no later than seven days after the day, overdue included.
    func dueSoon(_ date: Date) async throws -> [RowRecord]
    /// Each root area with an open to-do under it, oldest first, and the one to do next there.
    /// A finished thread at the root is the Archive, not an area.
    func areaNextSteps() async throws -> [AreaNextRecord]
    /// Every open to-do that has to-dos inside, the ones planned for the day first.
    func projects(_ date: Date) async throws -> [ProjectRecord]
    func counts(_ path: String) async throws -> CountsRecord
    /// The open to-do to do next under a bud, or anywhere when `under` is nil.
    func nextStep(under: String?, date: Date) async throws -> RowRecord?
    /// The to-dos the to-do at `path` links to from the list lines of its body, each once, with
    /// their state.
    func linkedTodos(_ path: String) async throws -> [BudRecord]
    /// Links the to-do at `target` inside the to-do at `path`, as a list line in its body. The
    /// target stays where it is.
    func linkTodo(_ path: String, to target: String) async throws
    /// Takes the links to `target` out of the to-do at `path`.
    func unlinkTodo(_ path: String, from target: String) async throws
    /// Checks or unchecks a link: the state is set on the to-do it points to, nothing is copied.
    func checkLinked(_ path: String, _ target: String, _ state: BudState) async throws
    /// Done to-dos out of the children and the linked to-dos of the bud at `path`.
    func progress(_ path: String) async throws -> ProgressRecord
    /// Adds a tag to a bud's own list. A bud that carries it already, in its list or as a `#tag`
    /// in its body, stays as it is.
    func addTag(_ path: String, _ tag: String) async throws
    /// Takes a tag out of a bud's own list. A `#tag` in its body stays: that is the bud's text.
    /// Returns the text it rewrote, for undo.
    func removeTag(_ path: String, _ tag: String) async throws -> TagEditRecord?
    /// Renames a tag in every bud outside the Trash, lists and bodies alike, with the tags nested
    /// under it; renaming onto a tag in use merges the two. Returns each bud it changed.
    func renameTag(_ from: String, to: String) async throws -> [TagEditRecord]
    /// Puts back the text a tag change handed over as `before`, while the bud still holds the
    /// change's `after`: an edit made since is never undone. Returns whether it wrote.
    func restoreText(_ path: String, from expected: String, to text: String) async throws -> Bool

    /// Calls back once per batch of changes made outside the app.
    func watch(_ onChange: @escaping @Sendable () -> Void) async throws -> VaultWatch

    /// Text the vault keeps beside the buds and syncs with them, by key: `sources` holds each
    /// connected source's settings (never a token), `leases` which device keeps an account's
    /// planted buds live, `layout` how the panels around a page are arranged, `board` which tag
    /// columns a bud's board shows, under the bud's id, `lenses` the lenses the person named
    /// and kept, under each lens's id, `views` the views saved from the To-dos view, under each
    /// view's id.
    func shared(_ map: SharedMap) async throws -> [String: String]
    /// Nil removes the key.
    func setShared(_ map: SharedMap, _ key: String, _ value: String?) async throws

    /// The first picture the bud at `path` embeds, as the file holds it: what its board card
    /// shows. Nil when it embeds none, or the vault keeps no pictures.
    func picture(of path: String) async throws -> Data?
    /// The journal lines of the day `date` falls on, earliest first.
    func journal(_ date: Date) async throws -> [JournalLine]
    /// Writes `text` into the journal of the day `moment` falls on, with its local time. Line
    /// breaks become spaces; empty text is refused. Returns the line as saved.
    func addJournalLine(_ text: String, at moment: Date) async throws -> JournalLine
    /// Takes `line` out of the journal of the day `date` falls on, so it can become a to-do or
    /// move into an area. Returns whether it was there.
    @discardableResult
    func removeJournalLine(_ line: JournalLine, on date: Date) async throws -> Bool

    /// What a folder holds; nil is the top level, and a bud's path names the folder of its
    /// children. Empty for a vault that keeps no folders.
    func listing(_ folder: String?) async throws -> ListingRecord
    /// The folder of files the vault reads, where files dropped onto a listing are moved and
    /// opened from; nil for a vault with no folder.
    var vaultFolder: URL? { get }
}

/// The maps a vault keeps beside the buds.
public enum SharedMap: String, Sendable {
    case sources, leases, triggers, layout, board, lenses, views
}

extension Vault {
    /// A vault that keeps no change log is always at revision 0 and never says what changed, so
    /// a reload over it takes the whole snapshot.
    public func revision() async throws -> UInt64 { 0 }
    /// A vault that keeps no moment of its own makes the bud now.
    public func create(
        parent: String?, title: String, kind: BudKind, source: String?, created: Date?, preferredPath: String?
    ) async throws -> String {
        try await create(parent: parent, title: title, kind: kind, source: source, preferredPath: preferredPath)
    }
    /// Takes the numbers off every child of a parent.
    public func clearOrder(under parent: String?) async throws { try await clearOrder(under: parent, only: nil) }
    public func changesSince(_ rev: UInt64) async throws -> [String]? { nil }
    public func bud(_ path: String) async throws -> BudRecord? { try await snapshot().first { $0.path == path } }
    /// The order of a vault on disk: by the length of the path, then by the path, byte by byte,
    /// so a folder comes before what is inside it.
    public func ordered(_ records: [BudRecord]) async throws -> [BudRecord] { BudRecord.diskOrder(records) }
    public var inboxPath: String { inboxID.uuidString }
    public var warehousePath: String { warehouseID.uuidString }
    public var archivePath: String { archiveID.uuidString }
    public func pathAfterEdit(_ path: String) -> String { path }
    public func picture(of path: String) async throws -> Data? { nil }
    public func listing(_ folder: String?) async throws -> ListingRecord { ListingRecord() }
    public var vaultFolder: URL? { nil }
    public func linkedTodos(_ path: String) async throws -> [BudRecord] { throw VaultError.refused("linked to-dos") }
    public func linkTodo(_ path: String, to target: String) async throws { throw VaultError.refused("linked to-dos") }
    public func unlinkTodo(_ path: String, from target: String) async throws { throw VaultError.refused("linked to-dos") }
    public func checkLinked(_ path: String, _ target: String, _ state: BudState) async throws {
        throw VaultError.refused("linked to-dos")
    }
    /// A vault that keeps no links counts the to-dos among the bud's children.
    public func progress(_ path: String) async throws -> ProgressRecord {
        let todos = try await snapshot().filter { $0.parent == path && $0.kind == .todo && $0.place != .trash }
        return ProgressRecord(done: todos.filter { $0.state == .done }.count, total: todos.count)
    }
}

extension BudRecord {
    /// Records in the order the index lists them: by the length of the path in characters, then
    /// by the path's bytes, as the index's `ORDER BY length(path), path` does.
    public static func diskOrder(_ records: [BudRecord]) -> [BudRecord] {
        records
            .map { (length: $0.path.unicodeScalars.count, record: $0) }
            .sorted { a, b in
                a.length != b.length ? a.length < b.length : a.record.path.utf8.lexicographicallyPrecedes(b.record.path.utf8)
            }
            .map(\.record)
    }
}
