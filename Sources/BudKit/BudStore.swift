#if canImport(SwiftUI)
import Foundation
import Combine
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif

/// A query across every thread, shown as a page in Files.
public enum Lens: String, CaseIterable, Sendable {
    case today = "Today", todos = "To-dos", pinned = "Pinned"
}

/// A place that holds buds and has a page of its own in Files, beside Everything's tree: the
/// Inbox (captures), the Archive (finished chapters), the Trash (recoverable branches), and the
/// Library's Warehouse (templates) and Triggers (what stamps them).
public enum Place: String, CaseIterable, Sendable {
    case inbox = "Inbox", archive = "Archive", trash = "Trash", warehouse = "Warehouse", triggers = "Triggers"
}

/// The tree, the current center of the web, and the layout derived from both.
/// Every mutation goes to the vault and reloads from it; the layout is recomputed once per change, not per frame.
@MainActor
public final class BudStore: ObservableObject {
    /// The closes finished chapters gave up when reopened or moved off the top level, for the
    /// Undo that brings them back.
    private var chapterCloses = ChapterCloses()

    @Published public private(set) var tree: Tree {
        didSet {
            treeGeneration += 1
            // A reload hands over the links it built with the tree, off the main thread; a change
            // made here reads only the bodies it changed.
            if let handed = handedLinks {
                links = handed
                handedLinks = nil
            } else {
                links = LinkGraph(tree, parsed: &linkParses)
            }
            linkedCache = [:]
            projectKnown = [:]
            keepMadeProjects()
            if let project, tree.bud(project) == nil { self.project = nil }
            dropGoneFacets()
            calendarState.keep(threads: Set(tree.children(of: rootID).map(\.id) + [inboxID]))
            regroup()
            dayCache = nil
            railCache = nil
            pullCache = nil
        }
    }
    /// Which buds link to which, read again whenever the tree changes.
    @Published public private(set) var links = LinkGraph()
    /// The links a reload built with the tree it is about to set, taken by `tree`'s didSet.
    private var handedLinks: LinkGraph?
    /// The link targets of each body read so far, so a change reads only the bodies it touched.
    private var linkParses = LinkParses()
    /// What the last reload read from the vault, and the revision it read it at.
    private var load = TreeLoad()
    /// Writes the vault refused, and how many of them the tree on show was built after: while
    /// they differ, a reload builds the tree from what the vault holds even when nothing there
    /// changed. Kept here, not in `load`, so a read already running cannot drop it.
    private var refusals = 0
    private var rebuilt = 0
    /// The first reads after the store is made: the tree, then the maps beside it, then the watch.
    private var starting: Task<Void, Never>?
    /// Reloads run one at a time; one asked for while another runs runs once after it.
    private lazy var reloads = Coalesced { [weak self] in await self?.reloadOnce() }
    /// The same for the refresh after the vault changed under the store: the tree, then the
    /// journal reads.
    private lazy var refreshes = Coalesced { [weak self] in await self?.refreshAfterChange() }
    /// The rows of Linked from, pages and journal lines, kept from the first ask until the tree
    /// or a journal read changes, so a page does not read every body again on each publish.
    private var linkedCache: [UUID: [LinkedLine]] = [:]
    /// Which buds asked about are projects, kept until the tree changes.
    private var projectKnown: [UUID: Bool] = [:]
    @Published public private(set) var layout: Layout
    @Published public var center: UUID {
        didSet {
            if center != oldValue {
                relayout()
                clearPages()
                if dayFace { follow(center) }
            }
        }
    }
    /// The place Files shows instead of the center's page; a change of center or lens clears it.
    @Published public var place: Place? = nil {
        didSet { if place != nil { savedLens = nil; savedView = nil; project = nil } }
    }
    /// Whether Files shows the Inbox.
    public var inboxOpen: Bool {
        get { place == .inbox }
        set { place = newValue ? .inbox : nil }
    }
    @Published public var surface: Surface = .canvas {
        // The sidebar draws pages and the calendar only: the other views wait behind the flag.
        didSet { if dayFace, surface != .files, surface != .calendar { surface = .files } }
    }
    /// The row the Mac's sidebar has open; nil while it shows a page with no row of its own: the
    /// Inbox, the Trash, the Warehouse, the triggers, a lens or Everything.
    @Published public var opened: SidebarItem? = .today
    /// The bud whose page opens with its name field focused: an area, a folder, a document or a
    /// project; the page takes it.
    @Published public var naming: UUID?
    /// The to-do with to-dos inside whose page shows over the sidebar's row, opened from a list;
    /// nil for none. Another row or page closes it.
    /// Counts each ask to open something: a row, a bud, a project, a place or a lens. The
    /// iPhone pushes a page on each, even one already open.
    @Published public private(set) var navigations = 0 {
        // Going anywhere drops a name field asked for and not yet taken.
        didSet { naming = nil }
    }
    @Published public private(set) var project: UUID? {
        didSet { if project != oldValue { editingProject = false } }
    }
    /// Whether the open project shows its document, to write its title and note, in its page's
    /// place, wherever the bud lives.
    @Published public private(set) var editingProject = false
    /// Whether the window is the Mac's sidebar rather than the classic views, as `Flags.classic`
    /// says. Its pages and the calendar are all it shows, so the store routes every pick to one.
    /// A file a to-do links to, shown in a preview on iPhone and iPad; nil when none is.
    @Published public var previewing: URL?
    @Published public var dayFace = false {
        didSet {
            guard dayFace, !oldValue else { return }
            if surface != .calendar { surface = .files }
            if let opened { show(opened) }
        }
    }
    /// Whether Go anywhere is open over the window.
    @Published public var searching = false
    /// A widget's link to a bud the tree has not read yet, opened once a reload brings it.
    var pendingLink: DeepLink?
    /// Whether a link asked for the Inbox's add line; the Inbox page takes it once it is up.
    @Published public var wantsInboxLine = false
    /// The lens Files shows instead of the center's page; a change of center clears it.
    @Published public var lens: Lens? = nil {
        didSet {
            if lens != nil {
                place = nil
                savedLens = nil
                savedView = nil
                project = nil
            }
        }
    }
    /// The saved lens Files shows instead of the center's page, by its id; a change of center,
    /// lens or place clears it.
    @Published public var savedLens: UUID? = nil {
        didSet {
            if savedLens != nil {
                lens = nil
                place = nil
                savedView = nil
                project = nil
            }
            if savedLens != oldValue { regroup() }
        }
    }
    /// The saved view Files shows instead of the center's page, by its id; a change of center,
    /// lens or place clears it.
    @Published public var savedView: UUID? = nil {
        didSet {
            if savedView != nil {
                lens = nil
                place = nil
                savedLens = nil
                project = nil
            }
        }
    }
    /// The views the person saved from the To-dos view, oldest first, as the vault holds them.
    @Published public private(set) var savedViews: [SavedView] = []
    /// The folders open on Everything's page, kept while the app runs.
    @Published public var everythingOpen: Set<UUID> = []
    /// The pages opened lately, newest first, by id: what Go anywhere lists as Recent. Kept in
    /// memory only.
    @Published public private(set) var recentPages: [UUID] = []
    /// What the open saved lens finds, by thread, worked out once per change of tree, lens or
    /// day, not on every publish.
    @Published public private(set) var savedLensThreads: [LensThread] = []
    /// The lenses the person named and kept, sorted by name, as the vault holds them.
    @Published public private(set) var savedLenses: [SavedLens] = [] {
        didSet {
            if savedLenses != oldValue {
                syncSavedFacets()
                // The open lens changed: its page again. One that went closes the page, which
                // works it out then.
                if let open = savedLens, let now = saved(open), now != oldValue.first(where: { $0.id == open }) { regroup() }
            }
        }
    }
    /// The rows ticked in the canvas lens menu, in the order they were ticked; they set
    /// `canvasLens` to the question they ask together.
    @Published public var canvasFacets: [LensFacet] = [] {
        didSet { if canvasFacets != oldValue { canvasLens = LensFacet.query(of: canvasFacets) } }
    }
    /// The question the canvas is asked: its hits stay lit and the rest fades. Nil for none.
    @Published public internal(set) var canvasLens: LensQuery? = nil {
        didSet { if canvasLens != oldValue { relight() } }
    }
    /// How each bud stands under the canvas lens, worked out once per change of tree or lens.
    @Published public private(set) var canvasLight: [UUID: LensQuery.Match] = [:]
    /// The canvas scale: 1 is 100%. Pinch changes it; the zoom control in the bar resets it.
    @Published public var zoom: CGFloat = 1
    /// Whether Files shows each sidebar; iOS follows the window shape until a toggle decides.
    @Published public var sidebar = SidebarVisibility(followsWindow: BudStore.sidebarFollowsWindow)
    /// The panels around the page: where each sits and which are folded. The layout is read from
    /// the vault and changed through `arrange`; folding is this device's alone.
    @Published public var panels = PanelState()
    /// The chat in the Agent panel. Empty until something is said; no agent answers yet.
    @Published public var agent = AgentConversation()
    /// Which tag columns each bud's board shows, by the bud's id, as the vault holds them. A bud
    /// with no entry shows the tags in use inside it.
    @Published public var boards: [UUID: BoardColumns] = [:]
    /// The cards' pictures, decoded once each and kept by the bud's id; a bud not here has not
    /// been asked for. Nothing is published for a load that changes nothing.
    @Published public private(set) var pictures: [UUID: BoardPictureState] = [:]
    /// Which app runs the agent and with which model. Kept in this device's defaults only:
    /// another Mac has its own installs.
    @Published public var agentChoice: AgentChoice {
        didSet { if agentChoice != oldValue { agentChoice.write(to: defaults) } }
    }
    /// What is installed on this Mac, read from the known install places, PATH and the home
    /// directory when the picker opens.
    public let agentApps: AgentApps
    /// Where this device's own choices are kept.
    private let defaults: UserDefaults

    /// The launch argument for an app that hosts pictures and shows nothing of its own, as the
    /// iOS catalog's host app does: it opens its vault but starts no sync node, fires no trigger,
    /// brings in no old file and listens for no capture.
    public static let picturesArgument = "-bud-pictures"

    static var sidebarFollowsWindow: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }
    /// The size of the area below the bar, so the bar button knows what the toggle flips.
    /// Not published: it changes on every frame of a resize and nothing draws from it.
    public var surfaceSize: CGSize = .zero
    /// What the window shows over everything else; BudRootView draws it as a scrim and a card.
    @Published var modal: Modal? = nil

    /// Opens the Settings card: every gear on the iPhone and the iPad. The Mac's gear opens the
    /// Settings window instead, as Command-comma does, so the Mac has one Settings.
    func openSettings() { modal = .settings }
    /// The bud planted or captured last and when, so the canvas can give it an entry cue.
    @Published public private(set) var lastPlanted: Planted? = nil

    public struct Planted: Equatable, Sendable {
        public let id: UUID
        public let at: Date
    }

    /// How long the entry cue lasts.
    public static let entryCue: TimeInterval = 1.2

    /// The moment it is: the device store's clock, the real one in the app and a fixed moment in
    /// a still picture, so Today, the day labels and the counts come out the same every run. The
    /// views read it here rather than the wall clock.
    public var now: Date { devices.now() }

    /// Whether a bud still carries its entry cue.
    public func isFresh(_ id: UUID, now: Date? = nil) -> Bool {
        guard let lastPlanted, lastPlanted.id == id else { return false }
        return (now ?? self.now).timeIntervalSince(lastPlanted.at) < Self.entryCue
    }
    /// The accounts this device reads below the soil. Nothing in them reaches the vault until an
    /// item is planted.
    @Published public var sources: [SourceAccount] = [] {
        didSet {
            calendarEvents = CalendarEvent.list(in: sources, calendar: calendar)
            calendarEventsByID = Dictionary(calendarEvents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            dayCache = nil
            railCache = nil
        }
    }
    /// The events the connected calendars last read, made once per read of the soil. None when no
    /// calendar is connected or none could be read: the calendar shows the buds alone.
    public private(set) var calendarEvents: [CalendarEvent] = []
    /// The same events by id, for a block that names the one it stands for.
    public private(set) var calendarEventsByID: [String: CalendarEvent] = [:]
    /// Whether the soil is folded into its strip. Kept on this device only.
    @Published public var soilFolded = UserDefaults.standard.bool(forKey: BudStore.soilFoldedKey) {
        didSet { UserDefaults.standard.set(soilFolded, forKey: Self.soilFoldedKey) }
    }
    static let soilFoldedKey = "soilFolded"
    /// Today's journal, earliest first, as the vault last gave it.
    @Published public private(set) var journal: [JournalLine] = [] {
        didSet { linkedCache = [:] }
    }
    /// The journal of today and the days before, by day, read for the lines that link to a page.
    @Published public private(set) var pastJournal: [String: [JournalLine]] = [:] {
        didSet { linkedCache = [:] }
    }
    /// The day `pastJournal` was read on, so it is read once a day; nil until it is read, and
    /// again after a read that failed, so the next ask reads it.
    private var pastJournalRead: String?
    /// The moment `journal` was read for: its lines belong to that day.
    public private(set) var journalDate: Date?
    /// Bumped by every journal change made here, so a read one overtook is read again.
    private var journalEdits = 0
    /// Midnight of the day it is, in the store's calendar: set when the store is made and moved
    /// by `dayChanged()`, so the day page, the rail and the calendar move on together at midnight.
    @Published public private(set) var today: Date
    /// How many journal writes are queued and not yet done, so a read of the journal waits for
    /// them and for no other write.
    private var journalWrites = 0
    /// Whether a read found the clock past `today` and asked for `dayChanged()` already.
    var dayLagAsked = false
    /// The day page's page and day column for one day, kept until the tree, the events, the
    /// minute or the day changes.
    var dayCache: (minute: Int, day: Date, page: DayPlan, column: DayColumn)?
    /// The day the day page shows when it is not today; nil while it shows today, so the page
    /// moves on with midnight.
    @Published var shownStart: Date? {
        didSet { if let shownStart, shownStart != oldValue { askForEvents(on: shownStart) } }
    }
    /// The journal of the shown day when it is not today, earliest first, as the vault last gave it.
    @Published public internal(set) var shownJournal: [JournalLine] = []
    /// Pull from, its rows' lookup and Find's answers, kept until the tree or the day changes.
    var pullCache: PullFromCache?
    /// The rail's column for a day the day page does not show, kept until the tree, the events,
    /// the minute or the day changes.
    var railCache: (minute: Int, day: Date, column: DayColumn)?
    /// The day the rail shows on a page other than the day page, when it is not today; nil while
    /// it shows today.
    @Published var railStart: Date? {
        didSet { if let railStart, railStart != oldValue { askForEvents(on: railStart) } }
    }
    /// Whether the calendar rail shows at the right of the page. Kept on this device only.
    @Published public var railOpen = false {
        didSet { if railOpen != oldValue { defaults.set(railOpen, forKey: Self.railOpenKey) } }
    }
    /// The areas whose projects the sidebar hides under their row. Kept on this device only.
    @Published public var foldedAreas: Set<UUID> = [] {
        didSet { if foldedAreas != oldValue { defaults.set(foldedAreas.map(\.uuidString).sorted(), forKey: Self.foldedAreasKey) } }
    }
    static let foldedAreasKey = "sidebarFoldedAreas"
    static let madeProjectsKey = "sidebarMadeProjects"
    /// Whether the day page shows Pull from beside its list. Kept on this device only.
    @Published public var pullFromShown = false {
        didSet { if pullFromShown != oldValue { defaults.set(pullFromShown, forKey: Self.pullFromShownKey) } }
    }
    /// The calendar the days are counted in, beside `now` on the device store: the system's, or
    /// the one a picture fixes.
    public var calendar: Calendar { devices.calendar }
    /// The Calendar view's range, layout, hidden threads and Show switches. Kept on this device only.
    @Published public var calendarState = CalendarState() {
        didSet {
            guard calendarState != oldValue else { return }
            calendarState.save(to: defaults)
            if calendarState.range != oldValue.range || calendarState.customMonths != oldValue.customMonths { askForCalendarRange() }
        }
    }
    /// The day the calendar is looking at; nil for today.
    @Published public var calendarDate: Date? = nil {
        didSet { if calendarDate != oldValue { askForCalendarRange() } }
    }
    /// True while one change sets the calendar's date and range together, so it asks once, at the end.
    var holdingCalendarAsk = false
    /// How each planted bud stands with its source, by its `from` key, as the device that keeps
    /// it live last saw it.
    @Published public var marks: [String: SourceMark] = [:]

    /// A recorded key changes what every view binds and what the menu bar lists, and they all
    /// read the store, so the layout's changes go out as the store's.
    private var keyFeed: AnyCancellable?
    /// The day's hours change what the day and week grids draw, so the flags' changes go out
    /// as the store's too.
    private var flagFeed: AnyCancellable?
    private var soilFeed: AnyCancellable?

    private var liveFeed: AnyCancellable?
    /// The Library's triggers, as the vault has them.
    @Published public internal(set) var triggers: [Trigger] = [] {
        didSet {
            repeatIndex = RepeatIndex(triggers)
        }
    }
    /// The rule of every running repeat, read again whenever the triggers change.
    public private(set) var repeatIndex = RepeatIndex()
    var firing: Task<Void, Never>?
    private(set) weak var soil: SourceStore?
    private var keepingLive = false

    /// Shows what a source store reads below the soil, starts it reading, and keeps the buds
    /// planted from it live after each read.
    public func follow(_ soil: SourceStore) {
        self.soil = soil
        soil.deviceName = Self.deviceName
        let vault = vault
        Task { await soil.use(vault) }
        soilFeed = soil.$accounts.receive(on: RunLoop.main).sink { [weak self] in self?.sources = $0 }
        liveFeed = soil.$refreshed.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor in await self?.keepLive(soil) }
        }
        soil.start()
        askForCalendarRange()
    }

    /// The calendars a new event can go to, the one last written to first; none without a
    /// calendar account read on this device.
    public var eventCalendars: [SourceStore.EventCalendar] { soil?.eventCalendars ?? [] }

    /// Writes a new event to a calendar on its server, then reads that calendar again.
    public func createEvent(_ event: CalDAV.Event, in target: SourceStore.EventCalendar) async throws {
        guard let soil else { throw SourceError.notHeld }
        try await soil.createEvent(event, in: target)
    }

    /// Whether an event can be changed, duplicated or deleted from here: its account's password
    /// is on this device, Bud knows its object and etag, and it does not repeat.
    public func canEditEvent(_ event: CalendarEvent) -> Bool {
        soil?.canEdit(event) ?? false
    }

    /// Writes an event's new fields over it, with a toast whose Undo writes the old ones back
    /// over the event as it stands after the calendar is read again. A refusal says why in a
    /// toast. True when the sheet is done with the event: written, or read again because it
    /// changed elsewhere. `message` is the toast's line, "Changed “Title”" when nil.
    @discardableResult
    public func updateEvent(_ event: CalDAV.Event, of item: CalendarEvent, message: String? = nil) async -> Bool {
        guard let soil else {
            failed(SourceError.notHeld, verb: "change")
            return false
        }
        let before = CalDAV.Event(item)
        do {
            try await soil.updateEvent(event, of: item)
        } catch {
            failed(error, verb: "change")
            return (error as? SourceError) == .status(412)
        }
        let id = item.id
        toasts.show(Undoable(message: message ?? EventEditText.changed(event.title)) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                guard let now = self.currentEvent(id) else { return self.failed(SourceError.unreadable("event"), verb: "change") }
                do {
                    try await soil.updateEvent(before, of: now)
                } catch {
                    self.failed(error, verb: "change")
                }
            }
        })
        return true
    }

    /// Takes an event out of its calendar, with a toast whose Undo puts the same object back.
    public func deleteEvent(_ item: CalendarEvent) async {
        guard let soil, let resource = item.resource else { return failed(SourceError.notHeld, verb: "delete") }
        let text: String
        do {
            text = try await soil.deleteEvent(item)
        } catch {
            return failed(error, verb: "delete")
        }
        let account = item.account
        toasts.show(Undoable(message: EventEditText.deleted(item.title)) { [weak self] in
            Task { @MainActor in
                do {
                    try await soil.restoreEvent(text: text, at: resource, in: account)
                } catch {
                    self?.failed(error, verb: "restore")
                }
            }
        })
    }

    /// Writes a copy of an event, with a new uid, to the calendar it came from, with a toast
    /// whose Undo deletes the copy.
    public func duplicateEvent(_ item: CalendarEvent) async {
        guard let soil, let url = item.calendar,
              let target = soil.eventCalendars.first(where: { $0.account == item.account && $0.url == url })
        else { return failed(SourceError.notHeld, verb: "duplicate") }
        let copy = CalDAV.Event(item, uid: UUID().uuidString)
        do {
            // A copy leaves the calendar the next new event picks alone.
            try await soil.createEvent(copy, in: target, remember: false)
        } catch {
            return failed(error, verb: "duplicate")
        }
        let id = "\(item.account)/\(copy.uid)"
        toasts.show(Undoable(message: EventEditText.duplicated(item.title)) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                guard let made = self.currentEvent(id) else { return self.failed(SourceError.unreadable("event"), verb: "delete") }
                do {
                    _ = try await soil.deleteEvent(made)
                } catch {
                    self.failed(error, verb: "delete")
                }
            }
        })
    }

    /// An event as the soil last read it, by id. Undo runs well after the read that followed the
    /// change has reached the store.
    private func currentEvent(_ id: String) -> CalendarEvent? {
        calendarEventsByID[id]
    }

    func failed(_ error: Error, verb: String) {
        toasts.show(Undoable(message: NewEventDraft.failure(error, verb: verb), systemImage: "exclamationmark.triangle"))
    }

    /// How a planted bud stands with its source: its `from-state`, with the last sync this device
    /// made. Nil for a bud that was not planted.
    public func mark(of bud: Bud) -> SourceMark? {
        guard let from = bud.from else { return nil }
        var mark = marks[from] ?? SourceMark()
        if let state = SourceMark(fromState: bud.fromState) {
            mark.status = state.status
            mark.at = state.at
        }
        return mark
    }

    /// What each planted item showed at its source the last time this device looked, by `from` key.
    private var lastSeen: [String: SourceSnapshot] = {
        guard let data = UserDefaults.standard.data(forKey: BudStore.lastSeenKey) else { return [:] }
        return (try? JSONDecoder().decode([String: SourceSnapshot].self, from: data)) ?? [:]
    }() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(lastSeen), forKey: Self.lastSeenKey) }
    }
    static let lastSeenKey = "sourceSnapshots"

    /// Brings every planted bud in line with what its source shows now: the fields the source owns
    /// change only when they changed there, and `from-state` says moved, cancelled or gone.
    public func keepLive(_ soil: SourceStore, now: Date? = nil) async {
        guard !keepingLive else { return }
        let now = now ?? self.now
        keepingLive = true
        defer { keepingLive = false }
        let kinds = await soil.holdLeases()
        let all = tree.buds.filter { $0.from != nil }
        // Every device shows the last sync, whichever device ran it.
        for bud in all {
            guard let from = bud.from, let kind = SourceRowText.origin(from).kind, let lease = soil.lastSync(of: kind) else { continue }
            var mark = marks[from] ?? SourceMark()
            mark.synced = lease.synced
            mark.device = lease.name
            marks[from] = mark
        }
        let planted = all.filter { $0.from.flatMap { SourceRowText.origin($0).kind }.map(kinds.contains) ?? false }
        guard !planted.isEmpty else { return }
        let sightings = await soil.sightings(for: planted.map { ($0.from!, $0.when) })
        for bud in planted {
            guard let from = bud.from, let sighting = sightings[from], let kind = SourceRowText.origin(from).kind,
                  let current = tree.bud(bud.id) else { continue }
            let result = LiveRules.changes(for: current, kind: kind, sighting: sighting, last: lastSeen[from], now: now)
            apply(result.changes, to: current)
            if let seen = result.seen, !(lastSeen[from]?.same(as: seen) ?? false) { lastSeen[from] = seen }
            if case .seen(let item) = sighting, let url = item.url { marks[from, default: SourceMark()].url = url }
        }
    }

    private func apply(_ changes: [LiveChange], to bud: Bud) {
        for change in changes {
            switch change {
            case .rename(let title): update(bud.id, text: title, todo: bud.isTodo)
            case .when(let when): setWhen(bud.id, when)
            case .due(let due): setDue(bud.id, due)
            case .body(let body): setBody(bud.id, body)
            case .state(.open):
                if !bud.isTodo { update(bud.id, text: tree.bud(bud.id)?.text ?? bud.text, todo: true) }
                else if bud.isDone { set(.open, on: [bud.id]) }
            case .state:
                if bud.isTodo, !bud.isDone { set(.done, on: [bud.id]) }
            case .mark(let state): setFromState(bud.id, state)
            }
        }
    }

    /// Sets a planted bud's `from-state`, here and in the vault.
    public func setFromState(_ id: UUID, _ state: String?) {
        commit { tree in
            guard let i = tree.buds.firstIndex(where: { $0.id == id }) else { return }
            tree.buds[i].fromState = state
        }
        write("update \(tree.title(of: id))") { [self] _ in try await edit(id) { try await $0.setFromState($1, state) } }
    }

    /// One root per account, in the order the accounts were connected.
    public func roots(now: Date? = nil) -> [Root] {
        sources.map { Root($0, now: now ?? self.now) }
    }

    /// The undo toast; every undoable change goes through it.
    public let toasts = ToastCenter()
    /// The devices paired with this vault, for Settings.
    public let devices: DeviceStore
    /// The keys this store's window answers to: the app's layout, or one of a test's own, so a
    /// picture of the sheet shows the table's defaults whatever the process's defaults hold.
    public let keys: KeyLayout
    /// The person's choices the store reads, the day's hours among them: the app's, or a test's
    /// own, so a picture of the whole day leaves the process's defaults alone.
    public let flags: Flags

    private let vault: Vault
    /// The last vault write queued; the next one waits for it, so writes land in order.
    private var pending: Task<Void, Never>?
    /// Writes queued and not yet done; the tree reloads only when none is.
    private var inFlight = 0
    /// Counts local changes, so a snapshot taken before one is never applied after it.
    private var generation = 0
    /// Moves with every change to the tree, here or read from the vault: what a view keys a
    /// cache of the tree's reads on.
    public private(set) var treeGeneration = 0
    /// Counts saved lenses kept or let go here, so a read of the vault taken before one is
    /// never applied after it.
    private var lensEdits = 0
    /// The same for the saved views.
    private var viewEdits = 0
    /// The same for the boards' columns and for the panels' layout.
    private var boardEdits = 0
    private var layoutEdits = 0
    /// Saved lenses deleted here whose Undo may still bring them back, the latest last and only
    /// a few, kept up to date with tag renames made since.
    private var deletedLenses: [SavedLens] = []
    static let deletedLensesKept = 5
    private var watch: VaultWatch?
    /// Where the vault keeps each bud. Writes look a path up when they run, after the writes
    /// before them, so a bud planted a moment ago is found where the vault put it.
    private var book = PathBook() {
        didSet { bookEdits += 1 }
    }
    /// Counts changes to the book, so a reload built from a copy taken before one is built again.
    private var bookEdits = 0

    /// A store over a vault. It shows `tree` at once and loads the vault's snapshot over it; the
    /// vault's `watch` reloads it again whenever the vault changes under it. `defaults` is where
    /// this device's own choices go; `agentApps` is what the agent picker finds installed;
    /// `keys` is the layout the window and its sheet read, the app's unless a test brings one;
    /// `flags` the person's choices, the app's unless a test brings its own.
    public init(vault: Vault, tree: Tree = Tree(), devices: DeviceStore? = nil, defaults: UserDefaults = .standard, agentApps: AgentApps = AgentApps(), keys: KeyLayout = Keys.layout, flags: Flags = .shared) {
        self.vault = vault
        self.devices = devices ?? .shared
        self.today = DayPlan.today(self.devices.now(), calendar: self.devices.calendar)
        self.keys = keys
        self.flags = flags
        self.defaults = defaults
        self.agentApps = agentApps
        self.agentChoice = AgentChoice.read(from: defaults, in: agentApps)
        self.pullFromShown = defaults.bool(forKey: Self.pullFromShownKey)
        self.railOpen = defaults.bool(forKey: Self.railOpenKey)
        self.foldedAreas = Set((defaults.stringArray(forKey: Self.foldedAreasKey) ?? []).compactMap(UUID.init))
        self.madeProjects = Set((defaults.stringArray(forKey: Self.madeProjectsKey) ?? []).compactMap(UUID.init))
        self.calendarState = CalendarState.load(from: defaults)
        let tree = Self.normalized(tree)
        self.tree = tree
        var parses = LinkParses()
        self.links = LinkGraph(tree, parsed: &parses)
        self.linkParses = parses
        self.center = rootID
        self.layout = LayoutEngine.layout(of: tree, center: rootID)
        keyFeed = keys.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        flagFeed = self.flags.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        self.devices.onSyncFinished = { [weak self] summary in
            // A sync writes the files itself, which the vault's watch does not report.
            Task { @MainActor in
                await self?.refreshes.run()
                await self?.soil?.reloadShared()
                await self?.reloadTriggers()
                await self?.reloadLayout()
                await self?.reloadBoards()
                await self?.reloadLenses()
                await self?.reloadViews()
            }
            guard let message = DevicesText.arrival(summary) else { return }
            self?.toasts.show(Undoable(message: message, systemImage: "arrow.down.to.line"))
        }
        self.devices.onRotationFinished = { [weak self] result in
            self?.toasts.show(Undoable(message: DevicesText.rotated(result), systemImage: "key"))
        }
        starting = Task { @MainActor [weak self] in
            await self?.reload()
            await self?.reloadTriggers()
            await self?.reloadLayout()
            await self?.reloadBoards()
            await self?.reloadLenses()
            await self?.reloadViews()
            await self?.startWatching()
        }
    }

    /// The store the apps use for now: a memory vault that reads and writes the JSON file, and
    /// starts from the seed world when there is none, told from the device store's clock, so a
    /// picture on a fixed clock shows the same today on every run.
    public convenience init(
        fileURL: URL? = BudStore.defaultFile, devices: DeviceStore? = nil, defaults: UserDefaults = .standard, keys: KeyLayout = Keys.layout, flags: Flags = .shared
    ) {
        var loaded: Tree? = nil
        if let url = fileURL, let data = try? Data(contentsOf: url) {
            loaded = try? JSONDecoder().decode(Tree.self, from: data)
        }
        let tree = loaded ?? Tree.seed(now: (devices ?? .shared).now())
        self.init(vault: MemoryVault(tree: tree, fileURL: fileURL), tree: tree, devices: devices, defaults: defaults, keys: keys, flags: flags)
    }

    /// The tree as a vault would hand it back, so a first picture and a reload agree.
    private static func normalized(_ tree: Tree) -> Tree {
        let seen = Dictionary(tree.trashed.map { ($0.id, $0.at) }, uniquingKeysWith: { first, _ in first })
        return Tree(records: tree.records(), trashedAt: { seen[$0] })
    }

    /// Loads what changed in the vault into the tree: the buds the vault says changed since the
    /// last load, or its whole snapshot when it cannot say. The reading, the tree and its links
    /// are built off the main thread and set here at once. The center stays where it is while
    /// its bud exists; a load that went stale while it was being read is dropped. A reload asked
    /// for while one runs runs once more after it, not once per ask.
    public func reload() async {
        await reloads.run()
    }

    private func reloadOnce() async {
        let started = generation, edits = bookEdits
        let source = self.vault, named = self.book, parsed = linkParses, current = tree, shown = links
        // A write the vault refused since the last tree was set changed nothing there: this read
        // builds the tree again from what the vault holds.
        let asked = refusals
        var before = load
        if asked != rebuilt { before.keepUnshown() }
        let from = before
        let trashedAt = Dictionary(tree.trashed.map { ($0.id, $0.at) }, uniquingKeysWith: { first, _ in first })
        let read = await Task.detached(priority: .userInitiated) { () -> (TreeLoad, TreeLoad.Built)? in
            var next = from
            guard let built = try? await next.read(from: source, book: named, trashedAt: trashedAt, parsed: parsed, current: current, links: shown) else {
                return nil
            }
            return (next, built)
        }.value
        guard let read else { return }
        let built = read.1
        // What the vault holds is kept even when the tree is not set: the next load asks from there.
        load = read.0
        // A write refused while this read ran is not in it: the next read builds again.
        if refusals != rebuilt { load.keepUnshown() }
        guard started == generation, inFlight == 0 else {
            load.keepUnshown()
            return
        }
        // A bud planted while the read ran was learned into the live book after the copy: the
        // tree must name it by the id the book gave it, so it is built again from the live book,
        // reading nothing more from the vault than what changed meanwhile.
        guard edits == bookEdits else {
            load.keepUnshown()
            await reloadOnce()
            return
        }
        rebuilt = asked
        self.book = built.book
        linkParses = built.parsed
        guard built.changed else { return }
        handedLinks = built.links
        tree = built.tree
        dropGoneCenter()
        relayout()
        relight()
        keepOpenedRow()
        followPendingLink()
    }

    /// Waits until the first reads after the store was made are done: the tree from the vault,
    /// the maps beside it and the watch. Launch walks the folder only after them, and a test that
    /// changes the maps beside the tree is not overtaken by them.
    public func started() async {
        await starting?.value
    }

    /// How many refreshes after a change are waiting on the one running, and how many reloads
    /// ran, for a test.
    var refreshesWaiting: Int { refreshes.waiting }
    var reloadRuns: Int { reloads.runs }

    /// After the vault changed under the store: the tree once, then the journal's reads.
    private func refreshAfterChange() async {
        await reload()
        await reloadJournal()
        await reloadShownJournal()
        await rereadPastJournal()
    }

    /// Waits until every queued vault write is done and the tree has reloaded after it.
    /// A write that queues another while it runs is waited for along with the one it queued.
    public func settle() async {
        while let last = pending {
            await last.value
            if pending == last { return }
        }
    }

    private func startWatching() async {
        watch = try? await vault.watch { [weak self] in
            Task { @MainActor in await self?.refreshes.run() }
        }
    }

    /// Runs a vault write after the ones before it, then reloads. `action` names the write, a
    /// verb and what it acts on, for the toast a refusal shows: "Couldn't trash Test: …". After
    /// a refusal the reload that follows builds the tree again, so the view shows what the
    /// vault holds. `landed` runs once the
    /// vault took the write, before the reload: where a toast that offers to take it back goes.
    private func write(
        _ action: String, landed: (@MainActor () -> Void)? = nil, _ operation: @escaping @MainActor (Vault) async throws -> Void
    ) {
        inFlight += 1
        let previous = pending
        pending = Task { @MainActor [self] in
            await previous?.value
            do {
                try await operation(vault)
                inFlight -= 1
                landed?()
            } catch {
                inFlight -= 1
                // Nothing changed in the vault, so the reload must build the tree again from
                // what it holds rather than keep the one on show.
                refusals += 1
                if !(error is Told) {
                    toasts.show(Undoable(message: WriteRefusal.message(action, error), systemImage: "exclamationmark.triangle"))
                }
            }
            await reload()
        }
    }

    /// A refusal the write has told the person about in words of its own: the queue shows no
    /// toast for it.
    private struct Told: Error {}

    /// Runs a write to a map beside the buds after the writes before it. The tree is not
    /// touched, so nothing reloads; `failed` runs in the queue, when the vault refuses it, so
    /// what it queues lands before `settle` returns.
    private func writeBeside(_ operation: @escaping @MainActor (Vault) async throws -> Void, failed: @escaping @MainActor () -> Void) {
        let previous = pending
        pending = Task { @MainActor [self] in
            await previous?.value
            do {
                try await operation(vault)
            } catch {
                failed()
            }
        }
    }

    /// Reads a map beside the buds once the writes queued here have landed and hands it to
    /// `apply`. A read that a change made here overtook, `edits` having moved while it was
    /// read, is read again once that change has landed.
    private func reread(_ map: SharedMap, edits: KeyPath<BudStore, Int>, apply: ([String: String]) -> Void) async {
        while true {
            await settle()
            guard let read = await readBeside(map, edits: edits) else { return }
            if !read.overtaken {
                apply(read.stored)
                return
            }
        }
    }

    /// The same read, queued behind the writes: after a write the vault refused, so the store
    /// is back in step before `settle` returns.
    private func queueReread(_ map: SharedMap, edits: KeyPath<BudStore, Int>, apply: @escaping @MainActor ([String: String]) -> Void) {
        let previous = pending
        pending = Task { @MainActor [self] in
            await previous?.value
            guard let read = await readBeside(map, edits: edits) else { return }
            if read.overtaken {
                queueReread(map, edits: edits, apply: apply)
            } else {
                apply(read.stored)
            }
        }
    }

    /// One read of a map beside the buds, and whether a change made here overtook it while it
    /// was read; nil when the vault could not be read.
    private func readBeside(_ map: SharedMap, edits: KeyPath<BudStore, Int>) async -> (stored: [String: String], overtaken: Bool)? {
        let started = self[keyPath: edits]
        guard let stored = try? await vault.shared(map) else { return nil }
        return (stored, started != self[keyPath: edits])
    }

    /// The path a bud has in the vault right now.
    private func path(_ id: UUID) -> String { book.path(of: id) }

    /// The path a vault knows a parent by: Everything is the top level, nil.
    private func parentPath(_ id: UUID) -> String? {
        if id == rootID { return nil }
        if id == inboxID { return vault.inboxPath }
        if id == archiveID { return vault.archivePath }
        return id == warehouseID ? vault.warehousePath : path(id)
    }

    /// Runs a write to a bud's body or properties, and follows the bud to the file the vault may
    /// have given it.
    private func edit(_ id: UUID, _ operation: (Vault, String) async throws -> Void) async throws {
        let old = path(id)
        try await operation(vault, old)
        book.move(from: old, to: vault.pathAfterEdit(old))
    }

    /// Runs a write that gives a bud a new path, and follows it there. When the vault no longer
    /// knows the path the book has for the bud, the bud is looked for again and the write tried
    /// once more at the path found.
    /// `title` names the bud when the tree no longer holds it.
    private func relocate(_ id: UUID, title: String? = nil, _ operation: (Vault, String) async throws -> String) async throws {
        let old = path(id)
        do {
            let new = try await operation(vault, old)
            book.move(from: old, to: new)
        } catch let error where WriteRefusal.unknownPath(error) {
            guard let found = await refind(id, title: title) else { throw error }
            let new = try await operation(vault, found)
            book.move(from: found, to: new)
        }
    }

    /// Where the vault keeps a bud now that the path the book has for it is gone, as after a
    /// move a sync made that the store has not read yet: the one bud the vault holds under the
    /// same title at a path the book has never seen. The book learns it; nil when there is none,
    /// or more than one.
    private func refind(_ id: UUID, title: String? = nil) async -> String? {
        let title = title ?? tree.bud(id)?.text ?? tree.trashed.lazy.flatMap(\.buds).first { $0.id == id }?.text
        guard let title, let records = try? await vault.snapshot() else { return nil }
        let found = records.filter { $0.title == title && !book.knows($0.path) }
        guard found.count == 1, let path = found.first?.path else { return nil }
        book.learn(id, at: path)
        return path
    }

    nonisolated public static var defaultFile: URL? {
        // tvOS offers no persistent app folder, only Caches, which the system may reclaim.
        #if os(tvOS)
        let home = FileManager.SearchPathDirectory.cachesDirectory
        #else
        let home = FileManager.SearchPathDirectory.applicationSupportDirectory
        #endif
        guard let base = FileManager.default.urls(for: home, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("Bud", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("buds.json")
    }

    public var centerTrail: [UUID] { Array(tree.ancestors(of: center).reversed()) + [center] }

    /// How many days before today a page's Linked from reads the journal.
    public static let linkedJournalDays = 90

    /// Reads the journal of today and the days before for Linked from, once a day, the days side
    /// by side. A day the vault cannot read keeps what was read of it before and leaves the
    /// journal unread, so the next ask reads it again.
    public func readPastJournal() async {
        let today = JournalLine.day(now)
        guard pastJournalRead != today else { return }
        pastJournalRead = today
        await settle()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let dates = (0...Self.linkedJournalDays).compactMap { calendar.date(byAdding: .day, value: -$0, to: now) }
        let vault = self.vault
        let read = await withTaskGroup(of: (String, [JournalLine]?).self) { group in
            for date in dates {
                group.addTask { (JournalLine.day(date), try? await vault.journal(date)) }
            }
            var out: [(String, [JournalLine]?)] = []
            for await day in group { out.append(day) }
            return out
        }
        var out: [String: [JournalLine]] = [:]
        var failed = false
        for (day, lines) in read {
            if let lines {
                if !lines.isEmpty { out[day] = lines }
            } else {
                failed = true
                if let known = pastJournal[day] { out[day] = known }
            }
        }
        pastJournal = out
        if failed, pastJournalRead == today { pastJournalRead = nil }
    }

    /// Reads the journal for Linked from again after the vault changed or a sync wrote to it,
    /// when it has been read before.
    private func rereadPastJournal() async {
        guard pastJournalRead != nil else { return }
        pastJournalRead = nil
        await readPastJournal()
    }

    /// Every page and journal line that links to a page: today's journal as it shows when the
    /// day page has read it, every other day as last read.
    public func linkedFrom(_ id: UUID) -> [LinkedLine] {
        if let known = linkedCache[id] { return known }
        var days = pastJournal
        if let journalDate { days[JournalLine.day(journalDate)] = journal }
        let found = tree.linkedFrom(id, journal: days)
        linkedCache[id] = found
        return found
    }

    /// The bud's file as the vault holds it, once the writes before have landed. Nil for a bud
    /// the vault does not know.
    public func fileText(of id: UUID) async -> String? {
        await pending?.value
        return try? await vault.text(path(id))
    }

    /// Posted by a Settings window that has no store of its own (the Mac's ⌘,); `userInfo["sample"]`
    /// says whether to start from the sample world. The root view performs it on its store.
    public static let freshStartRequested = Notification.Name("BudStore.freshStartRequested")

    /// Erases every bud on this device, the Trash included, and starts over: empty, or with the
    /// sample world. Not undoable: the dialog asks first. Other devices keep what they hold.
    public func freshStart(sample: Bool) {
        let fresh = Self.normalized(sample ? Tree.seed(now: now) : Tree())
        modal = nil
        lens = nil
        place = nil
        savedLens = nil
        savedView = nil
        center = rootID
        commit { $0 = fresh }
        write("start over") { [self] vault in
            let planted = try await vault.reset(to: fresh.records())
            book = PathBook()
            for (record, path) in planted { book.learn(Bud.id(forPath: record), at: path) }
        }
        toasts.show(Undoable(message: sample ? "Started over with the sample vault" : "Started over", systemImage: "sparkles"))
    }

    /// The open to-do to do next inside the current bud, or, when it has none, the next one
    /// anywhere, marked as elsewhere. Nil when nothing is open at all.
    public var nextStep: (bud: Bud, elsewhere: Bool)? {
        if let here = tree.nextStep(under: center) { return (here, false) }
        if let anywhere = tree.nextStep(under: rootID) { return (anywhere, true) }
        return nil
    }

    /// Plants a bud under a parent and offers to take it back, saying so with `message`, else
    /// where it was planted. A blank line plants nothing.
    @discardableResult
    public func add(_ text: String, todo: Bool, under parent: UUID, message: String? = nil) -> Bud? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        var planted: Bud?
        commit { planted = $0.add(line, todo: todo, under: parent, created: now) }
        guard let planted else { return nil }
        let id = planted.id
        // A level put in order by hand all through stays so: the new bud takes the next number
        // there, and no other file changes. Anywhere else it has none and sorts by name.
        let level = planted.order == nil ? nil : tree.numbered(under: parent)
        write("plant \(line)") { [self] vault in
            let path = try await vault.create(
                parent: parentPath(parent), title: line, kind: todo ? .todo : .note, source: nil, preferredPath: id.uuidString
            )
            book.learn(id, at: path)
            if let level { try await reorder(level, under: parent) }
        }
        lastPlanted = Planted(id: id, at: now)
        toasts.show(Undoable(message: message ?? "Planted under \(tree.title(of: parent))") { [weak self] in
            Task { @MainActor in self?.remove(id) }
        })
        return planted
    }

    /// One line to where it belongs: the Inbox from the TV's add (a capture, a note, with its
    /// source), or under the bud on screen, Everything included (a bud of the kind asked for).
    @discardableResult
    public func plant(_ text: String, todo: Bool, at target: PlantTarget, source: String = BudStore.platformSource) -> Bud? {
        switch target {
        case .inbox: return capture(text, source: source)
        case .under(let parent): return add(text, todo: todo, under: parent)
        }
    }

    /// Plants a source item where it was dropped, as a bud carrying its `from` key, and offers to
    /// take it back. An item planted before is not planted twice: the canvas goes to its bud.
    @discardableResult
    public func plant(_ item: SourceItem, from account: SourceAccount, at target: PlantTarget) -> Bud {
        let key = account.kind.key(item.id)
        if let bud = tree.planted(from: key) {
            if bud.parent == inboxID { inboxOpen = true } else { center = bud.parent }
            lastPlanted = Planted(id: bud.id, at: now)
            toasts.show(Undoable(message: "Already planted in \(tree.title(of: bud.parent))", systemImage: "leaf"))
            return bud
        }
        let parent: UUID
        switch target {
        case .inbox: parent = inboxID
        case .under(let id): parent = id
        }
        var planted = Bud(text: item.title)
        commit { planted = $0.plant(item.title, todo: item.todo, under: parent, from: key, created: now) }
        let id = planted.id
        write("plant \(item.title)") { [self] vault in
            let planting = try await vault.plant(
                parent: parentPath(parent), title: item.title, kind: item.todo ? .todo : .note, from: key,
                preferredPath: id.uuidString
            )
            book.learn(id, at: planting.path)
        }
        // A calendar owns the event's day: the bud starts with it.
        if account.kind == .calendar, let date = item.date { setWhen(id, date) }
        // Linear, GitHub and ClickUp own the body: the team or list and state, or the repository
        // and kind. Linear and ClickUp own the due date too.
        if account.kind == .linear || account.kind == .github || account.kind == .clickup {
            if account.kind == .linear || account.kind == .clickup, let date = item.date { setDue(id, date) }
            if let detail = item.detail { setBody(id, detail) }
        }
        lastSeen[key] = SourceSnapshot(item, kind: account.kind, at: now)
        lastPlanted = Planted(id: id, at: now)
        toasts.show(Undoable(message: "Planted in \(tree.title(of: parent)), from \(account.name)") { [weak self] in
            Task { @MainActor in self?.remove(id) }
        })
        return planted
    }

    /// What a person calls this device: "Mac", "iPad", "iPhone" or "TV".
    nonisolated public static var deviceName: String { CaptureSource.deviceName(platformSource) }

    /// The word a capture carries for the device it was made on.
    nonisolated public static var platformSource: String {
        #if os(macOS)
        return "mac"
        #elseif os(tvOS)
        return "tv"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        #endif
    }

    /// Captures one line into the Inbox, a note or an open to-do, with its `body` and `when` in
    /// the same write, and offers to take it back, saying so with `message`; a nil message
    /// captures quietly. `created` is the moment the line was made elsewhere, nil for now; `id`
    /// the bud's, when the line brings one; `landed` runs once the vault has taken it. A blank
    /// line, or an id the tree holds, captures nothing.
    @discardableResult
    public func capture(
        _ text: String, source: String = BudStore.platformSource, todo: Bool = false, created: Date? = nil,
        body: String = "", when: Date? = nil, message: String? = CaptureRelay.Landing.inbox.message, id: UUID? = nil,
        landed: (@MainActor () -> Void)? = nil
    ) -> Bud? {
        dayChanged()
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, id.map({ tree.bud($0) == nil }) ?? true else { return nil }
        var captured: Bud?
        commit { captured = $0.capture(line, source: source, todo: todo, created: created ?? now, id: id ?? UUID(), body: body, when: when) }
        guard let captured else { return nil }
        let id = captured.id
        write("capture \(line)", landed: landed) { [self] vault in
            let path = try await vault.create(
                parent: vault.inboxPath, title: line, kind: todo ? .todo : .note, source: source, created: created,
                preferredPath: id.uuidString
            )
            book.learn(id, at: path)
            guard when != nil || !body.isEmpty else { return }
            try await edit(id) { vault, path in
                if let when { try await vault.setWhen(path, when) }
                if !body.isEmpty { try await vault.setBody(path, body) }
            }
        }
        lastPlanted = Planted(id: id, at: now)
        if let message {
            toasts.show(Undoable(message: message) { [weak self] in
                Task { @MainActor in self?.remove(id) }
            })
        }
        return captured
    }

    /// A line from the watch: an open to-do in the Inbox with no `when`, carrying the watch's
    /// word, the instant it was said and the line's id. The toast shows only when `announce`, as
    /// when the app is in front; `landed` runs once the vault has taken the line, and never when
    /// it refuses.
    @discardableResult
    public func capture(_ line: WatchLine, announce: Bool, landed: (@MainActor () -> Void)? = nil) -> Bud? {
        capture(
            line.text, source: WatchLine.source, todo: true, created: line.at,
            message: announce ? CaptureRelay.Landing.inbox.message : nil, id: line.id, landed: landed
        )
    }

    /// A line from the ⌥Space panel or the capture sheet, where it asked to land: an open to-do
    /// in the Inbox with no `when`, a to-do with `when` today, either with its device word and
    /// the app it came from in the body; or a journal line that names the app it came from.
    /// Each offers to take it back.
    @discardableResult
    public func capture(_ line: CaptureRelay.Line) -> Bud? {
        dayChanged()
        let resolved = line.resolved
        guard !resolved.text.isEmpty else { return nil }
        guard resolved.landing != .journal else {
            let text = line.from.map { "\(resolved.text) (from \($0))" } ?? resolved.text
            guard let written = addJournalLine(text) else { return nil }
            toasts.show(Undoable(message: resolved.landing.message) { [weak self] in
                Task { @MainActor in self?.removeJournalLine(written.line, on: written.date) }
            })
            return nil
        }
        return capture(
            resolved.text, source: line.source, todo: true, body: line.body,
            when: resolved.landing == .today ? self.today : nil, message: resolved.landing.message
        )
    }

    // MARK: Today's journal

    /// Moves the store on to the day it is now when midnight passed since it last looked: the
    /// day page, the rail and the calendar's today move with `today`, the day's caches go, the
    /// lens asks again, and the journal on show is the new day's, read again from the vault.
    /// Called at midnight, on waking and when the window comes back, and first by every action
    /// that stamps or judges a day, so the store catches up on its own; on the same day it only
    /// reads the clock.
    public func dayChanged() {
        let moment = now
        let day = DayPlan.today(moment, calendar: calendar)
        guard day != today else { return }
        today = day
        dayLagAsked = false
        if shownStart == day { shownStart = nil }
        if railStart == day { railStart = nil }
        dayCache = nil
        railCache = nil
        pullCache = nil
        refreshLens()
        // A read still on its way for the day before is overtaken, so it reads again.
        journalEdits += 1
        if !journalShows(moment) { (journal, journalDate) = ([], moment) }
        Task { @MainActor [weak self] in await self?.reloadJournal() }
    }

    /// Reads today's journal at once. Only when a journal write of this store is queued, or a
    /// change made here overtook the read, does it wait for the writes to land and read again;
    /// any other write queued does not hold it. A read the vault refuses keeps the lines and
    /// says so.
    public func reloadJournal() async {
        while true {
            let started = journalEdits, moment = now
            let lines: [JournalLine]
            do {
                lines = try await vault.journal(moment)
            } catch {
                toasts.show(Undoable(message: "Couldn't read today's journal", systemImage: "exclamationmark.triangle"))
                return
            }
            guard started == journalEdits, journalWrites == 0 else {
                await settle()
                continue
            }
            (journal, journalDate) = (lines, moment)
            return
        }
    }

    /// The journal the day page shows on today: `journal` when it was read for the shown day,
    /// else nothing until it is read again, so a line never shows under another day.
    public var journalOnShownDay: [JournalLine] { journalShows(shownDay) ? journal : [] }

    /// Queues a write to the journal and counts it until it is done, so `reloadJournal` knows
    /// to wait for it.
    private func writeJournal(_ operation: @escaping @MainActor (Vault) async throws -> Void, failed: @escaping @MainActor () -> Void) {
        journalWrites += 1
        writeBeside({ [self] vault in
            defer { journalWrites -= 1 }
            try await operation(vault)
        }, failed: failed)
    }

    /// Reads the shown day's journal when it is a past day; a future day has none yet, and
    /// today's is `journal`. A read the vault refuses leaves the page empty and says so.
    public func reloadShownJournal() async {
        guard let day = shownStart, shownKind == .past else {
            shownJournal = []
            return
        }
        do {
            let lines = try await vault.journal(day)
            if shownStart == day { shownJournal = lines }
        } catch {
            toasts.show(Undoable(message: "Couldn't read that day's journal", systemImage: "exclamationmark.triangle"))
        }
    }

    /// Writes a line into today's journal with the time it is now. It shows at once and goes
    /// again, with a toast, when the vault refuses it. Blank text writes nothing. Returns the
    /// line and the day it was written on.
    @discardableResult
    public func addJournalLine(_ text: String) -> (line: JournalLine, date: Date)? {
        dayChanged()
        guard let clean = JournalLine.clean(text) else { return nil }
        let moment = now
        let line = JournalLine(time: JournalLine.time(moment), text: clean)
        if !journalShows(moment) { (journal, journalDate) = ([], moment) }
        journal.append(line)
        journalEdits += 1
        writeJournal({ vault in _ = try await vault.addJournalLine(clean, at: moment) }, failed: { [self] in
            dropJournalLine(line, on: moment)
            toasts.show(Undoable(message: "Couldn't write to the journal", systemImage: "exclamationmark.triangle"))
        })
        return (line, moment)
    }

    /// Takes a line out of the journal of the day `date` falls on. A removal the vault refuses
    /// puts the line back and says so.
    public func removeJournalLine(_ line: JournalLine, on date: Date) {
        let index = dropJournalLine(line, on: date)
        writeJournal({ vault in try await vault.removeJournalLine(line, on: date) }, failed: { [self] in
            restoreJournalLine(line, at: index, on: date)
            toasts.show(Undoable(message: "Couldn't take the line out of the journal", systemImage: "exclamationmark.triangle"))
        })
    }

    /// Makes a line of the journal on show a to-do on today's page and takes the line out of
    /// its own day. A removal the vault refuses takes the to-do back and keeps the line, so the
    /// two never both stay.
    @discardableResult
    public func makeTodo(from line: JournalLine) -> Bud? {
        dayChanged()
        let date = journalDate ?? now
        guard let bud = addToday(line.text) else { return nil }
        let index = dropJournalLine(line, on: date)
        writeJournal({ vault in try await vault.removeJournalLine(line, on: date) }, failed: { [self] in
            remove(bud.id)
            restoreJournalLine(line, at: index, on: date)
            toasts.show(Undoable(message: "Couldn't make the line a to-do", systemImage: "exclamationmark.triangle"))
        })
        return bud
    }

    /// Takes the last copy of `line` out of the journal on show when it shows that day; returns
    /// where it was.
    @discardableResult
    private func dropJournalLine(_ line: JournalLine, on date: Date) -> Int? {
        journalEdits += 1
        guard journalShows(date), let index = journal.lastIndex(of: line) else { return nil }
        journal.remove(at: index)
        return index
    }

    /// Whether the journal on show is the day `date` falls on.
    private func journalShows(_ date: Date) -> Bool {
        journalDate.map { calendar.isDate($0, inSameDayAs: date) } ?? false
    }

    private func restoreJournalLine(_ line: JournalLine, at index: Int?, on date: Date) {
        journalEdits += 1
        guard let index, journalShows(date) else { return }
        journal.insert(line, at: min(index, journal.count))
    }

    /// Whether `place` takes `id` dropped on it: not where it is already, not under itself, never
    /// an area.
    public func takes(_ id: UUID, into place: UUID) -> Bool {
        BudDrag.action(for: id, on: .into(place), in: tree, today: today, calendar: calendar) != nil
    }

    /// Whether the Inbox's row takes `id`: a bud not there yet, or a to-do there with a day to
    /// take off. Never a row of the sidebar, an area or a project: a reorder of the sidebar that
    /// overshoots files nothing.
    public func takesIntoInbox(_ id: UUID) -> Bool {
        guard let bud = tree.bud(id), !BudDrag.isArea(bud), !isSidebarRow(id) else { return false }
        return bud.parent != inboxID || (bud.isTodo && bud.when != nil)
    }

    /// A bud dropped on the Inbox's row: moved right into the Inbox and, a to-do, its `when`
    /// taken off, so it lands on the Inbox's page; once the vault has taken the move, offers to
    /// put both back. False when it is there already, or the tree refuses the move.
    @discardableResult
    public func fileInInbox(_ id: UUID) -> Bool {
        guard takesIntoInbox(id), let bud = tree.bud(id) else { return false }
        let clears = bud.isTodo && bud.when != nil
        let (from, when) = (bud.parent, bud.when)
        let offerBack: @MainActor () -> Void = { [self] in
            toasts.show(Undoable(message: "Moved to the Inbox") { [weak self] in
                Task { @MainActor in
                    if from != inboxID { self?.put(id, under: from) }
                    if clears { self?.setWhen(id, when) }
                }
            })
        }
        if from != inboxID {
            guard put(id, under: inboxID, landed: offerBack) else { return false }
            if clears { setWhen(id, nil) }
        } else {
            setWhen(id, nil)
            offerBack()
        }
        return true
    }

    /// Gives a bud and its branch a new parent and, once the vault has taken the move, offers to
    /// move it back. A move the tree refuses (under itself or its own descendant) does nothing
    /// and says nothing; one the vault refuses says why instead.
    @discardableResult
    public func move(_ id: UUID, under parent: UUID) -> Bool {
        guard let from = tree.bud(id)?.parent else { return false }
        let title = tree.title(of: parent)
        return put(id, under: parent) { [self] in
            toasts.show(Undoable(message: "Moved to \(title)") { [weak self] in
                Task { @MainActor in self?.put(id, under: from) }
            })
        }
    }

    /// The move itself, without a toast; `landed` runs once the vault has taken it.
    @discardableResult
    private func put(_ id: UUID, under parent: UUID, landed: (@MainActor () -> Void)? = nil) -> Bool {
        var moved = false
        var close: ChapterCloses.Close?
        let numberedBefore = tree.bud(id)?.order != nil
        dayChanged()
        let fresh = ChapterCloses.Close(closed: today, area: area(of: id))
        commit { tree in
            let wasAtTop = tree.bud(id)?.parent == rootID
            moved = tree.move(id, under: parent)
            guard moved, let bud = tree.bud(id) else { return }
            // Off the top level a bud is no finished chapter: its close is kept for the way back.
            // A done bud that comes to the top level is one, with the close it had, if any.
            var changed = false
            if parent != rootID {
                changed = chapterCloses.lift(id, in: &tree)
            } else if !wasAtTop, bud.isDone {
                changed = chapterCloses.land(id, in: &tree, fresh: fresh)
            }
            if changed, let now = tree.bud(id) { close = ChapterCloses.Close(closed: now.closed, area: now.closedFrom) }
        }
        guard moved else { return false }
        let closeNow = close
        // The bud takes its place in the new level: the next number in one put in order by
        // hand all through, else none, where the number it carried would put it first.
        let level = tree.bud(id)?.order == nil ? nil : tree.numbered(under: parent)
        write("move \(tree.title(of: id))", landed: landed) { [self] vault in
            let up = parentPath(parent)
            try await relocate(id) { try await $0.move($1, to: up) }
            if let level {
                try await reorder(level, under: parent)
            } else if numberedBefore {
                try await vault.clearOrder(under: up, only: [path(id)])
            }
            if let closeNow { try await writeClosed(id, closeNow.closed, from: closeNow.area) }
        }
        return true
    }

    /// A new title rewrites the links it would break, and offers to take both back. The bodies
    /// are written only once the vault has taken the new title; `refused` runs when it does not.
    public func update(_ id: UUID, text: String, todo: Bool, refused: (@MainActor () -> Void)? = nil) {
        guard let before = tree.bud(id) else { return }
        retitle(id, text: text, todo: todo, emoji: before.emoji, refused: refused)
    }

    /// The one write that renames a bud: its title, its state and its own emoji, then the links
    /// the new title would break. `refused` runs when the vault refuses the title, which the
    /// reload then puts back; links it could not rewrite after that are said in a toast of their
    /// own, and the new title stays.
    private func retitle(_ id: UUID, text: String, todo: Bool, emoji: String?, refused: (@MainActor () -> Void)?) {
        guard let before = tree.bud(id) else { return }
        let relinked = text != before.text ? tree.relinked(renaming: id, to: text) : [:]
        let bodies = relinked.keys.reduce(into: [UUID: String]()) { $0[$1] = tree.bud($1)?.body }
        commit { tree in
            tree.update(id, text: text, todo: todo)
            if emoji != before.emoji { tree.setEmoji(id, emoji) }
            for (other, body) in relinked { tree.setBody(other, body) }
        }
        write("rename \(before.text)") { [self] vault in
            if text != before.text {
                do {
                    try await relocate(id) { try await $0.rename($1, to: text) }
                } catch {
                    guard let refused else { throw error }
                    refused()
                    throw Told()
                }
            }
            if emoji != before.emoji { try await edit(id) { try await $0.setEmoji($1, emoji) } }
            if todo, before.state == nil { try await edit(id) { try await $0.setState($1, .open) } }
            if !todo, before.state != nil { try await edit(id) { try await $0.setState($1, nil) } }
            var missed = 0
            for (other, body) in relinked {
                do { try await edit(other) { try await $0.setBody($1, body) } } catch { missed += 1 }
            }
            if missed > 0 {
                toasts.show(Undoable(
                    message: missed == 1 ? "Renamed, but 1 link could not be updated" : "Renamed, but \(missed) links could not be updated",
                    systemImage: "exclamationmark.triangle"))
            }
        }
        guard !relinked.isEmpty else { return }
        let count = relinked.count
        toasts.show(Undoable(message: count == 1 ? "Updated links in 1 bud" : "Updated links in \(count) buds", systemImage: "link") {
            [weak self] in
            Task { @MainActor in self?.undoRename(id, from: text, to: before.text, relinked: relinked, bodies: bodies) }
        })
    }

    /// Renames a bud from its page's title. An emoji the name starts with becomes its own
    /// emoji; an empty name or the one it shows changes nothing. Returns whether the rename went
    /// to the vault.
    @discardableResult
    public func rename(_ id: UUID, to name: String) -> Bool {
        guard let bud = tree.bud(id), let named = AreaRow.renamed(bud, to: name) else { return false }
        return rename(id, text: named.text, emoji: named.emoji)
    }

    /// An area's or a folder's own emoji from its page, nil to clear it; one its name starts with
    /// leaves the name, so the bud carries one emoji in one place.
    public func pickEmoji(_ id: UUID, _ emoji: String?) {
        guard let bud = tree.bud(id), let picked = AreaRow.picking(emoji, on: bud) else { return }
        rename(id, text: picked.text, emoji: picked.emoji)
    }

    /// Every rename from a page: a title a bud beside it already has, or one the vault
    /// refuses, keeps the old name and says so. A rename with no links to rewrite offers its own
    /// Undo.
    @discardableResult
    private func rename(_ id: UUID, text: String, emoji: String?) -> Bool {
        guard let bud = tree.bud(id), text != bud.text || emoji != bud.emoji else { return false }
        let shown = AreaRow(bud).name
        if text != bud.text, tree.sibling(of: id, named: text) != nil {
            toasts.show(Undoable(message: "“\(text)” is already there", systemImage: "exclamationmark.triangle"))
            return false
        }
        let before = toasts.current?.id
        retitle(id, text: text, todo: bud.isTodo, emoji: emoji) { [weak self] in
            self?.toasts.show(Undoable(message: "Could not rename “\(shown)”", systemImage: "exclamationmark.triangle"))
        }
        // The links' toast takes the rename back with them; without one, this one does.
        if text != bud.text, toasts.current?.id == before {
            toasts.show(Undoable(message: "Renamed to “\(text)”", systemImage: "pencil") { [weak self] in
                Task { @MainActor in
                    guard let self, let now = self.tree.bud(id), now.text == text else { return }
                    self.retitle(id, text: bud.text, todo: now.isTodo, emoji: bud.emoji, refused: nil)
                }
            })
        }
        return true
    }

    /// Adds an area under the root as a folder, `addFolder`'s way, so the vault itself keeps it
    /// an area while it holds nothing, and opens its page with its name ready to type over. A
    /// name taken at the top gets a number. Returns the area at once where the vault keeps no
    /// folders; on disk it opens once the vault reads the folder back, and nil comes back.
    @discardableResult
    public func addArea() -> Bud? {
        let taken = Set(tree.children(of: rootID).map(\.text))
        let name = (["New area"] + (2...99).map { "New area \($0)" }).first { !taken.contains($0) } ?? "New area"
        return addFolder(name, under: rootID) { [weak self] in self?.rename(page: $0) }
    }

    /// Adds a project under an area, or under the root for one in no area, and opens its page
    /// with its name ready to type over. It shows on the sidebar at once; its first to-do inside
    /// makes it a project for good.
    @discardableResult
    public func addProject(under parent: UUID) -> Bud? {
        guard let project = add("New project", todo: true, under: parent) else { return nil }
        madeProjects.insert(project.id)
        // Its area shows its projects, so the row lit is one the sidebar draws.
        foldedAreas.remove(parent)
        rename(page: project.id)
        return project
    }

    /// What `id` opens as, from the tree and what the vault read of it: the one rule the pages
    /// route by.
    public func pageKind(_ id: UUID) -> PageKind? {
        PageKind.of(id, in: tree, isFolder: isFolder, isProject: isProject, folders: madeFolders)
    }

    /// The loose projects and each area with its projects, read once, the projects through
    /// `isProject` and its cache. A draw of the sidebar reads it once.
    public var sidebarSections: SidebarSections {
        SidebarItem.sections(in: tree, folders: madeFolders) { [self] in isProject($0.id) }
    }

    /// The sidebar's rows as it draws them now, the projects of a folded area left out.
    public var sidebarItems: [SidebarItem] {
        sidebarSections.items(folded: foldedAreas)
    }

    /// The areas, as the sidebar lists them: the one rule every list of areas takes.
    public var areas: [AreaRow] {
        SidebarItem.areas(in: tree, folders: madeFolders)
    }

    /// Folds an area's projects away under its row, or shows them again.
    public func toggleFold(_ area: UUID) {
        if foldedAreas.contains(area) { foldedAreas.remove(area) } else { foldedAreas.insert(area) }
    }

    /// Opens the bud's own page the way the app opens it, with its name field focused: an area
    /// its row, a folder or a document as Files opens it, a project over the row open now. The
    /// page takes `naming` when it shows; the rename itself is `rename(_:to:)`.
    public func rename(page id: UUID) {
        guard openPage(id) else { return }
        naming = id
    }

    /// Opens the bud's own page the way the app opens it, by `pageKind`: an area its row, a
    /// project over the row open now, a folder or a document as Files opens it. False for a bud
    /// with no page.
    @discardableResult
    public func openPage(_ id: UUID) -> Bool {
        switch pageKind(id) {
        case .area: show(.area(id))
        case .project:
            // A project with a row of its own opens under it, lit.
            if dayFace, sidebarSections.items().contains(.project(id)) { show(.project(id)) } else { openProject(id) }
        case .folder, .document: openAsFile(id)
        case nil: return false
        }
        return true
    }

    /// Opens what a to-do links to in the vault: the bud a `[[link]]` or a path names, as its
    /// page, or through Go anywhere's way for one in the Inbox or the Warehouse; else a file on
    /// disk, in the app the Mac picks for it or in a preview on iPhone and iPad. The row, the
    /// card and a block's Open all come here. False when it leads nowhere; a web link is never
    /// one of these and opens in the browser.
    @discardableResult
    public func open(_ link: TimeFor) -> Bool {
        let landing: LinkLanding?
        switch link {
        case .bud(let id): landing = tree.bud(id) == nil ? nil : .bud(id)
        case .file(let path): landing = tree.landing(path, places: vaultPlaces)
        }
        switch landing {
        case .bud(let id)?:
            guard id != rootID else { return false }
            let ancestors = tree.ancestors(of: id)
            if ancestors.contains(inboxID) || ancestors.contains(warehouseID) { go(to: id, inFiles: true) } else { openPage(id) }
            return true
        case .file(let url)?:
            #if os(macOS)
            return NSWorkspace.shared.open(url)
            #elseif os(iOS)
            previewing = url
            return true
            #else
            return false
            #endif
        case nil:
            return false
        }
    }

    /// What a link's path is read against here: the vault's folder, where the vault keeps each
    /// bud, and the files on disk.
    var vaultPlaces: VaultPlaces {
        let book = book
        return VaultPlaces(
            folder: vault.vaultFolder, bud: { book.id(for: $0) },
            exists: { FileManager.default.fileExists(atPath: $0.path) })
    }

    /// Takes a rename back, and the links it rewrote, where nothing has changed them since.
    private func undoRename(_ id: UUID, from title: String, to old: String, relinked: [UUID: String], bodies: [UUID: String]) {
        guard let now = tree.bud(id), now.text == title else { return }
        let restore = bodies.filter { tree.bud($0.key)?.body == relinked[$0.key] }
        commit { tree in
            tree.update(id, text: old, todo: now.isTodo)
            for (other, body) in restore { tree.setBody(other, body) }
        }
        write("rename \(title) back") { [self] _ in
            try await relocate(id) { try await $0.rename($1, to: old) }
            for (other, body) in restore { try await edit(other) { try await $0.setBody($1, body) } }
        }
    }

    /// Sets the state of each bud, here and in the vault. A thread at the top level that closes
    /// is a finished chapter: it gets back the close a reopen took off it, or keeps the one it
    /// carries, else today and no area; `filed`, from Archive, gives it a new close. One that
    /// reopens gives its close up, kept for the Undo that closes it again.
    private func set(_ state: BudState, on ids: [UUID], filed: ChapterCloses.Close? = nil) {
        var chapters: [(id: UUID, closed: Date?, area: UUID?)] = []
        dayChanged()
        let fresh = filed ?? ChapterCloses.Close(closed: today, area: nil)
        commit { tree in
            for id in ids {
                guard let i = tree.buds.firstIndex(where: { $0.id == id }), let was = tree.buds[i].state else { continue }
                tree.buds[i].state = state
                guard tree.buds[i].parent == rootID, was != state else { continue }
                let changed = state == .done
                    ? chapterCloses.land(id, in: &tree, fresh: fresh, renew: filed != nil)
                    : chapterCloses.lift(id, in: &tree)
                guard changed, let bud = tree.bud(id) else { continue }
                chapters.append((id: id, closed: bud.closed, area: bud.closedFrom))
            }
        }
        let closes = chapters
        let named = ids.count == 1 ? tree.title(of: ids[0]) : "\(ids.count) buds"
        write("mark \(named) \(state == .done ? "done" : "open")") { [self] _ in
            for id in ids { try await edit(id) { try await $0.setState($1, state) } }
            for chapter in closes { try await writeClosed(chapter.id, chapter.closed, from: chapter.area) }
        }
    }

    /// Writes a finished chapter's close day and the area it left, by the path the area has now.
    private func writeClosed(_ id: UUID, _ closed: Date?, from area: UUID?) async throws {
        let up = area.flatMap { parentPath($0) }
        try await edit(id) { try await $0.setClosed($1, closed, from: up) }
    }

    /// The area a bud sits in: its top ancestor under Everything, nil at the top level or in the
    /// Inbox or the Warehouse.
    private func area(of id: UUID) -> UUID? {
        guard let top = tree.ancestors(of: id).last(where: { $0 != rootID }), top != inboxID, top != warehouseID,
              let bud = tree.bud(top), bud.parent == rootID, !bud.isDone else { return nil }
        return top
    }

    /// Whether a bud is a finished chapter: a closed thread at the top level, in the Archive.
    public func isFinishedChapter(_ id: UUID) -> Bool {
        guard let bud = tree.bud(id) else { return false }
        return bud.isDone && bud.parent == rootID
    }

    /// Reopens a finished chapter in the area it left, when that area is still open; else at the
    /// top level, where it is an area again. Every reopen of a chapter comes here. Undo closes it
    /// again with the close it had.
    public func reopenFromArchive(_ id: UUID) {
        guard let bud = tree.bud(id), isFinishedChapter(id) else { return }
        let area = tree.closedArea(of: id)
        set(.open, on: [id])
        if let area { put(id, under: area.id) }
        toasts.show(Undoable(message: area.map { "Reopened \(bud.text) in \(AreaRow($0).name)" } ?? "Reopened \(bud.text)") {
            [weak self] in
            Task { @MainActor in
                if area != nil { self?.put(id, under: rootID) }
                self?.set(.done, on: [id])
            }
        })
    }

    /// What every checkbox calls. A done to-do reopens at once; an open to-do with nothing open
    /// inside closes at once; one with open to-dos inside asks first, through the Close branch
    /// dialog, since closing never cascades on its own.
    public func tick(_ id: UUID) {
        guard let bud = tree.bud(id), bud.isTodo else { return }
        if isFinishedChapter(id) {
            reopenFromArchive(id)
        } else if bud.isDone {
            set(.open, on: [id])
        } else if tree.openCount(under: id) > 0 {
            modal = .closeBranch(id: id)
        } else {
            close(id, cascade: false)
        }
    }

    /// Closes a to-do, and with `cascade` every open to-do under it, and offers to take it back:
    /// Undo reopens exactly the ones that changed.
    public func close(_ id: UUID, cascade: Bool) {
        let title = tree.title(of: id)
        var changed: [UUID] = []
        var closed = tree
        changed = closed.close(id, cascade: cascade)
        guard !changed.isEmpty else { return }
        set(.done, on: changed)
        let inside = changed.count - 1
        let message = inside == 0 ? "Closed \(title)" : "Closed \(title) and \(inside) inside"
        toasts.show(Undoable(message: message) { [weak self] in
            Task { @MainActor in self?.set(.open, on: changed) }
        })
    }

    public func toggle(_ id: UUID) {
        guard let state = tree.bud(id)?.state else { return }
        if isFinishedChapter(id) { return reopenFromArchive(id) }
        set(state == .done ? .open : .done, on: [id])
    }

    public func setBody(_ id: UUID, _ body: String) {
        commit { $0.setBody(id, body) }
        write("save \(tree.title(of: id))") { [self] _ in try await edit(id) { try await $0.setBody($1, body) } }
    }

    public func setWhen(_ id: UUID, _ when: Date?) { setWhen(id, when, landed: nil) }

    /// `when`, and `landed` once the vault has taken it.
    func setWhen(_ id: UUID, _ when: Date?, landed: (@MainActor () -> Void)?) {
        commit { $0.setWhen(id, when) }
        write("schedule \(tree.title(of: id))", landed: landed) { [self] _ in try await edit(id) { try await $0.setWhen($1, when) } }
    }

    public func setDue(_ id: UUID, _ due: Date?) {
        commit { $0.setDue(id, due) }
        write("set the deadline of \(tree.title(of: id))") { [self] _ in try await edit(id) { try await $0.setDue($1, due) } }
    }

    public func setPinned(_ id: UUID, _ pinned: Bool) {
        commit { $0.setPinned(id, pinned) }
        write("\(pinned ? "pin" : "unpin") \(tree.title(of: id))") { [self] _ in try await edit(id) { try await $0.setPinned($1, pinned) } }
    }

    /// One emoji before the bud's name; nil or an empty text clears it. A text that is not one
    /// emoji changes nothing.
    public func setEmoji(_ id: UUID, _ emoji: String?) {
        let emoji = emoji.flatMap { $0.isEmpty ? nil : $0 }
        guard emoji.map(BudEmoji.isOne) ?? true else { return }
        commit { $0.setEmoji(id, emoji) }
        write("set the emoji of \(tree.title(of: id))") { [self] _ in try await edit(id) { try await $0.setEmoji($1, emoji) } }
    }

    /// How long the bud takes, in minutes; nil clears it. A length outside one minute to a week
    /// changes nothing.
    public func setLength(_ id: UUID, _ minutes: Int?) {
        guard minutes.map(BudLength.isValid) ?? true else { return }
        commit { $0.setLength(id, minutes) }
        write("set the length of \(tree.title(of: id))") { [self] _ in try await edit(id) { try await $0.setLength($1, minutes) } }
    }

    /// The day, the time and the length at once, in one write, offering to put both back. A
    /// length outside one minute to a week writes neither.
    public func setWhen(_ id: UUID, _ when: Date?, length minutes: Int?) {
        guard minutes.map(BudLength.isValid) ?? true, let old = tree.bud(id) else { return }
        guard old.when != when || old.length != minutes else { return }
        put(id, when: when, length: minutes)
        toasts.show(Undoable(message: when == nil ? "Took the date off" : "Set when", systemImage: "calendar") { [weak self] in
            Task { @MainActor in self?.put(id, when: old.when, length: old.length) }
        })
    }

    func put(_ id: UUID, when: Date?, length minutes: Int?) {
        commit { tree in
            tree.setWhen(id, when)
            tree.setLength(id, minutes)
        }
        write("schedule \(tree.title(of: id))") { [self] _ in
            try await edit(id) { vault, path in
                try await vault.setWhen(path, when)
                try await vault.setLength(path, minutes)
            }
        }
    }

    /// Plants the new to-do sheet's draft: one to-do in the Inbox, scheduled for the slot, with
    /// a link inside to each picked to-do, which stays where it lives. Offers to take it back.
    @discardableResult
    public func createTodo(_ draft: NewTodoDraft) -> Bud? {
        var planted: Bud?
        commit { planted = $0.plant(draft, created: now, calendar: calendar) }
        guard let planted else { return nil }
        let id = planted.id
        let linked = tree.linkedTodos(of: id).map(\.id)
        write("add \(planted.text)") { [self] vault in
            let path = try await vault.create(
                parent: vault.inboxPath, title: planted.text, kind: .todo, source: nil, preferredPath: id.uuidString
            )
            book.learn(id, at: path)
            try await edit(id) { try await $0.setWhen($1, planted.when) }
            try await edit(id) { try await $0.setLength($1, planted.length) }
            // A link the vault refuses is left out; the ones it took stay.
            var failed = 0
            for target in linked {
                do {
                    try await edit(id) { try await $0.linkTodo($1, to: self.path(target)) }
                } catch {
                    failed += 1
                }
            }
            let planted = "Planted \(planted.text) in the Inbox"
            let message = failed == 0 ? planted : "\(planted). \(failed) of \(linked.count) links could not be written"
            toasts.show(Undoable(message: message) { [weak self] in
                Task { @MainActor in self?.remove(id) }
            })
        }
        return planted
    }

    /// Makes time for a project, an area, a folder, a document or a file dropped on the hours:
    /// one new to-do in the Inbox, named `name`, at the slot's start for the slot's length, its
    /// body a link to the thing (or the file's path), and offers to take it back. The thing
    /// itself is not touched. Nil when nothing was planted.
    @discardableResult
    public func makeTime(for target: TimeFor, named name: String, in slot: HourSlot) -> Bud? {
        var planted: Bud?
        commit { planted = $0.makeTime(for: target, named: name, in: slot, created: now, calendar: calendar) }
        guard let planted else { return nil }
        let id = planted.id
        write("make time for \(planted.text)") { [self] vault in
            let path = try await vault.create(
                parent: vault.inboxPath, title: planted.text, kind: .todo, source: nil, preferredPath: id.uuidString
            )
            book.learn(id, at: path)
            try await edit(id) { vault, path in
                try await vault.setWhen(path, planted.when)
                try await vault.setLength(path, planted.length)
                try await vault.setBody(path, planted.body)
            }
        }
        let label = "\(DayText.short(slot.day, calendar: calendar)), \(CalendarDays.time(slot.start))"
        toasts.show(Undoable(message: "Made time for \(planted.text) on \(label)", systemImage: "calendar") { [weak self] in
            Task { @MainActor in self?.remove(id) }
        })
        return planted
    }

    // MARK: Tags

    /// Adds a tag to a bud's own list, unless the bud carries it already.
    public func addTag(_ id: UUID, _ tag: String) {
        guard let tag = BudTags.clean(tag), let bud = tree.bud(id),
              !bud.tags.contains(where: { BudTags.key($0) == BudTags.key(tag) }) else { return }
        commit { $0.addTag(id, tag) }
        write("add #\(tag)") { [self] _ in
            do {
                try await edit(id) { try await $0.addTag($1, tag) }
            } catch {
                toasts.show(Undoable(message: "Couldn't add #\(tag) to this bud", systemImage: "exclamationmark.triangle"))
                throw Told()
            }
        }
    }

    /// Takes a tag out of a bud's own list and offers to put it back where it was.
    public func removeTag(_ id: UUID, _ tag: String) {
        guard let tags = tree.bud(id)?.tags,
              let index = tags.firstIndex(where: { BudTags.key($0) == BudTags.key(tag) }) else { return }
        let own = tags[index]
        commit { $0.removeTag(id, own) }
        let edits = TagEdits()
        write("remove #\(own)") { [self] _ in try await edit(id) { edits.byID[id] = try await $0.removeTag($1, own) } }
        toasts.show(Undoable(message: "Removed #\(own)", systemImage: "number") { [weak self] in
            Task { @MainActor in self?.undoRemoveTag(id, own, at: index, edits) }
        })
    }

    /// Puts the file back as it was before the remove; where it has changed since, adds the
    /// tag to its list instead.
    private func undoRemoveTag(_ id: UUID, _ tag: String, at index: Int, _ edits: TagEdits) {
        commit { $0.addTag(id, tag, at: index) }
        write("put #\(tag) back") { [self] vault in
            if let record = edits.byID[id], (try? await vault.restoreText(path(id), from: record.after, to: record.before)) == true {
                return
            }
            do {
                try await edit(id) { try await $0.addTag($1, tag) }
            } catch {
                toasts.show(Undoable(message: "Couldn't put #\(tag) back on this bud", systemImage: "exclamationmark.triangle"))
                throw Told()
            }
        }
    }

    /// Renames or merges a tag in every bud outside the Trash and offers to take it back.
    public func renameTag(_ from: String, to: String) {
        guard let from = BudTags.clean(from), let to = BudTags.clean(to), from != to else { return }
        var changed: [UUID] = []
        commit { changed = $0.renameTag(from, to: to) }
        // Saved lenses sync, so one may ask for a tag no bud here carries.
        let asked = savedLenses.contains { $0.renamingTag(from, to: to) != nil }
        let reachesDeleted = deletedLenses.contains { $0.renamingTag(from, to: to) != nil }
        guard !changed.isEmpty || asked || reachesDeleted else { return }
        let edits = TagEdits()
        let lenses = LensTagRename()
        let reachesBuds = !changed.isEmpty
        let buds = changed.count
        // Once the buds have their new tag, the lenses follow; once the vault has taken the
        // lenses' writes, or said it would not, the rows and the toast say what happened.
        let done: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            self.renameTagInLenses(from, to: to, into: lenses) { plan, refused in
                // Nothing changed at all: the rows and the deleted lenses stay as they are.
                guard reachesBuds || !refused else { return self.showTagRename(from, to: to, buds: buds, plan: plan, refused: true, undo: nil) }
                let ticked = self.canvasFacets
                self.renameFacets(from, to: to)
                self.renameDeletedLenses(from, to: to, into: lenses)
                lenses.rows = self.canvasFacets
                let undo: @Sendable () -> Void = { [weak self] in
                    Task { @MainActor () async -> Void in
                        guard let self else { return }
                        if reachesBuds { self.undoRenameTag(edits) }
                        // Each lens it reached goes back, unless it has been changed since.
                        await self.settle()
                        self.undoRenameTagInLenses(lenses)
                        // The rows go back as they were, unless they have been changed since.
                        if self.canvasFacets.map(\.name) == lenses.rows.map(\.name) {
                            let rows = LensFacet.synced(ticked, with: self.savedLenses) ?? ticked
                            self.canvasFacets = rows
                            self.canvasLens = LensFacet.query(of: rows)
                        }
                    }
                }
                self.showTagRename(from, to: to, buds: buds, plan: plan, refused: refused, undo: undo)
            }
        }
        if reachesBuds {
            write("rename #\(from)") { [self] vault in
                do {
                    let records = try await vault.renameTag(from, to: to)
                    edits.byID = Dictionary(records.map { (book.id(for: $0.path), $0) }) { a, _ in a }
                } catch {
                    // The buds go back with the reload; nothing else was touched.
                    toasts.show(Undoable(message: "Couldn't rename #\(from) to #\(to)", systemImage: "exclamationmark.triangle"))
                    throw Told()
                }
                done()
            }
        } else {
            // Only lenses: nothing in the tree changes, so nothing reloads.
            writeBeside({ _ in done() }, failed: {})
        }
    }

    /// The tag rename's toast, when it reached anything on show: deleted lenses alone are
    /// nothing to show.
    private func showTagRename(_ from: String, to: String, buds: Int, plan: SavedLens.TagRename, refused: Bool, undo: (@Sendable () -> Void)?) {
        guard buds > 0 || plan.asked > 0 else { return }
        let message = SavedLens.tagRenameMessage(
            from: from, to: to, buds: buds, lenses: plan.asked, alike: plan.alike, lensesRefused: refused
        )
        toasts.show(Undoable(message: message, systemImage: refused ? "exclamationmark.triangle" : "number", undo: undo))
    }
    /// A ticked tag the rename reached takes its new name, so its chip keeps matching; one that
    /// lands on a tag ticked already merges into it.
    private func renameFacets(_ from: String, to: String) {
        var seen: Set<LensFacet> = []
        let renamed = canvasFacets.map { facet -> LensFacet in
            guard case .tag(let tag) = facet, let new = BudTags.renamed(tag, from: from, to: to) else { return facet }
            return .tag(new)
        }.filter { seen.insert($0).inserted }
        if renamed.map(\.name) != canvasFacets.map(\.name) { canvasFacets = renamed }
    }

    /// Puts back each file a tag rename wrote, where nothing has changed it since. It queues
    /// behind the rename, so the vault's list of what it wrote is there by then.
    private func undoRenameTag(_ edits: TagEdits) {
        write("rename the tag back") { [self] vault in
            for (id, record) in edits.byID {
                _ = try? await vault.restoreText(path(id), from: record.after, to: record.before)
            }
        }
    }

    /// Trades the places of two siblings in the orbit and offers to trade them back.
    @discardableResult
    public func swap(_ a: UUID, _ b: UUID, message: String = "Swapped") -> Bool {
        guard a != b, let parent = tree.bud(a)?.parent, tree.bud(b)?.parent == parent else { return false }
        var sequence = tree.children(of: parent).map(\.id)
        guard let i = sequence.firstIndex(of: a), let j = sequence.firstIndex(of: b) else { return false }
        sequence.swapAt(i, j)
        return resequence(sequence, under: parent, message: message)
    }

    /// Trades places with the sibling before (-1) or after (1): the reorder that needs no drag.
    @discardableResult
    public func shift(_ id: UUID, by offset: Int) -> Bool {
        guard let other = tree.sibling(of: id, offset: offset) else { return false }
        return swap(id, other, message: offset < 0 ? "Moved earlier" : "Moved later")
    }

    /// ⌘↑ or ⌘↓ on a ringed line: trades places with the to-do `offset` places away in `level`,
    /// the line's level as the list shows it, when the two share a parent; Undo trades back.
    @discardableResult
    public func moveLine(_ id: UUID, by offset: Int, in level: [UUID]) -> Bool {
        guard let other = tree.partner(of: id, by: offset, in: level) else { return false }
        return swap(id, other, message: offset < 0 ? "Moved up" : "Moved down")
    }

    /// ⌘N on a ringed to-do: a new one right after it, under the same parent, planned for the
    /// same day when it has one, so it shows on the same list. Named as an area's New to-do is.
    @discardableResult
    public func addAfter(_ id: UUID) -> Bud? { addTodo(at: .after(id)) }

    /// ⇧⌘N on a ringed to-do: a new one first inside it.
    @discardableResult
    public func addInside(_ id: UUID) -> Bud? { addTodo(at: .first(inside: id)) }

    /// A new to-do where `insertion` says, with the Undo a plant offers.
    @discardableResult
    public func addTodo(at insertion: DayKeys.Insertion) -> Bud? {
        let parent: UUID
        var after: UUID? = nil
        var day: Date? = nil
        // Last in a level is where `add` puts a bud already: by its number in a level put in
        // order by hand, by its name in one that sorts so. Nothing is numbered for it.
        var places = true
        switch insertion {
        case .after(let id):
            guard let bud = tree.bud(id) else { return nil }
            parent = bud.parent
            after = id
            day = bud.when.map { calendar.startOfDay(for: $0) }
        case .first(let holder):
            guard tree.bud(holder) != nil else { return nil }
            parent = holder
        case .last(let holder):
            guard tree.bud(holder) != nil else { return nil }
            parent = holder
            places = false
        }
        let name = AreaListing.freeName(ListingNew.todo.name, taken: tree.children(of: parent).map(\.text))
        guard let made = add(name, todo: true, under: parent) else { return nil }
        var order: [UUID]?
        if places { commit { order = $0.place(made.id, after: after) } }
        if order != nil {
            let numbered = tree.numbered(under: parent)
            write("reorder \(tree.title(of: parent))") { [self] _ in try await reorder(numbered, under: parent) }
        }
        if let day { setWhen(made.id, day) }
        return tree.bud(made.id)
    }

    /// Puts a level in `sequence`, all of the parent's children, as a swap or a drop leaves it:
    /// the numbered part grows as far as the change reaches, and only the files whose number
    /// changes are written. Once the vault has them, a toast says `message` and offers to put
    /// the numbers back. False when the sequence is the one the level has.
    private func resequence(_ sequence: [UUID], under parent: UUID, message: String) -> Bool {
        guard sequence != tree.children(of: parent).map(\.id) else { return false }
        let before = tree.orders(under: parent)
        commit { $0.put(sequence, under: parent) }
        let numbered = tree.numbered(under: parent)
        write("reorder \(tree.title(of: parent))", landed: { [self] in
            toasts.show(Undoable(message: message) { [weak self] in
                Task { @MainActor in self?.putBack(before, under: parent) }
            })
        }) { [self] _ in try await reorder(numbered, under: parent) }
        return true
    }

    /// Writes a level's sequence to the vault, numbered from 1, and follows a bud that was only
    /// a folder to the file the vault gives it for its number.
    private func reorder(_ ids: [UUID], under parent: UUID) async throws {
        let paths = ids.map(path)
        try await vault.reorder(paths, under: parentPath(parent))
        for old in paths { book.move(from: old, to: vault.pathAfterEdit(old)) }
    }

    /// Takes the numbers off a level, so its buds sort by name, and offers to put them back. A
    /// level with no numbers is sorted already: nothing is written.
    public func sortByName(under parent: UUID) {
        guard !tree.numbered(under: parent).isEmpty else { return }
        let before = tree.orders(under: parent)
        commit { _ = $0.clearOrder(under: parent) }
        write("sort \(tree.title(of: parent)) by name", landed: { [self] in
            toasts.show(Undoable(message: "Sorted by name") { [weak self] in
                Task { @MainActor in self?.putBack(before, under: parent) }
            })
        }) { [self] vault in try await vault.clearOrder(under: parentPath(parent)) }
    }

    /// How a folder sorts what it holds, kept by the vault beside the files, with a toast that offers to
    /// put it back. Leaving Manual takes the level's numbers off, as `sortByName` does, and the
    /// Undo puts them back too. Choosing the sort the folder shows already writes nothing.
    public func setSort(_ folder: UUID, _ sort: FolderSort) {
        guard folder != rootID, let bud = tree.bud(folder), sort != FolderSort.of(folder, in: tree) else { return }
        let old = bud.sort
        let before = tree.orders(under: folder)
        let clears = sort != .manual && !tree.numbered(under: folder).isEmpty
        commit { tree in
            tree.setSort(folder, sort)
            if clears { tree.clearOrder(under: folder) }
        }
        write("sort \(tree.title(of: folder))", landed: { [self] in
            toasts.show(Undoable(message: sort.message) { [weak self] in
                Task { @MainActor in self?.putSort(folder, old, orders: clears ? before : nil) }
            })
        }) { [self] vault in
            // The numbers first: a folder with no file of its own is still the path its children
            // name it by.
            if clears { try await vault.clearOrder(under: parentPath(folder)) }
            try await edit(folder) { try await $0.setSort($1, sort.rawValue) }
        }
    }

    /// Puts a folder's sort back as it was, and its level's numbers when `orders` has them.
    private func putSort(_ folder: UUID, _ sort: FolderSort?, orders: [UUID: Double?]?) {
        guard tree.bud(folder) != nil else { return }
        commit { $0.setSort(folder, sort) }
        write("sort \(tree.title(of: folder))") { [self] _ in
            try await edit(folder) { try await $0.setSort($1, sort?.rawValue) }
        }
        if let orders { putBack(orders, under: folder) }
    }

    /// A row dragged within its section of a list and dropped in `gap`, between two of the
    /// section's rows: the level takes the new sequence, numbered from the top as far as the
    /// change reaches, with the toast "Moved" and an Undo. `section` is the rows the drag moves
    /// among, all children of the dragged bud's parent, in the order shown. False when the drop
    /// changes nothing.
    @discardableResult
    public func drop(_ id: UUID, at gap: Int, in section: [UUID]) -> Bool {
        guard let parent = tree.bud(id)?.parent, let from = section.firstIndex(of: id) else { return false }
        let level = tree.children(of: parent).map(\.id)
        return resequence(DragOrder.sequence(moving: from, to: gap, in: section, level: level), under: parent, message: "Moved")
    }

    /// Puts a level's numbers back as `before` had them, for an Undo: the numbered part is
    /// written again, and the buds that had none lose the one a change gave them. A bud that
    /// left the level since is left alone.
    private func putBack(_ before: [UUID: Double?], under parent: UUID) {
        commit { $0.setOrders(before, under: parent) }
        let numbered = tree.numbered(under: parent)
        let unnumbered = before.filter { $0.value == nil }.map { $0.key }.filter { tree.bud($0)?.parent == parent }
        write("reorder \(tree.title(of: parent))") { [self] vault in
            try await reorder(numbered, under: parent)
            if !unnumbered.isEmpty { try await vault.clearOrder(under: parentPath(parent), only: unnumbered.map(path)) }
        }
    }

    /// Takes a bud and its branch away without a trace: no Trash, no toast.
    public func remove(_ id: UUID) {
        let title = tree.title(of: id)
        commit { $0.remove(id) }
        write("take back \(title)") { [self] vault in
            try await relocate(id, title: title) { try await $0.trash($1) }
            try await vault.deleteForever(path(id))
        }
    }

    /// Trashes a bud and its branch and, once the vault has taken it, offers to take it back;
    /// Undo restores the branch as it was. One the vault refuses says why instead, and the bud
    /// shows again.
    public func trash(_ id: UUID) {
        guard tree.bud(id) != nil else { return }
        let title = tree.title(of: id)
        sendToTrash(id) { [self] in
            toasts.show(Undoable(message: "Trashed \(title)") { [weak self] in
                Task { @MainActor in self?.putBack(id) }
            })
        }
    }

    private func sendToTrash(_ id: UUID, landed: (@MainActor () -> Void)? = nil) {
        let title = tree.title(of: id)
        commit { $0.trash(id, at: now) }
        write("trash \(title)", landed: landed) { [self] _ in try await relocate(id) { try await $0.trash($1) } }
    }

    private func putBack(_ id: UUID) {
        let title = tree.trashed.first { $0.id == id }?.head.text ?? tree.title(of: id)
        commit { $0.restore(id) }
        write("restore \(title)") { [self] _ in try await relocate(id) { try await $0.restore($1) } }
    }

    /// Puts a branch back from the Trash and offers to trash it again.
    public func restore(_ id: UUID) {
        guard let branch = tree.trashed.first(where: { $0.id == id }) else { return }
        putBack(id)
        toasts.show(Undoable(message: "Restored \(branch.head.text)") { [weak self] in
            Task { @MainActor in self?.sendToTrash(id) }
        })
    }

    /// Drops a branch from the Trash for good. Not undoable: the dialog asks first.
    public func deleteForever(_ id: UUID) {
        let title = tree.trashed.first { $0.id == id }?.head.text ?? tree.title(of: id)
        commit { $0.deleteForever(id) }
        write("delete \(title)") { [self] in try await $0.deleteForever(path(id)) }
    }

    public func emptyTrash() {
        commit { $0.emptyTrash() }
        write("empty the Trash") { try await $0.emptyTrash() }
    }

    /// Makes a note a to-do, open. A to-do stays what it is.
    public func makeTodo(_ id: UUID) {
        guard let bud = tree.bud(id), !bud.isTodo else { return }
        update(id, text: bud.text, todo: true)
    }

    /// Open as file: the Files view with this bud as the page. The center is the selection there.
    /// On the sidebar a bud no area holds, in the Inbox or the Warehouse, opens with no row, and
    /// Back returns to the row it was opened from.
    public func openAsFile(_ id: UUID) {
        let from = opened ?? backRow
        let held = dayFace && sidebarRow(of: id) != nil
        let moves = center != id
        navigations += 1
        remember(id)
        // Cleared first, so the center's move leaves it; a bud in an area lights its row then.
        if dayFace, !held { opened = nil }
        center = id
        clearPages()
        surface = .files
        guard dayFace else { return }
        // The same bud again moves no center, so the sidebar is told here as well.
        if held, !moves { follow(id) }
        rowBeforePage = held ? nil : from.map { ($0, id) }
    }

    /// The row open before a page with no row opened from it, and that page.
    private var rowBeforePage: (row: SidebarItem, page: UUID)?

    /// The row Back returns to from the page with no row shown now: the one it was opened from,
    /// while that page is still the one shown, or Today for an area gone since. Nil for any
    /// other page.
    public var backRow: SidebarItem? {
        guard let rowBeforePage, opened == nil, page == rowBeforePage.page else { return nil }
        return stillShown(rowBeforePage.row)
    }

    /// The row, or Today for an area or a project no longer on the sidebar.
    private func stillShown(_ row: SidebarItem) -> SidebarItem {
        switch row {
        case .area, .project: return sidebarSections.items().contains(row) ? row : .today
        case .today, .inbox, .calendar, .archive: return row
        }
    }

    /// Moves the center off a bud that is gone, to the root. A page with no row on the sidebar
    /// that showed it gives its place to the row it was opened from, or Today, not Everything.
    private func dropGoneCenter() {
        guard center != rootID, tree.bud(center) == nil else { return }
        let wasPage = dayFace && opened == nil && surface == .files && lens == nil && place == nil
            && savedLens == nil && savedView == nil
        let row = rowBeforePage.flatMap { $0.page == center ? stillShown($0.row) : nil }
        center = rootID
        if wasPage { show(row ?? .today) }
    }

    /// The lens, the saved lens and the place Files shows over the center's page.
    private func clearPages() {
        project = nil
        lens = nil
        place = nil
        savedLens = nil
        savedView = nil
    }

    /// Puts a page at the front of the ones opened lately.
    private func remember(_ id: UUID) {
        guard id != rootID, tree.bud(id) != nil else { return }
        recentPages = PaletteGroups.recording(id, in: recentPages)
    }

    /// Opens or closes a folder on Everything's page.
    public func toggleEverything(_ id: UUID) {
        if everythingOpen.contains(id) { everythingOpen.remove(id) } else { everythingOpen.insert(id) }
    }

    /// Opens a row of the Mac's sidebar. An area becomes the center, so its page is the one
    /// shown and the document's commands act on it; the Archive is its page.
    public func show(_ item: SidebarItem) {
        navigations += 1
        opened = item
        project = nil
        switch item {
        case .area(let id):
            remember(id)
            center = id
            clearPages()
            surface = .files
            opened = item
        case .archive:
            lens = nil
            place = .archive
            surface = .files
        case .project(let id):
            remember(id)
            center = id
            clearPages()
            surface = .files
            // The center's move lights the row it lives under: this one stays lit.
            opened = item
            project = id
            // Opened from Go anywhere or made under a folded area: the area shows it again.
            if let area = tree.bud(id)?.parent, area != rootID { foldedAreas.remove(area) }
        case .calendar:
            surface = .calendar
        case .today, .inbox:
            clearPages()
            surface = .files
            // Today's row opens on today, whatever day its page last showed.
            if item == .today { showToday() }
        }
    }

    /// A to-do just made inside one that became a project by it, which the project's page rings
    /// with its title a field as it opens; the page clears it.
    public var editOnOpen: UUID?

    /// Opens the page of the to-do `id` with to-dos inside, over the row open now. Every list
    /// that opens such a to-do comes here; any other bud opens as its document. An area with
    /// to-dos inside is a project here too, as Projects lists it, though its own page is the
    /// area's: `isProject` is the same test `pageKind` makes, only asked first.
    public func openProject(_ id: UUID) {
        guard tree.bud(id) != nil else { return }
        guard isProject(id) else { return openAsFile(id) }
        navigations += 1
        remember(id)
        project = id
    }

    /// Closes the project open over the row, back to the row's own page. A project opened from
    /// its own row has no page under it: it goes up to its area's row, or Today for a loose one.
    public func closeProject() {
        if case .project(let id) = opened, project == id { return show(rowAbove(id)) }
        project = nil
    }

    /// The row above a project's own row: its area's, or Today for a loose project. An area
    /// that is no row any more gives way to the first area.
    private func rowAbove(_ project: UUID) -> SidebarItem {
        guard let parent = tree.bud(project)?.parent, parent != rootID else { return .today }
        if let area = tree.bud(parent), SidebarItem.isArea(area, in: tree, folders: madeFolders) { return .area(parent) }
        return areas.first.map { .area($0.id) } ?? .today
    }

    /// The row lit on the sidebar: the one open, or the area of an open project its fold hides,
    /// so the light and ⌥↑ and ⌥↓ stay on a row the sidebar draws.
    public var litRow: SidebarItem? {
        if case .project(let id)? = opened, let area = tree.bud(id)?.parent, foldedAreas.contains(area) { return .area(area) }
        return opened
    }

    /// Shows the open project's document in its page's place, to edit its title and note.
    public func editProject() {
        guard project != nil else { return }
        editingProject = true
    }

    /// Whether `id` is a to-do with to-dos inside, children or linked, whose page is a project's.
    /// Kept until the tree changes.
    public func isProject(_ id: UUID) -> Bool {
        if let known = projectKnown[id] { return known }
        let found = tree.bud(id).map { $0.isTodo && (madeProjects.contains(id) || SidebarItem.isProject($0, in: tree)) } ?? false
        projectKnown[id] = found
        return found
    }

    /// The row a bud lives under on the sidebar: its project's or its area's, as
    /// `SidebarItem.row(for:)` finds it, or the Archive for a closed one at the top. Nil for a
    /// bud with no row: the root, the Inbox, the Warehouse, a loose note and what it holds.
    private func sidebarRow(of id: UUID) -> SidebarItem? {
        guard let found = SidebarItem.row(for: id, in: tree, folders: madeFolders, isProject: { [self] in isProject($0.id) })
        else { return nil }
        return found.row ?? (found.top.isDone ? .archive : nil)
    }

    /// Whether `id` is a row of the sidebar, an area or a project, which a drag only reorders or
    /// moves into an area: it never files into the Inbox nor plans onto Today.
    public func isSidebarRow(_ id: UUID) -> Bool {
        guard let bud = tree.bud(id) else { return false }
        if SidebarItem.isArea(bud, in: tree, folders: madeFolders) { return true }
        guard !bud.isDone, isProject(id) else { return false }
        if bud.parent == rootID { return true }
        return tree.bud(bud.parent).map { SidebarItem.isArea($0, in: tree, folders: madeFolders) } ?? false
    }

    /// Lights the row a bud lives under on the sidebar, `sidebarRow(of:)`. A bud with no row
    /// (the root, a removed area) falls back to Today unless a page with no row is open.
    private func follow(_ id: UUID) {
        if let row = sidebarRow(of: id) {
            opened = row
            surface = .files
        } else if opened != nil, opened != .calendar {
            opened = .today
        }
    }

    /// After an edit: an open area or project that is no longer a row, deleted, closed or moved
    /// away, gives its place to the row the center lives under, or Today.
    private func keepOpenedRow() {
        guard dayFace, let open = opened else { return }
        switch open {
        case .area, .project:
            guard !sidebarSections.items().contains(open) else { return }
            follow(center)
            if opened == open { opened = .today }
        case .today, .inbox, .calendar, .archive:
            return
        }
    }

    /// ⌘↑ on a project's page opened from its row: its area's row, lit. False for a loose
    /// project, which has no row above it, and anywhere else.
    @discardableResult
    public func upFromProject() -> Bool {
        guard case .project(let id) = opened, project == id, !editingProject,
              case .area(let area) = rowAbove(id) else { return false }
        show(.area(area))
        return true
    }

    /// The Files view on a lens.
    public func open(_ lens: Lens) {
        navigations += 1
        self.lens = lens
        surface = .files
        if dayFace { opened = nil }
    }

    /// The Files view on a place. On the sidebar the Archive is its row; the others are pages
    /// with no row.
    public func open(_ place: Place) {
        navigations += 1
        lens = nil
        self.place = place
        surface = .files
        if dayFace { opened = place == .archive ? .archive : nil }
    }

    /// Go anywhere to a bud: an inbox bud opens the Inbox page, since it has no place on the
    /// canvas and no file of its own; any other bud is centered, or opened as a file in Files.
    public func go(to id: UUID, inFiles: Bool) {
        if tree.ancestors(of: id).contains(inboxID) {
            openInbox()
        } else if tree.ancestors(of: id).contains(warehouseID) {
            openWarehouse()
        } else if inFiles || dayFace {
            if dayFace && id == rootID {
                // Everything has no row: its page, under none.
                center = rootID
                clearPages()
                surface = .files
                opened = nil
            } else {
                openAsFile(id)
            }
        } else {
            center = id
            surface = .canvas
        }
    }

    /// Go anywhere to a destination: a place or a lens is a page in Files; Everything is the
    /// root, centered on the canvas or opened as the page in Files, the way a bud is. Either
    /// way a quiet view gives way to one that shows the pick.
    public func go(to destination: Destination, inFiles: Bool) {
        switch destination {
        case .everything: go(to: rootID, inFiles: inFiles)
        case .inbox: openInbox()
        case .archive: openArchive()
        case .trash: openTrash()
        case .today: open(.today)
        case .todos: open(.todos)
        case .pinned: open(.pinned)
        }
    }

    /// A row of Go anywhere: a bud that matched, or one of the places and lenses.
    public enum Pick: Hashable, Sendable {
        case bud(UUID)
        case destination(Destination)
        case savedView(UUID)
    }

    /// Where Go anywhere lands on the row chosen, from the window or the desktop alike: a bud
    /// or a destination, each the way it goes above.
    public func go(_ pick: Pick, inFiles: Bool) {
        switch pick {
        case .bud(let id): go(to: id, inFiles: inFiles)
        case .destination(let destination): go(to: destination, inFiles: inFiles)
        case .savedView(let id): open(view: id)
        }
    }

    /// The Files view on the Inbox.
    public func openInbox() { open(.inbox) }
    public func openArchive() { open(.archive) }
    public func openTrash() { open(.trash) }
    public func openWarehouse() { open(.warehouse) }
    public func openTriggers() { open(.triggers) }

    // MARK: the Library

    /// Keeps a bud and what is inside it in the Warehouse as a template.
    @discardableResult
    public func keepAsTemplate(_ id: UUID) -> Bool {
        move(id, under: warehouseID)
    }

    /// Stamps a copy of a template, with everything inside it, as the last child of `parent`. The
    /// copy carries `from: tpl/<template>/<when>`, which also keeps one occurrence from being
    /// stamped twice: a key planted before goes to the copy already there. A to-do starts open.
    @discardableResult
    public func stamp(_ template: UUID, into parent: UUID, key: String? = nil, at when: Date? = nil) -> Bud? {
        guard let top = tree.bud(template), tree.ancestors(of: template).contains(warehouseID) else { return nil }
        let now = when ?? self.now
        let from = key ?? Tree.stampKey(top.text, at: now)
        if let copy = tree.planted(from: from) { return copy }
        guard let made = copyBranch(template, under: parent, key: from, at: now) else { return nil }
        lastPlanted = Planted(id: made.id, at: now)
        toasts.show(Undoable(message: "Stamped \(top.text) into \(tree.title(of: parent))") { [weak self] in
            Task { @MainActor in self?.remove(made.id) }
        })
        return made
    }

    /// Copies a bud and what is inside it as the last child of `parent`, planted under `key`. The
    /// to-dos in the copy start open.
    private func copyBranch(_ source: UUID, under parent: UUID, key: String, at now: Date) -> Bud? {
        guard let top = tree.bud(source) else { return nil }
        let inside = tree.walk(under: source)
        var copies: [UUID: UUID] = [source: UUID()]
        for bud in inside { copies[bud.id] = UUID() }
        var made: Bud?
        commit { tree in
            made = tree.plant(top.text, todo: top.isTodo, under: parent, from: key, id: copies[source]!, created: now)
            if !top.body.isEmpty { tree.setBody(copies[source]!, top.body) }
            for bud in inside {
                guard let id = copies[bud.id], let up = copies[bud.parent] else { continue }
                _ = tree.add(bud.text, todo: bud.isTodo, under: up, id: id, created: now)
                if !bud.body.isEmpty { tree.setBody(id, bud.body) }
            }
        }
        guard let made else { return nil }
        write("copy \(top.text)") { [self] vault in
            let planting = try await vault.plant(
                parent: parentPath(parent), title: top.text, kind: top.isTodo ? .todo : .note, from: key,
                preferredPath: made.id.uuidString
            )
            book.learn(made.id, at: planting.path)
            guard planting.new else { return }
            if !top.body.isEmpty { try await vault.setBody(planting.path, top.body) }
            for bud in inside {
                guard let id = copies[bud.id], let up = copies[bud.parent] else { continue }
                let file = try await vault.create(
                    parent: path(up), title: bud.text, kind: bud.isTodo ? .todo : .note, source: nil, preferredPath: id.uuidString
                )
                book.learn(id, at: file)
                if !bud.body.isEmpty { try await vault.setBody(file, bud.body) }
            }
        }
        return made
    }


    public func back() {
        guard center != rootID else { return }
        center = tree.parent(of: center) ?? rootID
    }

    // MARK: folders

    /// The folder of files the vault reads; nil for a vault with no folder.
    public var vaultFolder: URL? { vault.vaultFolder }

    /// Buds made as folders here, so a vault with no folder still lists them as folders.
    @Published public private(set) var madeFolders: Set<UUID> = []

    /// To-dos made as projects here, which the sidebar shows before they hold a to-do. Kept on
    /// this device until each holds one, so an empty new project keeps its row after a relaunch.
    @Published public private(set) var madeProjects: Set<UUID> = [] {
        didSet {
            projectKnown = [:]
            if madeProjects != oldValue { defaults.set(madeProjects.map(\.uuidString).sorted(), forKey: Self.madeProjectsKey) }
        }
    }

    /// Lets go of a made project once it holds a to-do, or is no to-do any more: the tree tells
    /// it is a project from then on. One the tree does not hold yet stays, since a launch reads
    /// the vault after the settings.
    private func keepMadeProjects() {
        guard !madeProjects.isEmpty else { return }
        let kept = madeProjects.filter { id in
            guard let bud = tree.bud(id) else { return true }
            return bud.isTodo && tree.todosInside(id).isEmpty
        }
        if kept != madeProjects { madeProjects = kept }
    }

    /// Counts each file renamed, moved or trashed from a listing, and each Undo of one, so an
    /// open listing reads its folder again: a file is no bud, so the tree does not change.
    @Published public internal(set) var filesChanged = 0

    /// What the folder of `id`'s children holds, as the vault reads it, with the modified date
    /// of each bud's file read off the main actor; empty when it cannot be read.
    public func contents(of id: UUID) async -> FolderContents {
        let listing = (try? await vault.listing(parentPath(id))) ?? ListingRecord()
        var items: [UUID: Int] = [:]
        for bud in tree.children(of: id) where !bud.isDone && isFolder(bud.id) {
            if let inside = try? await vault.listing(parentPath(bud.id)) { items[bud.id] = inside.items }
        }
        guard let root = vault.vaultFolder else { return FolderContents(listing: listing, items: items) }
        let files = tree.children(of: id).compactMap { bud in knownPath(bud.id).map { (bud.id, root.appendingPathComponent($0).path) } }
        let modified = await Task.detached {
            files.reduce(into: [UUID: Date]()) { dates, file in
                dates[file.0] = (try? FileManager.default.attributesOfItem(atPath: file.1))?[.modificationDate] as? Date
            }
        }.value
        return FolderContents(listing: listing, modified: modified, items: items)
    }

    /// The folder on disk that holds `id`'s children; nil for a vault with no folder, or while
    /// the vault has not yet said where `id` is.
    public func folderURL(of id: UUID) -> URL? {
        guard let root = vault.vaultFolder else { return nil }
        if id == rootID { return root }
        guard let dir = knownPath(id) else { return nil }
        return root.appendingPathComponent(dir.hasSuffix(".md") ? String(dir.dropLast(3)) : dir)
    }

    /// `id`'s path in the vault, once the vault has given one.
    private func knownPath(_ id: UUID) -> String? {
        let path = path(id)
        return path == id.uuidString ? nil : path
    }

    /// Whether `id` opens as a folder's listing rather than as a document: an area, a folder
    /// made here, or a bud on disk with no file of its own.
    public func isFolder(_ id: UUID) -> Bool {
        guard let bud = tree.bud(id) else { return false }
        return AreaListing.isFolder(bud, made: madeFolders.contains(id))
    }

    /// Makes a folder in `parent`: a folder on disk, which the vault's watch reads back as a bud,
    /// or a bud kept as a folder where the vault has none. Refused, with a toast, while the
    /// vault has not yet said where `parent` is.
    /// `made` runs with the new folder's id once the tree holds it: at once where the vault
    /// keeps no folders, which returns the bud, else after the vault reads the folder back.
    @discardableResult
    public func addFolder(_ name: String, under parent: UUID, made: ((UUID) -> Void)? = nil) -> Bud? {
        guard vault.vaultFolder != nil else {
            guard let bud = add(name, todo: false, under: parent) else { return nil }
            madeFolders.insert(bud.id)
            made?(bud.id)
            return bud
        }
        guard let folder = folderURL(of: parent) else {
            toasts.show(Undoable(message: "Still saving. Try again in a moment", systemImage: "clock"))
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
            Task {
                await reload()
                if let made, let bud = tree.children(of: parent).first(where: { $0.text == name && isFolder($0.id) }) { made(bud.id) }
            }
        } catch {
            toasts.show(Undoable(message: "Could not make the folder", systemImage: "exclamationmark.triangle"))
        }
        return nil
    }

    /// The listing of the folder `id`, from the tree and what the vault read of its folder.
    public func areaListing(_ id: UUID, contents: FolderContents, describe: (String) -> String? = { _ in nil }) -> AreaListing {
        AreaListing(
            folder: id, tree: tree, listing: contents.listing, isFolder: { [self] in isFolder($0.id) },
            modified: { contents.modified[$0] }, describe: describe)
    }

    // MARK: commands

    /// The command run last, so the surface that owns the rest of its work can follow it.
    @Published public private(set) var lastCommand: Performed? = nil
    private var performed = 0

    public struct Performed: Equatable, Sendable {
        public let command: Command.ID
        /// The bud the command was given, when the key was pressed over one.
        public let bud: UUID?
        /// Counts up, so the same command twice is two changes.
        public let serial: Int
    }

    /// The bud whose page Files shows; nil on the canvas, a lens, a place or Everything.
    public var page: UUID? {
        guard surface == .files, lens == nil, place == nil, savedLens == nil, savedView == nil, center != rootID, tree.bud(center) != nil else { return nil }
        // Today and the Inbox draw no bud's page, whatever the center.
        if dayFace, opened == .today || opened == .inbox { return nil }
        return center
    }

    /// Whether a command can run now: while the shortcuts sheet records a key every key is the
    /// recorder's, so nothing runs and the menu bar greys out; a card over the window takes
    /// every key, the shortcuts sheet letting only its own through to close it; then the scope
    /// must hold on what the window shows. New under this needs a target as well, which the
    /// canvas always has and Files only on a bud's page; Close or reopen needs a to-do's page.
    public func allows(_ id: Command.ID) -> Bool {
        guard keys.recording == nil else { return false }
        guard modal == nil || (modal == .shortcuts && id == .shortcuts) else { return false }
        // Each face has its own rows: the classic views are behind the flag, and the sidebar's
        // keys have no sidebar to act on there.
        guard Command.of(id).face.works(onDay: dayFace) else { return false }
        guard !(Self.isPhone && Command.notOnPhone.contains(id)) else { return false }
        switch id {
        case .newUnderThis: return surface == .canvas || page != nil
        case .closeOrReopen: return page.flatMap { tree.bud($0) }?.isTodo == true
        default: break
        }
        switch Command.of(id).scope {
        case .everywhere: return true
        case .canvas: return surface == .canvas
        case .files: return surface == .files
        case .document: return page != nil
        // The sidebar's lists, areas and calendar answer their own keys in place.
        case .day, .list, .area, .calendar: return true
        }
    }

    /// The one way a command runs, from its key or the menu bar: nothing fires outside its scope,
    /// and a row that acts in place is not the store's to run. The store does its part (a modal,
    /// a surface, a tick) and notes the command, so the surface finishes what only it can: open
    /// the lit card, step through the matches, read instead of edit. `bud` is the one the key was
    /// pressed over, when the view knows: the lit card on the canvas, the page in Files. Open
    /// needs one; New under this takes the center when nothing is lit. Returns whether the
    /// command fired.
    @discardableResult
    public func perform(_ id: Command.ID, on bud: UUID? = nil) -> Bool {
        guard allows(id), !Command.of(id).inPlace else { return false }
        var noted = bud
        switch id {
        // The window's key closes Go anywhere when it is up, as the shortcuts key closes its
        // sheet; the desktop's key brings the window's up and leaves it there.
        case .goAnywhere: searching.toggle()
        case .goAnywhereDesktop: searching = true
        case .capture: modal = .capture
        // Capture for the Inbox; elsewhere the page showing the target finishes it from the
        // command noted: Today and the Inbox page focus their add lines, an area or a project
        // opens a new card.
        case .newTodo:
            let target = newTodoTarget
            if target == .inbox { modal = .capture }
            noted = target.page
        case .today, .inbox, .dayCalendar, .firstArea:
            guard let row = DayKeys.row(for: id, in: sidebarItems) else { return false }
            show(row)
        case .canvas, .files, .board, .calendar: if let view = id.surface { surface = view }
        case .shortcuts: modal = modal == .shortcuts ? nil : .shortcuts
        case .newUnderThis: modal = .adding(under: bud ?? page ?? center)
        case .open: guard bud != nil else { return false }
        case .soil: soilFolded.toggle()
        case .toggleRail: railOpen.toggle()
        case .closeOrReopen: tick(bud ?? center)
        case .back, .nextMatch, .previousMatch, .read: break
        case .undo, .rowDown, .rowUp, .choose, .openInFiles, .close, .nest, .rise, .linkAsTyped,
             .check, .trash, .closeProject, .preview, .openBelow, .upALevel, .nextCard, .previousCard,
             .previousRange, .nextRange, .calendarToday, .nextSidebarRow, .previousSidebarRow,
             .previousDay, .nextDay, .backToToday, .reopenInArea, .copyLink, .moveTo,
             .addTodoInside, .moveUp, .moveDown, .planToday, .pickWhen, .pickDeadline, .renameLine:
            return false
        }
        performed += 1
        lastCommand = Performed(command: id, bud: noted, serial: performed)
        return true
    }

    /// Opens Go anywhere from a button, a menu row or a pull, leaving it up when it already is:
    /// only the key closes it again.
    public func openGoAnywhere() {
        if !searching { perform(.goAnywhere) }
    }

    /// Opens the sidebar row `by` steps from the open one, as ⌥↓ and ⌥↑ do.
    @discardableResult
    public func stepSidebar(by offset: Int) -> Bool {
        guard let row = DayKeys.step(litRow, by: offset, in: sidebarItems) else { return false }
        show(row)
        return true
    }

    /// Where ⌘N makes a to-do now, as `DayKeys.newTarget` reads the window.
    public var newTodoTarget: DayKeys.NewTarget {
        let listsPage: Bool
        switch opened {
        case .area(let row)?, .project(let row)?: listsPage = page.map { $0 == row || isFolder($0) } ?? false
        default: listsPage = false
        }
        return DayKeys.newTarget(opened: opened, project: project, editingProject: editingProject, page: page, listsPage: listsPage)
    }

    /// Opens the sidebar row ⌘ and `number` stand for, when there is one.
    @discardableResult
    public func showRow(number: Int) -> Bool {
        guard let row = DayKeys.row(number: number, in: sidebarItems) else { return false }
        show(row)
        return true
    }

    private func commit(_ change: (inout Tree) -> Void) {
        generation += 1
        change(&tree)
        dropGoneCenter()
        relayout()
        relight()
    }

    private func relayout() {
        layout = LayoutEngine.layout(of: tree, center: center)
    }

    /// Asks the lens again without a change: the day it reads Today and Overdue against moved.
    public func refreshLens() {
        relight()
        regroup()
    }

    /// The lens reads the tree alone, so a new center leaves it as it is.
    /// What a lens row is called now: a linked bud by its title today, the one it had when it was
    /// picked once it is gone.
    public func facetName(_ facet: LensFacet) -> String {
        if case .linked(let id, _) = facet, let bud = tree.bud(id) { return "Linked to \(bud.text)" }
        if case .saved(let lens) = facet, let now = saved(lens.id) { return now.name }
        return facet.name
    }

    /// A linked row whose bud is neither in the tree nor in the Trash (deleted, or renamed into a
    /// new file elsewhere) can match nothing again, so it goes.
    private func dropGoneFacets() {
        let gone = canvasFacets.filter { facet in
            guard case .linked(let id, _) = facet, tree.bud(id) == nil else { return false }
            return !tree.trashed.contains { $0.buds.contains { $0.id == id } }
        }
        if !gone.isEmpty { canvasFacets.removeAll { gone.contains($0) } }
    }

    private func relight() {
        canvasLight = canvasLens?.light(tree, links: links, on: now) ?? [:]
    }
}

/// The saved lenses a tag rename reached, saved and deleted, each before and after, filled in
/// once the vault has renamed the tag, for the undo.
@MainActor
private final class LensTagRename {
    var saved: [(before: SavedLens, after: SavedLens)] = []
    var deleted: [(before: SavedLens, after: SavedLens)] = []
    /// The ticked rows once the rename was done, so its undo knows whether they changed since.
    var rows: [LensFacet] = []
}

/// What a tag rename or remove wrote, by bud, filled in once the vault has done it, for the undo.
@MainActor
private final class TagEdits {
    var byID: [UUID: TagEditRecord] = [:]
}
// MARK: the Library's triggers

extension BudStore {
    /// This install, as a trigger's holder names it: the same id the soil's leases use.
    nonisolated public static var deviceID: String {
        let defaults = UserDefaults.standard
        if let known = defaults.string(forKey: SourceStore.deviceKey) { return known }
        let made = UUID().uuidString
        defaults.set(made, forKey: SourceStore.deviceKey)
        return made
    }

    /// Reads the triggers from the vault, oldest first, once the writes queued here have landed.
    /// Each trigger is two entries: its settings under its id, and who fires it with its log
    /// under `<id>#fired`, so an edit on one device and a firing on another both stand.
    public func reloadTriggers() async {
        await settle()
        guard let stored = try? await vault.shared(.triggers) else { return }
        var loaded: [Trigger] = []
        for (key, text) in stored where !key.hasSuffix(Self.firedSuffix) {
            guard var trigger = try? Self.triggerDecoder.decode(Trigger.self, from: Data(text.utf8)) else { continue }
            if let fired = stored[key + Self.firedSuffix],
               let state = try? Self.triggerDecoder.decode(Fired.self, from: Data(fired.utf8)) {
                trigger.holder = state.holder
                trigger.holderName = state.holderName
                trigger.log = state.log
            }
            loaded.append(trigger)
        }
        loaded.sort { ($0.created, $0.id) < ($1.created, $1.id) }
        if loaded != triggers { triggers = loaded }
    }

    /// Adds a trigger or changes its settings, here and in the vault; a new one brings who fires it.
    public func save(_ trigger: Trigger) {
        let isNew = !triggers.contains { $0.id == trigger.id }
        if let i = triggers.firstIndex(where: { $0.id == trigger.id }) {
            // Who fires it and its log are the firing's to change.
            var kept = trigger
            kept.holder = triggers[i].holder
            kept.holderName = triggers[i].holderName
            kept.log = triggers[i].log
            triggers[i] = kept
        } else {
            triggers.append(trigger)
        }
        var settings = trigger
        settings.holder = nil
        settings.holderName = nil
        settings.log = []
        guard let text = Self.triggerText(settings) else { return }
        write("save the trigger") { vault in try await vault.setShared(.triggers, trigger.id, text) }
        if isNew { record(trigger) }
    }

    /// Writes who fires a trigger and its log, and nothing of its settings.
    private func record(_ trigger: Trigger) {
        if let i = triggers.firstIndex(where: { $0.id == trigger.id }) {
            triggers[i].holder = trigger.holder
            triggers[i].holderName = trigger.holderName
            triggers[i].log = trigger.log
        }
        guard let text = Self.triggerText(Fired(holder: trigger.holder, holderName: trigger.holderName, log: trigger.log)) else { return }
        write("log the trigger") { vault in try await vault.setShared(.triggers, trigger.id + Self.firedSuffix, text) }
    }

    /// Deletes a trigger; a repeat's Warehouse copy goes with it, and the copies it landed stay.
    public func deleteTrigger(_ id: String) {
        let kept = triggers.first { $0.id == id && $0.isRepeat }.flatMap { tree.planted(from: $0.templateKey) }
        dropTrigger(id)
        if let kept { remove(kept.id) }
    }

    private func dropTrigger(_ id: String) {
        triggers.removeAll { $0.id == id }
        write("delete the trigger") { vault in
            try await vault.setShared(.triggers, id, nil)
            try await vault.setShared(.triggers, id + Self.firedSuffix, nil)
        }
    }

    /// Who fires a trigger and what it fired, kept apart from its settings.
    private struct Fired: Codable {
        var holder: String?
        var holderName: String?
        var log: [Trigger.Firing]
    }

    private static let firedSuffix = "#fired"

    private static var triggerDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func triggerText(_ value: some Encodable) -> String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The vault path a copy goes into for a place on screen: nil for Everything.
    public func triggerPath(of place: UUID) -> String? { parentPath(place) }

    /// The place a trigger stamps into, when it is still there.
    func place(of trigger: Trigger) -> UUID? {
        guard let into = trigger.into else { return rootID }
        if into == vault.inboxPath { return inboxID }
        let id = book.id(for: into)
        return tree.bud(id) == nil ? nil : id
    }

    /// Fires every trigger due on this device now: stamps its template into its place for the
    /// occurrence, or logs why it could not, and keeps the trigger on this device.
    public func fireTriggers(now: Date? = nil, device: String = BudStore.deviceID, calendar: Calendar? = nil) {
        let now = now ?? self.now
        let calendar = calendar ?? self.calendar
        for trigger in triggers {
            guard let occurrence = trigger.due(at: now, device: device, calendar: calendar) else { continue }
            var skipped: String?
            if trigger.isRepeat {
                skipped = land(trigger, at: occurrence)
            } else if let template = tree.templates().first(where: { $0.text == trigger.template }) {
                if let place = place(of: trigger) {
                    stamp(template.id, into: place, key: Tree.stampKey(template.text, at: occurrence), at: occurrence)
                } else {
                    skipped = "\(trigger.intoName) is gone"
                }
            } else {
                skipped = "no template \(trigger.template) in the Warehouse"
            }
            record(trigger.fired(occurrence, device: device, deviceName: Self.deviceName, skipped: skipped))
        }
    }

    /// Checks the triggers every minute while the app runs.
    public func startTriggers() {
        guard firing == nil else { return }
        firing = Task { [weak self] in
            while !Task.isCancelled {
                await self?.reloadTriggers()
                self?.fireTriggers()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

// MARK: a to-do's repeat

extension BudStore {
    /// The repeat a to-do belongs to, running or paused: the one set on it, or the one that
    /// landed it as a copy.
    public func repeatTrigger(of id: UUID) -> Trigger? {
        guard let bud = tree.bud(id) else { return nil }
        return triggers.first { $0.repeats(bud) }
    }

    /// The rule a to-do repeats on, nil when it does not or its repeat is paused.
    public func repeatRule(of id: UUID) -> Trigger.Rule? { tree.bud(id).flatMap(repeatIndex.rule) }

    /// Makes a to-do repeat on `rule`, or stop repeating with nil. The to-do stays as it is, the
    /// first of its copies; a copy of it as it is now, with the to-dos inside, goes to the
    /// Warehouse, and a trigger held by this device lands a fresh copy of that where the to-do
    /// lives each time the rule comes round. Changing the rule changes only the schedule.
    public func setRepeat(_ id: UUID, _ rule: Trigger.Rule?) {
        guard let bud = tree.bud(id) else { return }
        let old = repeatTrigger(of: id)
        guard let rule else {
            if let old { stopRepeat(old) }
            return
        }
        if var changed = old {
            changed.rule = rule
            changed.enabled = true
            save(changed)
            return
        }
        let parent = tree.parent(of: id) ?? rootID
        var trigger = Trigger(
            name: bud.text, template: bud.text, into: triggerPath(of: parent), intoName: tree.title(of: parent), rule: rule,
            created: now
        )
        trigger.todo = id.uuidString
        trigger.holder = Self.deviceID
        trigger.holderName = Self.deviceName
        guard copyBranch(id, under: warehouseID, key: trigger.templateKey, at: now) != nil else { return }
        save(trigger)
    }

    /// Drops a repeat and sends its Warehouse copy to the Trash, offering to put both back. The
    /// copies it landed stay.
    private func stopRepeat(_ trigger: Trigger) {
        let kept = tree.planted(from: trigger.templateKey)?.id
        dropTrigger(trigger.id)
        if let kept { sendToTrash(kept) }
        toasts.show(Undoable(message: "Stopped repeating \(trigger.name)", systemImage: "repeat") { [weak self] in
            Task { @MainActor in
                if let kept { self?.putBack(kept) }
                self?.save(trigger)
            }
        })
    }

    /// Lands a repeat's copy for `occurrence` where its to-do lives now, on that day and at that
    /// time; why it could not, else nil.
    func land(_ trigger: Trigger, at occurrence: Date) -> String? {
        guard let template = tree.planted(from: trigger.templateKey), tree.ancestors(of: template.id).contains(warehouseID) else {
            return "no copy of \(trigger.name) in the Warehouse"
        }
        let todo = trigger.todo.flatMap(UUID.init(uuidString:)).flatMap { tree.bud($0) == nil ? nil : tree.parent(of: $0) }
        guard let into = todo ?? place(of: trigger) else { return "\(trigger.intoName) is gone" }
        let key = trigger.stampKey(at: occurrence)
        let fresh = tree.planted(from: key) == nil
        if let copy = stamp(template.id, into: into, key: key, at: occurrence), fresh {
            put(copy.id, when: occurrence, length: nil)
        }
        return nil
    }
}

// MARK: the panels' layout

extension BudStore {
    /// The one key of the layout map: which panels each sidebar holds, as JSON.
    static let layoutKey = "panels"

    /// Changes the panels. One that moves or hides a panel goes to the vault too, so every
    /// device shows the same arrangement; folding one stays here.
    public func arrange(_ change: (inout PanelState) -> Void) {
        let before = panels.layout
        change(&panels)
        guard panels.layout != before, let text = Self.triggerText(panels.layout) else { return }
        layoutEdits += 1
        write("save the layout") { vault in try await vault.setShared(.layout, Self.layoutKey, text) }
    }

    /// Reads the layout from the vault, once the writes queued here have landed: after a sync
    /// brought another device's arrangement.
    public func reloadLayout() async {
        await reread(.layout, edits: \.layoutEdits) { stored in
            guard let text = stored[Self.layoutKey],
                  let layout = try? Self.triggerDecoder.decode(PanelLayout.self, from: Data(text.utf8)) else { return }
            if layout != panels.layout { panels.layout = layout }
        }
    }
}

// MARK: the boards' columns

extension BudStore {
    /// The board of the center bud, with the tag columns the vault keeps for it.
    public var board: Board { board(of: center) }

    /// The columns are `boardColumns(of:)`, stored or the default, so the board and its
    /// edits read one list.
    public func board(of id: UUID) -> Board {
        Board(tree: tree, center: id, tags: boardColumns(of: id).tags)
    }

    /// Sets which tag columns a bud's board shows, in order; nil goes back to the tags in use.
    /// The list goes to the vault under the bud's id, so every device shows the same board.
    public func setBoardColumns(_ columns: BoardColumns?, of id: UUID) {
        guard boards[id] != columns else { return }
        boards[id] = columns
        boardEdits += 1
        let text = columns.flatMap(Self.triggerText)
        write("save the board's columns") { vault in try await vault.setShared(.board, id.uuidString, text) }
    }

    /// Reads every board's columns from the vault, once the writes queued here have landed:
    /// after a sync brought another device's.
    public func reloadBoards() async {
        await reread(.board, edits: \.boardEdits) { stored in
            var loaded: [UUID: BoardColumns] = [:]
            for (key, text) in stored {
                guard let id = UUID(uuidString: key),
                      let columns = try? Self.triggerDecoder.decode(BoardColumns.self, from: Data(text.utf8)) else { continue }
                loaded[id] = columns
            }
            if loaded != boards { boards = loaded }
        }
    }

    /// What is known of a bud's picture; `.unknown` until `loadPicture` has asked the vault.
    public func pictureState(of id: UUID) -> BoardPictureState {
        pictures[id] ?? .unknown
    }

    /// Asks the vault for the bud's first picture once and keeps the answer, picture or none,
    /// decoded no larger than a card's slot; asking again changes nothing. A card calls it
    /// when it appears unknown.
    public func loadPicture(of id: UUID) async {
        guard pictures[id] == nil else { return }
        await pending?.value
        let data = try? await vault.picture(of: path(id))
        guard pictures[id] == nil else { return }
        pictures[id] = data.flatMap { BoardPicture.decode($0) }.map { .picture($0) } ?? BoardPictureState.none
    }

    /// Puts a picture in the cache without asking the vault: a still picture fills it before
    /// the page is drawn, since the drawing cannot wait for a load. Nil keeps "none".
    public func keepPicture(_ picture: BoardPicture?, of id: UUID) {
        pictures[id] = picture.map { .picture($0) } ?? BoardPictureState.none
    }

    /// Forgets the pictures, so the cards ask the vault again: after its files changed under
    /// the app.
    public func forgetPictures() {
        if !pictures.isEmpty { pictures = [:] }
    }
}

// MARK: saved lenses

extension BudStore {
    /// One saved lens, while the vault still holds it.
    public func saved(_ id: UUID) -> SavedLens? {
        savedLenses.first { $0.id == id }
    }

    /// Keeps the canvas lens, or `query`, under a name, and offers to take it back. Nothing is
    /// kept for an empty name, for no question, for one nothing can answer, or for one a saved
    /// lens asks already: `SavedLens.refusal` says which.
    @discardableResult
    public func saveLens(_ name: String, query: LensQuery? = nil) -> SavedLens? {
        let query = query ?? canvasLens
        guard SavedLens.refusal(name: name, query: query, saved: savedLenses) == nil,
              let name = SavedLens.clean(name), let query else { return nil }
        let lens = SavedLens(name: name, query: query)
        keep(lens)
        toasts.show(Undoable(message: "Saved \(name)", systemImage: "line.3.horizontal.decrease.circle") { [weak self] in
            Task { @MainActor in
                // Only the lens as it was saved: one renamed or changed since stays.
                guard let self, self.saved(lens.id) == lens else { return }
                self.drop(lens.id)
            }
        })
        return lens
    }

    /// Gives a saved lens a new name and offers the old one back.
    public func renameLens(_ id: UUID, to name: String) {
        guard var lens = saved(id), let name = SavedLens.clean(name), name != lens.name else { return }
        let before = lens
        lens.name = name
        keep(lens)
        toasts.show(Undoable(message: "Renamed \(before.name) to \(name)", systemImage: "line.3.horizontal.decrease.circle") { [weak self] in
            Task { @MainActor in
                // The name alone goes back, while the lens is still there under the new one:
                // its question keeps any tag rename made since.
                guard let self, var now = self.saved(id), now.name == name else { return }
                now.name = before.name
                self.keep(now)
            }
        })
    }

    /// Lets a saved lens go and offers to keep it again, under the same id.
    public func deleteLens(_ id: UUID) {
        guard let lens = saved(id) else { return }
        let at = canvasFacets.firstIndex(of: .saved(lens))
        drop(id)
        // The rows left once it went: its row comes back only to these, where it was.
        let left = canvasFacets
        deletedLenses = Array((deletedLenses.filter { $0.id != id } + [lens]).suffix(Self.deletedLensesKept))
        toasts.show(Undoable(message: "Deleted \(lens.name)") { [weak self] in
            Task { @MainActor in
                // As it would be now, tag renames and all; not over a lens that asks the same
                // question, saved since.
                guard let self, let lens = self.deletedLenses.first(where: { $0.id == id }) else { return }
                self.deletedLenses.removeAll { $0.id == id }
                guard self.saved(id) == nil,
                      !self.savedLenses.contains(where: { $0.asksSame(as: lens) }) else { return }
                self.keep(lens)
                if let at, self.canvasFacets == left, self.canvasFacets.map(\.name) == left.map(\.name) {
                    self.canvasFacets.insert(.saved(lens), at: min(at, left.count))
                }
            }
        })
    }
    /// Asks the canvas a saved lens's question, exactly as it was saved, in place of the rows
    /// ticked; asked again while ticked, its row alone is unticked. A bud it is linked with that
    /// has gone keeps matching nothing rather than dropping out of the question.
    public func applyLens(_ id: UUID) {
        guard let lens = saved(id) else { return }
        if canvasFacets.contains(.saved(lens)) {
            canvasFacets.removeAll { $0 == .saved(lens) }
        } else {
            canvasFacets = [.saved(lens)]
        }
    }

    /// The Files view on a saved lens.
    public func open(saved id: UUID) {
        guard saved(id) != nil else { return }
        savedLens = id
        surface = .files
    }

    /// Reads every saved lens from the vault, once the writes queued here have landed: after a
    /// sync brought another device's. A page on a lens that is gone closes.
    /// A read that a change made here overtook is read again once that change has landed.
    public func reloadLenses() async {
        await reread(.lenses, edits: \.lensEdits, apply: applyLenses)
    }

    private func applyLenses(_ stored: [String: String]) {
        let loaded = SavedLens.read(stored)
        if loaded != savedLenses { savedLenses = loaded }
        if let open = savedLens, saved(open) == nil { savedLens = nil }
    }

    /// What the open saved lens finds, again.
    private func regroup() {
        let found = savedLens.flatMap(saved)?.query.hitsByThread(tree, links: links, on: now) ?? []
        if found != savedLensThreads { savedLensThreads = found }
    }

    /// A tag rename reaches the saved lenses that ask for the tag, here and in the vault, and
    /// the deleted ones an Undo may bring back; a lens a newer build wrote stays as it is, and
    /// every lens stays, even two that now ask one question. What each was before and after
    /// goes into `rename`, for the undo.
    private func renameTagInLenses(
        _ from: String, to: String, into rename: LensTagRename,
        landed: @escaping @MainActor (SavedLens.TagRename, _ refused: Bool) -> Void
    ) {
        let plan = SavedLens.afterTagRename(savedLenses, from: from, to: to)
        rename.saved = plan.renamed
        // Every change goes to the vault in one write.
        var changes: [(key: String, text: String)] = []
        for pair in plan.renamed {
            guard let text = pair.after.text else { continue }
            savedLenses = SavedLens.sorted(savedLenses.filter { $0.id != pair.after.id } + [pair.after])
            changes.append((pair.after.id.uuidString, text))
        }
        guard !changes.isEmpty else { return landed(plan, false) }
        lensEdits += 1
        writeBeside({ vault in
            for change in changes { try await vault.setShared(.lenses, change.key, change.text) }
            landed(plan, false)
        }) { [weak self] in
            // Refused: one read puts the lenses back as the vault holds them.
            self?.queueReread(.lenses, edits: \.lensEdits) { self?.applyLenses($0) }
            landed(plan, true)
        }
    }

    /// The deleted lenses an Undo may bring back follow a tag rename too, so one comes back
    /// asking what the others ask.
    private func renameDeletedLenses(_ from: String, to: String, into rename: LensTagRename) {
        deletedLenses = deletedLenses.map { lens in
            guard let renamed = lens.renamingTag(from, to: to) else { return lens }
            rename.deleted.append((lens, renamed))
            return renamed
        }
    }
    /// Takes a tag rename back from the lenses it reached, each one unless it changed since.
    private func undoRenameTagInLenses(_ rename: LensTagRename) {
        for (before, after) in rename.saved where saved(after.id) == after { keep(before) }
        deletedLenses = deletedLenses.map { lens in
            rename.deleted.first { $0.after == lens }?.before ?? lens
        }
    }

    /// The canvas follows the saved lenses: one that is gone drops out of the ticked rows, and
    /// one that changed asks as it is now.
    private func syncSavedFacets() {
        guard let synced = LensFacet.synced(canvasFacets, with: savedLenses) else { return }
        canvasFacets = synced
        // The rows are the same rows, so the question is worked out here.
        canvasLens = LensFacet.query(of: synced)
    }

    /// A lens that cannot be written as text changes nothing, here or in the vault.
    private func keep(_ lens: SavedLens) {
        guard let text = lens.text else { return }
        lensEdits += 1
        savedLenses = SavedLens.sorted(savedLenses.filter { $0.id != lens.id } + [lens])
        writeLens(lens.id.uuidString, text)
    }

    private func drop(_ id: UUID) {
        guard saved(id) != nil else { return }
        lensEdits += 1
        savedLenses.removeAll { $0.id == id }
        if savedLens == id { savedLens = nil }
        writeLens(id.uuidString, nil)
    }

    /// One saved lens to the vault. One the vault refuses sends the list back to what the vault
    /// holds, in the queue, so it is back before `settle` returns.
    private func writeLens(_ key: String, _ text: String?) {
        writeBeside({ vault in try await vault.setShared(.lenses, key, text) }) { [weak self] in
            self?.queueReread(.lenses, edits: \.lensEdits) { self?.applyLenses($0) }
        }
    }
}

// MARK: saved views

extension BudStore {
    /// One saved view, while the vault still holds it.
    public func view(_ id: UUID) -> SavedView? {
        savedViews.first { $0.id == id }
    }

    /// Keeps the To-dos view's chips under a name, saved today, and opens it. Nothing is kept for
    /// an empty name or no chips.
    @discardableResult
    public func saveView(_ name: String, filters: [ViewFilter]) -> SavedView? {
        guard let name = SavedView.clean(name), !filters.isEmpty else { return nil }
        let saved = SavedView(name: name, filters: filters, saved: SavedView.savedDay(of: now, calendar: calendar))
        keep(saved)
        open(view: saved.id)
        toasts.show(Undoable(message: "Saved \(name)", systemImage: "bookmark") { [weak self] in
            Task { @MainActor in
                guard let self, self.view(saved.id) == saved else { return }
                self.dropView(saved.id)
            }
        })
        return saved
    }

    /// A saved view with a new name or new chips; a view left with no name or no chips stays as
    /// it was.
    public func editView(_ id: UUID, name: String? = nil, filters: [ViewFilter]? = nil) {
        guard var edited = view(id) else { return }
        if let name {
            guard let clean = SavedView.clean(name) else { return }
            edited.name = clean
        }
        if let filters {
            guard !filters.isEmpty else { return }
            edited.filters = ViewFilter.normalized(filters)
        }
        guard edited != view(id) else { return }
        keep(edited)
    }

    /// Lets a saved view go and offers to keep it again, under the same id.
    public func deleteView(_ id: UUID) {
        guard let gone = view(id) else { return }
        dropView(id)
        toasts.show(Undoable(message: "Deleted \(gone.name)") { [weak self] in
            Task { @MainActor in
                guard let self, self.view(id) == nil else { return }
                self.keep(gone)
            }
        })
    }

    /// The Files view on a saved view.
    public func open(view id: UUID) {
        guard view(id) != nil else { return }
        navigations += 1
        savedView = id
        surface = .files
        if dayFace { opened = nil }
    }

    /// Reads every saved view from the vault, once the writes queued here have landed. A page on
    /// a view that is gone closes.
    public func reloadViews() async {
        await reread(.views, edits: \.viewEdits, apply: applyViews)
    }

    private func applyViews(_ stored: [String: String]) {
        let loaded = SavedView.read(stored)
        if loaded != savedViews { savedViews = loaded }
        if let open = savedView, view(open) == nil { savedView = nil }
    }

    /// A view that cannot be written as text changes nothing, here or in the vault.
    private func keep(_ saved: SavedView) {
        guard let text = saved.text else { return }
        viewEdits += 1
        savedViews = SavedView.sorted(savedViews.filter { $0.id != saved.id } + [saved])
        writeView(saved.id.uuidString, text)
    }

    private func dropView(_ id: UUID) {
        guard view(id) != nil else { return }
        viewEdits += 1
        savedViews.removeAll { $0.id == id }
        if savedView == id { savedView = nil }
        writeView(id.uuidString, nil)
    }

    private func writeView(_ key: String, _ text: String?) {
        writeBeside({ vault in try await vault.setShared(.views, key, text) }) { [weak self] in
            self?.queueReread(.views, edits: \.viewEdits) { self?.applyViews($0) }
        }
    }
}

// MARK: dropping a card on a column

extension BudStore {
    /// Drops a card of the center bud's board on one of its columns and, once the vault has
    /// written it, offers to take it back. Only the bud's front matter changes, as `BoardDrop`
    /// spells out: its tags, its state, its cancelled mark. A card that sits there already, or
    /// a bud that is not on this board, stays as it is; a drop `BoardDrop.refusal` turns down
    /// says why in a toast; closing a bud with open to-dos inside asks first, through the Close
    /// branch dialog, as a tick does. Returns whether the card moved.
    @discardableResult
    public func drop(_ id: UUID, on column: BoardColumn.Kind) -> Bool {
        let columns = board.columnTags
        guard board.card(id) != nil, let before = tree.bud(id),
              let drop = BoardDrop.of(before, on: column, columns: columns) else { return false }
        if let refusal = BoardDrop.refusal(of: before, on: column, columns: columns) {
            toasts.show(Undoable(message: refusal, systemImage: "exclamationmark.triangle"))
            return false
        }
        if drop.state == .done, tree.openCount(under: id) > 0 {
            modal = .closeBranch(id: id)
            return false
        }
        commit { $0.apply(drop, to: id) }
        write("move \(before.text)") { [self] _ in
            do {
                try await edit(id) { try await drop.write(to: $0, at: $1) }
            } catch {
                toasts.show(Undoable(message: BoardDrop.failure(on: column, title: before.text), systemImage: "exclamationmark.triangle"))
                throw Told()
            }
            toasts.show(Undoable(message: BoardDrop.message(on: column, title: before.text)) { [weak self] in
                Task { @MainActor in self?.undoDrop(id, drop, before: before) }
            })
        }
        return true
    }

    /// Takes the drop back, here and in the vault: what it wrote goes back as it was, and what
    /// changed since stays.
    private func undoDrop(_ id: UUID, _ drop: BoardDrop, before: Bud) {
        commit { $0.undo(drop, on: id, before: before) }
        write("move \(before.text) back") { [self] _ in try await edit(id) { try await drop.undo(to: $0, at: $1, before: before) } }
    }
}

// MARK: dropping a bud on a place of the day face

extension BudStore {
    /// What a drop on the day face writes, as `BudDrag` decides it, each with its toast and its
    /// Undo. Closing a to-do with open to-dos inside asks first, through the Close branch
    /// dialog, as a tick does. Returns whether the bud changed.
    @discardableResult
    public func land(_ id: UUID, on target: BudDropTarget) -> Bool {
        // A row of the sidebar never plans onto Today.
        guard let bud = tree.bud(id), target != .today || !isSidebarRow(id),
              let action = BudDrag.action(for: id, on: target, in: tree, today: today, calendar: calendar) else { return false }
        switch action {
        case .planToday:
            let old = bud.when
            planToday(id) { [self] in
                toasts.show(Undoable(message: "Planned \(bud.text) for today") { [weak self] in
                    Task { @MainActor in self?.setWhen(id, old) }
                })
            }
        case .unschedule:
            // A block of today's calendar back on the list: the day stays, the time comes off.
            return unschedule(id)
        case .move(let place):
            return move(id, under: place)
        case .archive:
            return fileInArchive(id)
        case .close:
            tick(id)
            return tree.bud(id)?.isDone == true
        case .reopen:
            // A finished chapter reopens in its area, with its own toast and Undo.
            if isFinishedChapter(id) {
                reopenFromArchive(id)
                return true
            }
            tick(id)
            toasts.show(Undoable(message: "Reopened \(bud.text)") { [weak self] in
                Task { @MainActor in self?.set(.done, on: [id]) }
            })
        }
        return true
    }

    /// Archive, from the Archive row or the bud menu: a to-do with open to-dos inside asks first,
    /// through the Close branch dialog, whether they close with it; any other files at once.
    /// Returns whether it was filed now.
    /// An area moves into the Archive place at once, with everything inside it as it is.
    @discardableResult
    public func fileInArchive(_ id: UUID) -> Bool {
        // Only what a drop on the Archive row takes: nothing already in the Archive.
        guard let bud = tree.bud(id), BudDrag.action(for: id, on: .archive, in: tree, today: today, calendar: calendar) == .archive
        else { return false }
        if BudDrag.isArea(bud) { return archiveArea(id) }
        if tree.openCount(under: id) > 0 {
            modal = .archiveBranch(id: id)
            return false
        }
        archive(id, cascade: false)
        return true
    }

    /// Files a to-do in the Archive: it closes, and with `cascade` every open to-do under it,
    /// and moves to the top level, where a closed thread is a finished chapter. Undo reopens
    /// exactly the ones that closed and puts it back where it was.
    /// An area moves into the Archive place instead, as `archiveArea` does.
    public func archive(_ id: UUID, cascade: Bool) {
        guard let bud = tree.bud(id) else { return }
        if BudDrag.isArea(bud) {
            archiveArea(id)
            return
        }
        let from = bud.parent
        let filed = ChapterCloses.Close(closed: today, area: area(of: id))
        // A done bud brought to the top level is filed by the move, with its area.
        if from != rootID { guard put(id, under: rootID) else { return } }
        var closed = tree
        let changed = closed.close(id, cascade: cascade)
        // A chapter already in the Archive keeps its close: nothing is written for Undo to take back.
        if !changed.isEmpty { set(.done, on: changed, filed: filed) }
        toasts.show(Undoable(message: "Archived \(bud.text)") { [weak self] in
            Task { @MainActor in
                self?.set(.open, on: changed)
                if from != rootID { self?.put(id, under: from) }
            }
        })
    }

    /// Moves an area, with everything inside it, into the Archive place, through the same move
    /// as any other, with the toast "Archived" and an Undo that puts it back at the top level
    /// where it stood. Nothing closes: what is open inside stays open. False for anything that
    /// is no area.
    @discardableResult
    func archiveArea(_ id: UUID) -> Bool {
        guard let bud = tree.bud(id), BudDrag.isArea(bud) else { return false }
        let name = AreaRow(bud).name
        let before = tree.orders(under: rootID)
        guard put(id, under: archiveID) else { return false }
        toasts.show(Undoable(message: "Archived \(name)") { [weak self] in
            Task { @MainActor in self?.unarchive(id, orders: before) }
        })
        return true
    }

    /// Puts an archived area back at the top level, and its number there when it had one.
    private func unarchive(_ id: UUID, orders before: [UUID: Double?]) {
        guard tree.bud(id)?.parent == archiveID, put(id, under: rootID) else { return }
        if case .some(.some) = before[id] { putBack(before, under: rootID) }
    }

    /// Restore, from the Archive page: an archived area moves back to the top level, with what
    /// is inside it, with the toast "Restored" and an Undo that archives it again.
    public func restoreFromArchive(_ id: UUID) {
        guard let bud = tree.bud(id), bud.parent == archiveID else { return }
        let name = AreaRow(bud).name
        guard put(id, under: rootID) else { return }
        toasts.show(Undoable(message: "Restored \(name)") { [weak self] in
            Task { @MainActor in
                guard let self, self.tree.bud(id)?.parent == rootID else { return }
                self.put(id, under: archiveID)
            }
        })
    }
}

#endif
