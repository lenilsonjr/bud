import Foundation

/// A vault over the in-memory `Tree`: for tests, previews, pictures and the seed world. With a
/// file it also keeps the tree as JSON after every change, which is how the app stores buds until
/// the Rust vault takes over. A bud's path is its id.
public actor MemoryVault: Vault {
    public private(set) var tree: Tree {
        didSet { logChanges() }
    }
    private let fileURL: URL?
    private var watchers: [UUID: @Sendable () -> Void] = [:]

    public init(tree: Tree = Tree.seed(), fileURL: URL? = nil) {
        self.tree = tree
        self.fileURL = fileURL
        self.printed = Self.fingerprint(tree)
    }

    // MARK: The change log

    /// What each path held at the last change, with its place among its siblings: a change to
    /// either is a change to the path.
    private struct Print: Hashable {
        var record: BudRecord
        var order: Double?
    }

    private var printed: [String: Print]
    /// Every change, oldest first: the revision it made and the path it touched.
    private var log: [(rev: UInt64, path: String)] = []
    private var newest: UInt64 = 0
    /// The newest revision the log no longer reaches: asking from before it reads everything.
    private var forgotten: UInt64 = 0

    /// How many times the store asked what changed, and which buds it read one at a time since
    /// a test last looked.
    public private(set) var changesAsked = 0
    public private(set) var budsRead: [String] = []

    /// Starts the counts again, for a test that counts one reload.
    public func resetCounts() {
        snapshotsTaken = 0
        changesAsked = 0
        budsRead = []
    }

    /// Forgets the whole log, as a vault on disk does past its size: the next ask from before
    /// now reads everything.
    public func forgetChanges() {
        log = []
        forgotten = newest
    }

    /// Logs `paths` as changed without changing any bud, as a vault on disk logs the journal's
    /// days it writes.
    public func logChanged(_ paths: [String]) {
        for path in paths {
            newest += 1
            log.append((newest, path))
        }
    }

    private static func fingerprint(_ tree: Tree, aliases: [UUID: String] = [:]) -> [String: Print] {
        let orders = Dictionary(
            (tree.buds + tree.trashed.flatMap(\.buds)).map { (aliases[$0.id] ?? $0.path, $0.order) }, uniquingKeysWith: { a, _ in a }
        )
        var out: [String: Print] = [:]
        for record in records(of: tree, aliases: aliases) where out[record.path] == nil {
            out[record.path] = Print(record: record, order: orders[record.path] ?? nil)
        }
        return out
    }

    private func logChanges() {
        let now = Self.fingerprint(tree, aliases: aliases)
        for path in Set(printed.keys).union(now.keys).sorted() where printed[path] != now[path] {
            newest += 1
            log.append((newest, path))
        }
        printed = now
    }

    /// Reads of the revision held until let go, so a test can land a change while a reload is
    /// reading; how many are waiting now.
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    public private(set) var readsWaiting = 0

    /// Holds every read of the revision from now on, or lets the held ones go on.
    public func holdReads(_ hold: Bool) {
        holding = hold
        guard !hold else { return }
        let waiting = held
        held = []
        readsWaiting = 0
        for read in waiting { read.resume() }
    }

    /// The revision as it was when asked, even when the read is held.
    public func revision() async throws -> UInt64 {
        let now = newest
        if holding {
            readsWaiting += 1
            await withCheckedContinuation { held.append($0) }
        }
        return now
    }

    public func changesSince(_ rev: UInt64) async throws -> [String]? {
        changesAsked += 1
        guard rev <= newest, rev >= forgotten else { return nil }
        var seen: Set<String> = []
        var paths: [String] = []
        // Newest last, each path once at its newest change.
        for entry in log.reversed() where entry.rev > rev && seen.insert(entry.path).inserted {
            paths.append(entry.path)
        }
        return paths.reversed()
    }

    public func bud(_ path: String) async throws -> BudRecord? {
        budsRead.append(path)
        return printed[path]?.record
    }

    /// The snapshot's order: the tree's reading order, then the Trash; a record the tree does not
    /// hold goes last.
    public func ordered(_ records: [BudRecord]) async throws -> [BudRecord] {
        let rank = Dictionary(Self.records(of: tree, aliases: aliases).enumerated().map { ($1.path, $0) }, uniquingKeysWith: { a, _ in a })
        return records.enumerated()
            .sorted { (rank[$0.element.path] ?? Int.max, $0.offset) < (rank[$1.element.path] ?? Int.max, $1.offset) }
            .map(\.element)
    }

    /// A vault over what the file holds, or over `fallback` when it is missing or unreadable.
    public init(contentsOf fileURL: URL, fallback: Tree = Tree.seed()) {
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(Tree.self, from: $0) }
        self.init(tree: loaded ?? fallback, fileURL: fileURL)
    }

    /// A change made outside the app, as the folder would see one: it edits the tree and tells
    /// every watcher once.
    public func externalChange(_ edit: (inout Tree) -> Void) {
        edit(&tree)
        save()
        for notify in watchers.values { notify() }
    }

    /// Changes made outside the app one after another, each told to every watcher as it lands,
    /// as a burst of files a sync writes would be.
    public func externalChanges(_ edits: [(inout Tree) -> Void]) {
        for edit in edits { externalChange(edit) }
    }

    /// How many snapshots have been taken: each is a reload of the store over it.
    public private(set) var snapshotsTaken = 0

    public func snapshot() async throws -> [BudRecord] {
        snapshotsTaken += 1
        return Self.records(of: tree, aliases: aliases)
    }

    // MARK: Refusals and moved paths, for a test

    /// The error the next trash, or the next move, refuses with, once.
    private var trashRefusal: VaultError?
    private var moveRefusal: VaultError?

    /// Makes the next trash refuse with `error`, as a vault on disk does when it cannot move the
    /// file; the one after goes through.
    public func refuseNextTrash(_ error: VaultError) { trashRefusal = error }

    /// Makes the next move refuse with `error`; the one after goes through.
    public func refuseNextMove(_ error: VaultError) { moveRefusal = error }

    /// The paths buds have instead of their ids, by id: a bud a test moved under the store's
    /// feet, as a vault on disk moves a file a sync renamed before the store has read it.
    private var aliases: [UUID: String] = [:] {
        didSet { logChanges() }
    }

    /// Gives the bud `id` the path `path` from now on, telling no watcher: its id no longer
    /// names it.
    public func repath(_ id: UUID, to path: String) { aliases[id] = path }

    /// The tree's records under the paths the buds have, a bud's parent included.
    private static func records(of tree: Tree, aliases: [UUID: String]) -> [BudRecord] {
        let records = tree.records()
        guard !aliases.isEmpty else { return records }
        let byPath = Dictionary(aliases.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { a, _ in a })
        return records.map { record in
            var record = record
            record.path = byPath[record.path] ?? record.path
            record.parent = record.parent.map { byPath[$0] ?? $0 }
            return record
        }
    }

    /// The bud a path names: its alias, or its id when it has none.
    private func resolve(_ path: String) -> UUID? {
        if let moved = aliases.first(where: { $0.value == path }) { return moved.key }
        guard let id = UUID(uuidString: path), aliases[id] == nil else { return nil }
        return id
    }

    public func create(parent: String?, title: String, kind: BudKind, source: String?, preferredPath: String?) async throws -> String {
        try await create(parent: parent, title: title, kind: kind, source: source, created: nil, preferredPath: preferredPath)
    }

    public func create(
        parent: String?, title: String, kind: BudKind, source: String?, created: Date?, preferredPath: String?
    ) async throws -> String {
        let made = created ?? Date()
        let id = preferredPath.flatMap { UUID(uuidString: $0) } ?? UUID()
        guard tree.bud(id) == nil else { throw VaultError.refused("A bud is already at \(id.uuidString)") }
        let home = try parentID(parent)
        if home == inboxID, let source {
            tree.capture(title, source: source, todo: kind == .todo, created: made, id: id)
        } else {
            tree.add(title, todo: kind == .todo, under: home, id: id, created: made)
            if let source, let i = tree.buds.firstIndex(where: { $0.id == id }) { tree.buds[i].source = source }
        }
        save()
        return id.uuidString
    }

    public func plant(parent: String?, title: String, kind: BudKind, from: String, preferredPath: String?) async throws -> Planting {
        if let bud = tree.buds.first(where: { $0.from == from }) { return Planting(path: bud.path, new: false) }
        let path = try await create(parent: parent, title: title, kind: kind, source: nil, preferredPath: preferredPath)
        if let i = tree.buds.firstIndex(where: { $0.path == path }) { tree.buds[i].from = from }
        save()
        return Planting(path: path, new: true)
    }

    public func setBody(_ path: String, _ text: String) async throws {
        tree.setBody(try known(path), text)
        save()
    }

    /// The memory vault keeps no files: its text is the bud's properties as a block, then the
    /// body, enough for a page to show. The vault on disk shows the file itself.
    public func text(_ path: String) async throws -> String {
        guard let bud = tree.bud(try known(path)) else { return "" }
        var keys: [String] = []
        if let state = bud.state { keys.append("state: \(state.rawValue)") }
        if let when = bud.when { keys.append("when: \(DayText.fileDate(when))") }
        if let due = bud.due { keys.append("due: \(DayText.fileDate(due))") }
        if bud.pinned { keys.append("pinned: true") }
        if let from = bud.from { keys.append("from: \(from)") }
        if let emoji = bud.emoji { keys.append("emoji: \(emoji)") }
        if let length = bud.length { keys.append("length: \(length)") }
        if let closed = bud.closed { keys.append("closed: \(DayText.fileDate(closed))") }
        if let area = bud.closedFrom { keys.append("closed-from: \(area.uuidString)") }
        if let sort = bud.sort { keys.append("sort: \(sort.rawValue)") }
        if !bud.tags.isEmpty { keys.append("tags: [\(bud.tags.joined(separator: ", "))]") }
        return (keys.isEmpty ? "" : "---\n" + keys.joined(separator: "\n") + "\n---\n") + bud.body
    }

    public func setState(_ path: String, _ state: BudState?) async throws {
        let id = try known(path)
        guard let i = tree.buds.firstIndex(where: { $0.id == id }) else { throw VaultError.notFound(path) }
        tree.buds[i].state = state
        save()
    }

    public func setWhen(_ path: String, _ when: Date?) async throws {
        tree.setWhen(try known(path), when)
        save()
    }

    public func setDue(_ path: String, _ due: Date?) async throws {
        tree.setDue(try known(path), due)
        save()
    }

    private var maps: [SharedMap: [String: String]] = [:]

    public func shared(_ map: SharedMap) async throws -> [String: String] { maps[map] ?? [:] }

    public func setShared(_ map: SharedMap, _ key: String, _ value: String?) async throws {
        if refusesShared { throw VaultError.refused("shared") }
        maps[map, default: [:]][key] = value
    }

    /// While on, every write to a map beside the buds is refused: a vault that cannot write.
    private var refusesShared = false

    public func refuseShared(_ refuse: Bool) {
        refusesShared = refuse
    }

    /// The first picture of each bud, by the bud's path: what a vault on disk reads through its
    /// index. Nothing is read from a body here; a test puts a picture on a bud.
    private var pictures: [String: Data] = [:]

    public func keepPicture(_ data: Data?, of path: String) {
        pictures[path] = data
    }

    public func picture(of path: String) async throws -> Data? {
        pictures[path]
    }

    /// The journal by day, `2026-11-30`, each day in the order its lines were written.
    private var days: [String: [JournalLine]] = [:]
    /// Whether the journal refuses every read and write, as a vault on a full or locked disk would.
    private var journalRefused = false

    /// Makes the journal refuse, or take, reads and writes from now on.
    public func refuseJournal(_ refused: Bool) { journalRefused = refused }

    private func journalOpen() throws {
        if journalRefused { throw VaultError.refused("The journal can't be written") }
    }

    /// Reads of the journal held until let go, so a test can move the day while one is on its
    /// way; how many are waiting now.
    private var holdingJournal = false
    private var heldJournal: [CheckedContinuation<Void, Never>] = []
    public private(set) var journalReadsWaiting = 0

    /// Holds every read of the journal from now on, or lets every held one go on.
    public func holdJournalReads(_ hold: Bool) {
        holdingJournal = hold
        guard !hold else { return }
        let waiting = heldJournal
        heldJournal = []
        journalReadsWaiting = 0
        for read in waiting { read.resume() }
    }

    /// Lets the oldest held read of the journal go on, holding the rest.
    public func releaseOneJournalRead() {
        guard !heldJournal.isEmpty else { return }
        journalReadsWaiting -= 1
        heldJournal.removeFirst().resume()
    }

    public func journal(_ date: Date) async throws -> [JournalLine] {
        if holdingJournal {
            journalReadsWaiting += 1
            await withCheckedContinuation { heldJournal.append($0) }
        }
        try journalOpen()
        // A stable sort, so lines of the same minute keep the order they were written in.
        return (days[JournalLine.day(date)] ?? []).enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map(\.element)
    }

    public func addJournalLine(_ text: String, at moment: Date) async throws -> JournalLine {
        guard let text = JournalLine.clean(text) else { throw JournalLine.empty }
        try journalOpen()
        let line = JournalLine(time: JournalLine.time(moment), text: text)
        days[JournalLine.day(moment), default: []].append(line)
        return line
    }

    @discardableResult
    public func removeJournalLine(_ line: JournalLine, on date: Date) async throws -> Bool {
        try journalOpen()
        let day = JournalLine.day(date)
        guard let i = days[day]?.firstIndex(of: line) else { return false }
        days[day]?.remove(at: i)
        return true
    }

    /// The files and repositories each folder holds, by the folder's path; nil is the top level.
    /// The memory vault keeps no files: a test puts them in a folder.
    private var kept: [String: ListingRecord] = [:]

    public func keepListing(files: [FileRecord], repositories: [RepositoryRecord], in folder: String?) {
        kept[folder ?? ""] = ListingRecord(files: files, repositories: repositories)
    }

    /// The buds are the folder's children in their order. A memory bud has no file and no folder
    /// of its own, so the folders are the children that hold buds, as on disk the folder beside
    /// a bud is the one that holds its children.
    public func listing(_ folder: String?) async throws -> ListingRecord {
        let children = tree.children(of: try parentID(folder))
        let parents = Set(tree.buds.map(\.parent))
        var listing = kept[folder ?? ""] ?? ListingRecord()
        listing.buds = children.map(\.path)
        listing.folders = children.filter { parents.contains($0.id) }.map(\.path)
        return listing
    }

    public func setFromState(_ path: String, _ state: String?) async throws {
        let id = try known(path)
        guard let i = tree.buds.firstIndex(where: { $0.id == id }) else { throw VaultError.notFound(path) }
        tree.buds[i].fromState = state
        save()
    }

    public func setPinned(_ path: String, _ pinned: Bool) async throws {
        tree.setPinned(try known(path), pinned)
        save()
    }

    /// Refuses a text that is not one emoji, as the vault on disk does.
    public func setEmoji(_ path: String, _ emoji: String?) async throws {
        let id = try known(path)
        let emoji = emoji.flatMap { $0.isEmpty ? nil : $0 }
        if let emoji, !BudEmoji.isOne(emoji) { throw VaultError.refused("Not one emoji: \(emoji)") }
        tree.setEmoji(id, emoji)
        save()
    }

    /// Refuses a length outside one minute to a week, as the vault on disk does.
    public func setLength(_ path: String, _ minutes: Int?) async throws {
        let id = try known(path)
        if let minutes, !BudLength.isValid(minutes) { throw VaultError.refused("Not a length in minutes: \(minutes)") }
        tree.setLength(id, minutes)
        save()
    }

    /// Refuses a word that is not one of the four sorts, as the vault on disk does.
    public func setSort(_ path: String, _ sort: String?) async throws {
        let id = try known(path)
        let chosen = try sort.map { word in
            guard let sort = FolderSort(rawValue: word) else { throw VaultError.refused("Not a sort: \(word)") }
            return sort
        }
        tree.setSort(id, chosen)
        save()
    }

    public func setClosed(_ path: String, _ closed: Date?, from area: String?) async throws {
        tree.setClosed(try known(path), closed, from: area.map(Bud.id(forPath:)))
        save()
    }

    public func rename(_ path: String, to title: String) async throws -> String {
        let id = try known(path)
        guard let i = tree.buds.firstIndex(where: { $0.id == id }) else { throw VaultError.notFound(path) }
        // A folder can hold one bud by a name, as the core's can.
        if tree.sibling(of: id, named: title) != nil { throw VaultError.refused("Already there: \(title)") }
        tree.buds[i].text = title
        save()
        return path
    }

    public func move(_ path: String, to parent: String?) async throws -> String {
        if let refusal = moveRefusal {
            moveRefusal = nil
            throw refusal
        }
        let id = try known(path)
        guard tree.move(id, under: try parentID(parent)) else { throw VaultError.refused("Cannot move \(path) there") }
        save()
        return path
    }

    /// Numbers the paths given from 1, as the vault on disk does; the rest of the level keeps
    /// what it has. A path the vault no longer knows, a bud deleted outside the app, is skipped
    /// rather than refusing the whole order.
    public func reorder(_ paths: [String], under parent: String?) async throws {
        let ids = paths.compactMap { try? known($0) }
        tree.number(ids, under: try parentID(parent))
        save()
    }

    public func clearOrder(under parent: String?, only paths: [String]?) async throws {
        let home = try parentID(parent)
        if let paths {
            tree.clearOrder(Set(paths.compactMap { try? known($0) }), under: home)
        } else {
            tree.clearOrder(under: home)
        }
        save()
    }

    public func trash(_ path: String) async throws -> String {
        if let refusal = trashRefusal {
            trashRefusal = nil
            throw refusal
        }
        let id = try known(path)
        tree.trash(id)
        save()
        return path
    }

    public func restore(_ path: String) async throws -> String {
        guard let id = resolve(path), tree.trashed.contains(where: { $0.id == id }) else {
            throw VaultError.notFound(path)
        }
        tree.restore(id)
        save()
        return path
    }

    public func emptyTrash() async throws {
        tree.emptyTrash()
        save()
    }

    public func deleteForever(_ path: String) async throws {
        guard let id = resolve(path), tree.trashed.contains(where: { $0.id == id }) else {
            throw VaultError.notFound(path)
        }
        tree.deleteForever(id)
        save()
    }

    public func reset(to records: [BudRecord]) async throws -> [String: String] {
        tree = Tree(records: records)
        save()
        return Dictionary(records.map { ($0.path, $0.path) }, uniquingKeysWith: { first, _ in first })
    }

    public func search(_ query: String, limit: Int) async throws -> [HitRecord] {
        TreeSearcher(tree: tree).search(query, limit: limit).map { hit in
            let snippet = tree.lede(of: hit.id)
            return HitRecord(path: hit.id.uuidString, title: hit.title, trail: hit.trail, snippet: snippet)
        }
    }

    public func today(_ date: Date) async throws -> [RowRecord] {
        let day = tree.today(on: date)
        return (day.due + day.scheduled).map(row)
    }

    public func day(_ date: Date) async throws -> [RowRecord] {
        tree.day(on: date).map(row)
    }

    public func leftFrom(_ date: Date) async throws -> [RowRecord] {
        tree.leftFrom(on: date).map(row)
    }

    public func dueSoon(_ date: Date) async throws -> [RowRecord] {
        tree.dueSoon(on: date).map(row)
    }

    public func areaNextSteps() async throws -> [AreaNextRecord] {
        tree.areaNextSteps().map { AreaNextRecord(path: $0.area.path, title: $0.area.text, next: row($0.next)) }
    }

    public func projects(_ date: Date) async throws -> [ProjectRecord] {
        tree.projects(on: date).map {
            ProjectRecord(row: row($0.project), area: $0.area?.path, done: $0.done, total: $0.total, next: $0.next.map(row))
        }
    }

    public func counts(_ path: String) async throws -> CountsRecord {
        let id = try known(path)
        return CountsRecord(inside: tree.descendants(of: id).count, openTodos: tree.openCount(under: id))
    }

    public func nextStep(under: String?, date: Date) async throws -> RowRecord? {
        let root = try parentID(under)
        return tree.nextStep(under: root).map(row)
    }

    public func linkedTodos(_ path: String) async throws -> [BudRecord] {
        tree.linkedTodos(of: try known(path)).map { tree.record(of: $0, place: tree.place(of: $0.id)) }
    }

    public func linkTodo(_ path: String, to target: String) async throws {
        guard tree.linkTodo(try known(path), to: try known(target)) else {
            throw VaultError.refused("No link from \(path) can name \(target)")
        }
        save()
    }

    public func unlinkTodo(_ path: String, from target: String) async throws {
        tree.unlinkTodo(try known(path), from: try known(target))
        save()
    }

    public func checkLinked(_ path: String, _ target: String, _ state: BudState) async throws {
        let id = try known(target)
        guard tree.linkedTodos(of: try known(path)).contains(where: { $0.id == id }) else {
            throw VaultError.refused("\(path) holds no link to \(target)")
        }
        try await setState(target, state)
    }

    public func progress(_ path: String) async throws -> ProgressRecord {
        tree.progress(of: try known(path))
    }

    public func addTag(_ path: String, _ tag: String) async throws {
        guard BudTags.clean(tag) != nil else { throw VaultError.refused("Not a tag: \(tag)") }
        tree.addTag(try known(path), tag)
        save()
    }

    public func removeTag(_ path: String, _ tag: String) async throws -> TagEditRecord? {
        let id = try known(path)
        guard let old = tree.bud(id) else { return nil }
        tree.removeTag(id, tag)
        save()
        guard let new = tree.bud(id), new.tags != old.tags else { return nil }
        return TagEditRecord(path: id.uuidString, before: Self.text(of: old), after: Self.text(of: new))
    }

    /// A bud's text here is its list and body as JSON: the memory vault has no file to hand over.
    public func renameTag(_ from: String, to: String) async throws -> [TagEditRecord] {
        guard BudTags.clean(from) != nil, BudTags.clean(to) != nil else {
            throw VaultError.refused("Not a tag: \(from) or \(to)")
        }
        let before = tree
        let changed = tree.renameTag(from, to: to)
        save()
        return changed.compactMap { id in
            guard let old = before.bud(id), let new = tree.bud(id) else { return nil }
            return TagEditRecord(path: id.uuidString, before: Self.text(of: old), after: Self.text(of: new))
        }
    }

    public func restoreText(_ path: String, from expected: String, to text: String) async throws -> Bool {
        let id = try known(path)
        guard let now = tree.bud(id), Self.text(of: now) == expected else { return false }
        guard let data = text.data(using: .utf8), let written = try? JSONDecoder().decode(Written.self, from: data),
              let i = tree.buds.firstIndex(where: { $0.id == id }) else { throw VaultError.refused("Not a text from this vault") }
        tree.buds[i].tags = written.tags
        tree.buds[i].body = written.body
        save()
        return true
    }

    private struct Written: Codable {
        var tags: [String]
        var body: String
    }

    private static func text(of bud: Bud) -> String {
        // Sorted keys: the text is compared later, so the same bud must always give the same text.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(Written(tags: bud.tags, body: bud.body))) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    public func watch(_ onChange: @escaping @Sendable () -> Void) async throws -> VaultWatch {
        let key = UUID()
        watchers[key] = onChange
        return VaultWatch { [weak self] in
            guard let self else { return }
            Task { await self.stopWatching(key) }
        }
    }

    private func stopWatching(_ key: UUID) {
        watchers[key] = nil
    }

    private func row(_ bud: Bud) -> RowRecord {
        let trail = tree.ancestors(of: bud.id).reversed().map { tree.title(of: $0) }
        return RowRecord(bud: tree.record(of: bud, place: tree.place(of: bud.id)), trail: trail)
    }

    /// The bud a path names, which must be in the tree (not in the Trash).
    private func known(_ path: String) throws -> UUID {
        guard let id = resolve(path), tree.bud(id) != nil else { throw VaultError.notFound(path) }
        return id
    }

    /// The parent a path names: nil is Everything; the Inbox, the Warehouse and every bud are themselves.
    private func parentID(_ path: String?) throws -> UUID {
        guard let path else { return rootID }
        guard let id = resolve(path), [rootID, inboxID, warehouseID].contains(id) || tree.bud(id) != nil else {
            throw VaultError.notFound(path)
        }
        return id
    }

    private func save() {
        guard let url = fileURL, let data = try? JSONEncoder().encode(tree) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
