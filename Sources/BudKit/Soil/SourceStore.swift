import Foundation
#if canImport(Combine)
import Combine
#endif

/// What Bud keeps about a connected account besides its token.
public struct SourceConfig: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: SourceKind
    public var name: String
    /// Mail: the JMAP session resource. Calendar: the CalDAV server.
    public var session: URL?
    /// Mail: the mailbox the soil shows.
    public var mailbox: String?
    /// Calendar: the user name, and the calendars the soil shows. `calendar` is the first of them,
    /// kept for a device on a build that reads one.
    public var user: String?
    public var calendar: URL?
    public var calendars: [CalendarPick]?
    /// When it was connected, which keeps the roots in that order on every device.
    public var added: Date?

    /// One calendar of an account, with the name and the colour its server gave it. A pick
    /// saved before colours were read has none.
    public struct CalendarPick: Codable, Hashable, Sendable {
        public var url: URL
        public var name: String
        /// "#RRGGBB" or "#RRGGBBAA"; nil when the server gives none.
        public var color: String?

        public init(url: URL, name: String, color: String? = nil) {
            self.url = url
            self.name = name
            self.color = color
        }

        /// The calendar as the server lists it.
        public init(_ calendar: CalDAV.Calendar) {
            self.init(url: calendar.url, name: calendar.name, color: calendar.color)
        }
    }

    public init(
        id: String = UUID().uuidString, kind: SourceKind, name: String, session: URL? = nil, mailbox: String? = nil,
        user: String? = nil, calendars: [CalendarPick] = []
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.session = session
        self.mailbox = mailbox
        self.user = user
        pick(calendars)
        added = Date()
    }

    /// Reads these calendars, keeping the first in `calendar` for older builds.
    public mutating func pick(_ calendars: [CalendarPick]) {
        calendar = calendars.first?.url
        self.calendars = calendars.isEmpty ? nil : calendars
    }

    /// The calendars the account reads: the list, or the one an older build saved.
    public var calendarPicks: [CalendarPick] {
        calendars ?? calendar.map { [CalendarPick(url: $0, name: "")] } ?? []
    }

    /// The picks with the name and colour the server lists each under now; a pick the list no
    /// longer holds stays as it was, and an empty name from the server keeps the one it had.
    public static func updated(_ picks: [CalendarPick], from listed: [CalDAV.Calendar]) -> [CalendarPick] {
        picks.map { pick in
            guard let found = listed.first(where: { $0.url == pick.url }) else { return pick }
            var pick = pick
            if !found.name.isEmpty { pick.name = found.name }
            pick.color = found.color
            return pick
        }
    }
}

/// The accounts this device reads below the soil. It keeps their settings, reads each one whose
/// token this device holds, and shows the rest locked. Nothing it reads is written to the vault.
@MainActor
public final class SourceStore: ObservableObject {
    public static let shared = SourceStore(defaults: .standard, tokens: SourceStore.deviceTokens, http: NetworkHTTP())

    @Published public private(set) var configs: [SourceConfig]
    /// One per config, in the same order, with the items last read.
    @Published public private(set) var accounts: [SourceAccount] = []
    /// Why an account could not be read, by its id.
    @Published public private(set) var problems: [String: String] = [:]

    private let defaults: UserDefaults
    private let tokens: TokenStore
    private let http: HTTP
    /// Now; a test moves it.
    var clock: () -> Date = Date.init
    /// The calendar a calendar's span is counted in, in whole days and months; a test fixes it.
    var calendar: Calendar = .current
    /// What each mail account last read, so the next read can ask what changed first.
    private var seen: [String: (endpoint: JMAPMail.Endpoint, state: String?)] = [:]
    /// Each calendar's sync token, the span its events were last read over and when, by account
    /// and calendar. The items of each calendar are kept apart, so one whose token stands still is
    /// not read again over the same span; after an hour it is read anyway.
    private var calendarSeen: [String: (token: String?, span: DateInterval, at: Date)] = [:]
    private var calendarItems: [String: [SourceItem]] = [:]
    /// The calendar accounts whose password this device holds, made at each publish so a block
    /// asks no keychain whether it can be changed.
    private var writable: Set<String> = []
    /// The calendar accounts whose list of calendars was asked for this run, or whose picks were
    /// just made from one: a read of a calendar account asks for the list first, once a run, to
    /// bring the picks' names and colours up to date.
    private var calendarListRead: Set<String> = []
    /// The span each calendar is to be read over, by account and calendar: the month before
    /// today's through the month after it until the calendar views ask for more.
    private var calendarSpans: [String: DateInterval] = [:]
    /// The calendar accounts whose span widened since their last read, and the read that waits a
    /// moment for more asks before it runs, so paging through months reads once.
    private var spanWaiting: Set<String> = []
    var spanRead: Task<Void, Never>?
    /// How long a widened span waits before it is read; a test makes it nothing.
    var spanDelay: Duration = .milliseconds(300)
    /// The read running for each account, with its turn, so one account is read once at a time.
    private var reading: [String: (turn: Int, task: Task<Void, Never>)] = [:]
    private var turns = 0
    /// How far ahead the soil's calendar items reach from the start of today; the calendar views
    /// read the whole span.
    static let upcomingDays = 14
    /// Each Linear account's newest update and when it was last read in full; read again after an
    /// hour anyway, since an issue taken off you no longer counts as an update to your issues.
    private var linearSeen: [String: (updated: Date?, at: Date)] = [:]
    /// The same for each ClickUp account.
    private var clickupSeen: [String: (updated: Date?, at: Date)] = [:]
    /// Each GitHub search's ETag and the items it last gave, by account and search, so a search
    /// that answers nothing changed keeps them.
    private var githubTags: [String: String] = [:]
    private var githubItems: [String: [SourceItem]] = [:]
    private var items: [String: [SourceItem]] = [:]
    private var polling: Task<Void, Never>?

    static let configsKey = "sources"
    /// How often the soil reads its sources while the app runs.
    public static let interval: Duration = .seconds(120)

    nonisolated static var deviceTokens: TokenStore {
        #if canImport(Security)
        return KeychainTokens()
        #else
        return MemoryTokens()
        #endif
    }

    public init(defaults: UserDefaults, tokens: TokenStore, http: HTTP) {
        self.defaults = defaults
        self.tokens = tokens
        self.http = http
        if let known = defaults.string(forKey: Self.deviceKey) {
            device = known
        } else {
            device = UUID().uuidString
            defaults.set(device, forKey: Self.deviceKey)
        }
        let saved = defaults.data(forKey: Self.configsKey).flatMap { try? JSONDecoder().decode([SourceConfig].self, from: $0) }
        configs = saved ?? []
        publish()
    }

    // MARK: connecting mail

    /// Checks a session and token and hands back the mailboxes to choose from, the Inbox first.
    public func mailboxes(session: URL, token: String) async throws -> [JMAPMail.Mailbox] {
        let mail = JMAPMail(session: session, token: token, http: http)
        return try await mail.mailboxes(at: try await mail.endpoint())
    }

    /// Adds a mail account that reads one mailbox, keeps its token on this device, and reads it.
    @discardableResult
    public func connectMail(name: String, session: URL, token: String, mailbox: String) async -> SourceConfig {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = SourceConfig(kind: .mail, name: trimmed.isEmpty ? SourceKind.mail.name : trimmed, session: session, mailbox: mailbox)
        configs.append(config)
        save()
        await share(config)
        keep(token, for: config)
        publish()
        await read(config)
        return config
    }

    /// Keeps a token on this device, or says it could not.
    private func keep(_ token: String, for config: SourceConfig) {
        if !tokens.set(token, for: config.id) { problems[config.id] = "Couldn't keep the token on this device." }
    }

    // MARK: connecting a calendar

    /// Checks a server, user name and app password and hands back the calendars to choose from.
    public func calendars(server: URL, user: String, password: String) async throws -> [CalDAV.Calendar] {
        try await CalDAV(server: server, user: user, password: password, http: http).calendars()
    }

    /// Adds a calendar account that reads the calendars picked, keeps its password on this device,
    /// and reads it.
    @discardableResult
    public func connectCalendar(name: String, server: URL, user: String, password: String, calendars: [CalDAV.Calendar]) async -> SourceConfig {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = SourceConfig(
            kind: .calendar, name: trimmed.isEmpty ? SourceKind.calendar.name : trimmed, session: server, user: user,
            calendars: calendars.map(SourceConfig.CalendarPick.init))
        configs.append(config)
        // The picks were just made from the list.
        calendarListRead.insert(config.id)
        save()
        await share(config)
        keep(password, for: config)
        publish()
        await read(config)
        return config
    }

    /// Adds a calendar account that reads one calendar.
    @discardableResult
    public func connectCalendar(name: String, server: URL, user: String, password: String, calendar: URL) async -> SourceConfig {
        await connectCalendar(name: name, server: server, user: user, password: password, calendars: [CalDAV.Calendar(url: calendar, name: "")])
    }

    /// The calendars a connected account could read, found with the password this device keeps.
    public func calendars(of id: String) async throws -> [CalDAV.Calendar] {
        guard let config = configs.first(where: { $0.id == id }), let server = config.session, let user = config.user,
              let password = tokens.token(for: id)
        else { throw SourceError.unauthorized }
        return try await calendars(server: server, user: user, password: password)
    }

    /// The calendars a connected account reads.
    public func calendarPicks(of id: String) -> [SourceConfig.CalendarPick] {
        configs.first { $0.id == id }?.calendarPicks ?? []
    }

    /// Changes which calendars an account reads, and reads it again. An empty pick changes nothing:
    /// an account reads at least one calendar.
    public func setCalendars(_ id: String, _ calendars: [CalDAV.Calendar]) async {
        guard !calendars.isEmpty, let index = configs.firstIndex(where: { $0.id == id }) else { return }
        configs[index].pick(calendars.map(SourceConfig.CalendarPick.init))
        save()
        await share(configs[index])
        forgetCalendars(of: id)
        // The picks were just made from the list.
        calendarListRead.insert(id)
        await read(configs[index])
    }

    /// Reads an account's calendars from its server, once a run, and brings the picks' names and
    /// colours up to date in its settings. Settings sync, so an unchanged pick writes nothing. The
    /// picks to read with: the fresh ones, or the ones it has when nothing changed or the list
    /// could not be read. A list that could not be read is not asked for again this run.
    private func freshPicks(of config: SourceConfig, with cal: CalDAV) async -> [SourceConfig.CalendarPick] {
        let picks = config.calendarPicks
        guard calendarListRead.insert(config.id).inserted, let listed = try? await cal.calendars() else { return picks }
        let fresh = SourceConfig.updated(picks, from: listed)
        guard fresh != picks, let index = configs.firstIndex(where: { $0.id == config.id }) else { return picks }
        configs[index].pick(fresh)
        save()
        await share(configs[index])
        // Read again with the new names, which the items carry.
        Self.forget(config.id, in: &calendarSeen)
        return fresh
    }

    private func forgetCalendars(of id: String) {
        Self.forget(id, in: &calendarSeen)
        Self.forget(id, in: &calendarItems)
        Self.forget(id, in: &calendarSpans)
    }

    /// Takes out an account's entries from a dictionary keyed by account and calendar or search.
    private static func forget<Value>(_ id: String, in entries: inout [String: Value]) {
        entries = entries.filter { !$0.key.hasPrefix("\(id)#") }
    }

    // MARK: writing events

    /// A calendar a new event can go to: one a calendar account reads, with the account's
    /// password on this device.
    public struct EventCalendar: Hashable, Sendable, Identifiable {
        public let account: String
        public let url: URL
        /// The calendar's name, with its account's after it when more than one account reads
        /// calendars: "Home", "Home · Fastmail".
        public let name: String
        /// Its colour as the server gives it; nil for none.
        public var color: String? = nil
        public var id: String { Self.id(account: account, url: url) }

        /// The id of an account's calendar, which an event read from it is hidden or shown by.
        public static func id(account: String, url: URL) -> String { "\(account)#\(url.absoluteString)" }
    }

    static let lastEventCalendarKey = "lastEventCalendar"

    /// The calendars the accounts this device can read read, in the order the accounts read them,
    /// each with its colour. None without a calendar account this device can read.
    /// Whether this device holds a token comes from the accounts last published, so a view that
    /// lists them each render asks the Keychain nothing.
    public var readCalendars: [EventCalendar] {
        let held = Set(self.accounts.filter { !$0.locked }.map(\.id))
        let accounts = configs.filter { $0.kind == .calendar && $0.session != nil && $0.user != nil && held.contains($0.id) }
        return accounts.flatMap { config in
            config.calendarPicks.map { pick in
                let name = pick.name.isEmpty ? config.name : pick.name
                return EventCalendar(
                    account: config.id, url: pick.url, name: accounts.count > 1 && !pick.name.isEmpty ? "\(name) · \(config.name)" : name,
                    color: pick.color)
            }
        }
    }

    /// The calendars new events can go to, in the order the accounts read them, the one last
    /// written to first. None without a calendar account this device can read.
    public var eventCalendars: [EventCalendar] {
        let accounts = configs.filter(canWrite)
        let all = accounts.flatMap { config in
            config.calendarPicks.map { pick in
                let name = pick.name.isEmpty ? config.name : pick.name
                return EventCalendar(
                    account: config.id, url: pick.url, name: accounts.count > 1 && !pick.name.isEmpty ? "\(name) · \(config.name)" : name,
                    color: pick.color)
            }
        }
        guard let last = defaults.string(forKey: Self.lastEventCalendarKey), let i = all.firstIndex(where: { $0.id == last }) else { return all }
        var rest = all
        rest.remove(at: i)
        return [all[i]] + rest
    }

    /// Writes a new event to a calendar on its server and reads that calendar again, over a
    /// span that holds the event's day, so it shows. With `remember`, as from the event sheet,
    /// that calendar comes first next time; a duplicate leaves the order alone.
    public func createEvent(_ event: CalDAV.Event, in target: EventCalendar, remember: Bool = true) async throws {
        let (config, cal) = try client(for: target.account)
        try await cal.create(event, in: target.url, now: clock(), zone: calendar.timeZone)
        if remember { defaults.set(target.id, forKey: Self.lastEventCalendarKey) }
        await readAgain(config, calendar: target.url, covering: event.start)
    }

    // MARK: changing events

    /// Whether this device can write to an account: a calendar account with its server, user
    /// name and password here.
    private func canWrite(_ config: SourceConfig) -> Bool {
        config.kind == .calendar && config.session != nil && config.user != nil && tokens.token(for: config.id) != nil
    }

    /// An account's settings and a client that writes to its server with the password here.
    private func client(for account: String) throws -> (SourceConfig, CalDAV) {
        guard let config = configs.first(where: { $0.id == account }), let server = config.session, let user = config.user,
              let password = tokens.token(for: config.id)
        else { throw SourceError.notHeld }
        return (config, CalDAV(server: server, user: user, password: password, http: http))
    }

    /// Whether this device can change or delete an event: it holds its account's password, Bud
    /// knows the object it lives in and that object's etag, and it does not repeat.
    public func canEdit(_ event: CalendarEvent) -> Bool {
        writable.contains(event.account) && event.resource != nil && event.etag != nil && !event.repeats
    }

    /// Statuses that say the object is not the one read: changed since (412), or gone (404, 410).
    /// The calendar is read again as the server has it, and the change is not made.
    static func changedElsewhere(_ error: Error) -> Bool {
        guard case .status(let code)? = error as? SourceError else { return false }
        return [404, 410, 412].contains(code)
    }

    /// Writes an event's fields over the object it was read from, only while the server still
    /// holds the object as it was read. The block moves at once, before its calendar is read
    /// again. An object changed or gone since has its calendar read again, and the error thrown.
    public func updateEvent(_ event: CalDAV.Event, of item: CalendarEvent) async throws {
        let (config, cal, resource, etag) = try writer(for: item)
        do {
            try await cal.update(event, at: resource, etag: etag, now: clock(), zone: calendar.timeZone)
        } catch where Self.changedElsewhere(error) {
            await readAgain(config, calendar: item.calendar, covering: nil)
            throw error
        }
        change(item) { found in
            found.title = event.title
            found.date = event.start
            found.end = event.end
            found.location = event.location
            found.notes = event.notes
        }
        await readAgain(config, calendar: item.calendar, covering: event.start)
    }

    /// Takes an event's object out of its calendar, and hands back the object's text as the
    /// server held it, fetched first, so Undo can put it back. The block goes at once.
    public func deleteEvent(_ item: CalendarEvent) async throws -> String {
        let (config, cal, resource, etag) = try writer(for: item)
        let text: String
        do {
            text = try await cal.object(at: resource)
            try await cal.delete(at: resource, etag: etag)
        } catch where Self.changedElsewhere(error) {
            await readAgain(config, calendar: item.calendar, covering: nil)
            throw error
        }
        change(item)
        await readAgain(config, calendar: item.calendar, covering: nil)
        return text
    }

    /// Puts an object taken out back where it was, and reads its calendar again.
    public func restoreEvent(text: String, at url: URL, in account: String) async throws {
        let (config, cal) = try client(for: account)
        try await cal.put(text: text, at: url)
        let pick = config.calendarPicks.first { url.absoluteString.hasPrefix($0.url.absoluteString) }
        await readAgain(config, calendar: pick?.url, covering: nil)
    }

    /// The account, a client for it, and the object and etag a change to `item` writes against.
    /// A repeat is not changed here.
    private func writer(for item: CalendarEvent) throws -> (SourceConfig, CalDAV, URL, String) {
        guard !item.repeats else { throw SourceError.unreadable("repeat") }
        let (config, cal) = try client(for: item.account)
        guard let resource = item.resource, let etag = item.etag else { throw SourceError.unreadable("resource") }
        return (config, cal, resource, etag)
    }

    /// Changes an event in the calendar it was read from, or takes it out with no `edit`, and
    /// shows it at once. Another calendar of the account holding the same event keeps its copy,
    /// which then shows in its place.
    private func change(_ item: CalendarEvent, _ edit: ((inout SourceItem) -> Void)? = nil) {
        guard let config = configs.first(where: { $0.id == item.account }) else { return }
        let id = item.uid
        let keys = config.calendarPicks.map { "\(config.id)#\($0.url.absoluteString)" }
        let own = item.calendar.map { "\(config.id)#\($0.absoluteString)" }
        for key in keys where own == nil || key == own {
            calendarItems[key] = calendarItems[key]?.compactMap { found in
                guard found.id == id else { return found }
                guard let edit else { return nil }
                var found = found
                edit(&found)
                return found
            }
        }
        // As a read puts them together: each calendar in turn, an event in two of them once.
        var ids = Set<String>()
        items[config.id] = keys.flatMap { calendarItems[$0] ?? [] }.filter { ids.insert($0.id).inserted }
        publish()
    }

    /// Reads a calendar of an account again, every one of them when it is not known, over a span
    /// that holds `day` when one is given.
    private func readAgain(_ config: SourceConfig, calendar url: URL?, covering day: Date?) async {
        let named = config.calendarPicks.filter { $0.url == url }
        let picks = named.isEmpty ? config.calendarPicks : named
        for pick in picks {
            let key = "\(config.id)#\(pick.url.absoluteString)"
            if let day {
                let interval = CalendarRange.day.interval(containing: day, calendar: calendar)
                calendarSpans[key] = EventSpan.widened(span(of: key), toCover: interval, now: clock(), calendar: calendar)
            }
            calendarSeen[key] = nil
        }
        await read(config)
    }

    // MARK: connecting with a token alone

    /// Checks a token of an account that needs nothing else, and hands back what it reads: the
    /// Linear workspace, the GitHub login, the ClickUp user. Mail and calendars ask for more and have their own.
    public func check(_ kind: SourceKind, token: String) async throws -> String {
        switch kind {
        case .linear: return try await LinearIssues(token: token, http: http).workspace()
        case .github: return try await GitHubItems(token: token, http: http).user()
        case .clickup: return try await ClickUpTasks(token: token, http: http).user().name
        case .mail, .calendar: throw SourceError.unreadable("kind")
        }
    }

    /// Adds an account a token alone reads, keeps the token on this device, and reads it.
    @discardableResult
    public func connect(_ kind: SourceKind, name: String, token: String) async -> SourceConfig {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = SourceConfig(kind: kind, name: trimmed.isEmpty ? kind.name : trimmed)
        configs.append(config)
        save()
        await share(config)
        keep(token, for: config)
        publish()
        await read(config)
        return config
    }

    private func forgetGitHub(of id: String) {
        Self.forget(id, in: &githubTags)
        Self.forget(id, in: &githubItems)
    }

    /// Signs this device in to an account another device connected.
    public func signIn(_ id: String, token: String) async {
        guard let config = configs.first(where: { $0.id == id }) else { return }
        keep(token, for: config)
        publish()
        await read(config)
    }

    /// Forgets an account and its token on this device.
    public func disconnect(_ id: String) {
        tokens.set(nil, for: id)
        configs.removeAll { $0.id == id }
        items[id] = nil
        seen[id] = nil
        forgetCalendars(of: id)
        calendarListRead.remove(id)
        spanWaiting.remove(id)
        linearSeen[id] = nil
        clickupSeen[id] = nil
        forgetGitHub(of: id)
        problems[id] = nil
        removed.insert(id)
        waiting.remove(id)
        save()
        publish()
        if let vault {
            Task {
                try? await vault.setShared(.sources, id, nil)
                try? await vault.setShared(.leases, id, nil)
            }
        }
    }

    // MARK: reading

    /// Reads every account this device holds a token for.
    public func refresh() async {
        for config in configs { await read(config) }
    }

    /// Reads now and then every `interval` until `stop`.
    public func start() {
        guard polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    public func stop() {
        polling?.cancel()
        polling = nil
    }

    /// Reads an account once whatever is reading it now has finished, so two reads never overlap
    /// and the later one is not overwritten by an earlier, narrower one. The account is read as it
    /// stands when its turn comes; one disconnected meanwhile is not read.
    private func read(_ config: SourceConfig) async {
        let id = config.id
        while let running = reading[id] { await running.task.value }
        turns += 1
        let turn = turns
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if let current = self.configs.first(where: { $0.id == id }) { await self.readNow(current) }
            if self.reading[id]?.turn == turn { self.reading[id] = nil }
        }
        reading[id] = (turn, task)
        await task.value
    }

    private func readNow(_ config: SourceConfig) async {
        guard let token = tokens.token(for: config.id) else { return publish() }
        do {
            switch config.kind {
            case .mail:
                guard let session = config.session, let mailbox = config.mailbox else { return }
                let mail = JMAPMail(session: session, token: token, http: http)
                let endpoint: JMAPMail.Endpoint
                if let known = seen[config.id]?.endpoint { endpoint = known } else { endpoint = try await mail.endpoint() }
                if let state = seen[config.id]?.state, !(try await mail.changed(at: endpoint, since: state)) { break }
                let window = try await mail.window(at: endpoint, mailbox: mailbox)
                items[config.id] = window.items
                seen[config.id] = (endpoint, window.state)
            case .calendar:
                guard let server = config.session, let user = config.user else { return }
                guard !config.calendarPicks.isEmpty else { return }
                let cal = CalDAV(server: server, user: user, password: token, http: http)
                let picks = await freshPicks(of: config, with: cal)
                let now = clock()
                spanWaiting.remove(config.id)
                var all: [SourceItem] = []
                for pick in picks {
                    let key = "\(config.id)#\(pick.url.absoluteString)"
                    // The months around today stay in as the days go by.
                    let span = EventSpan.widened(span(of: key), toCover: EventSpan.initial(now: now, calendar: calendar), now: now, calendar: calendar)
                    calendarSpans[key] = span
                    let syncToken = try await cal.syncToken(of: pick.url)
                    if let last = calendarSeen[key], let syncToken, last.token == syncToken, last.span == span, now.timeIntervalSince(last.at) < 3600 {
                        all += calendarItems[key] ?? []
                        continue
                    }
                    // Each item knows its calendar, which a change to it reads again, and its
                    // colour; with several calendars, its second line says which one it came from.
                    let read = try await cal.window(of: pick.url, span: span).map { item in
                        var item = item
                        if picks.count > 1, !pick.name.isEmpty {
                            item.detail = [pick.name, item.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        }
                        if !pick.name.isEmpty { item.calendar = pick.name }
                        item.color = pick.color
                        item.calendarURL = pick.url
                        return item
                    }
                    calendarItems[key] = read
                    calendarSeen[key] = (syncToken, span, now)
                    all += read
                }
                // An event in two of them, as an invitation a shared calendar also holds, shows once.
                var ids = Set<String>()
                items[config.id] = all.filter { ids.insert($0.id).inserted }
            case .linear:
                let linear = LinearIssues(token: token, http: http)
                let now = clock()
                var newest = linearSeen[config.id]?.updated
                if let last = linearSeen[config.id], let since = last.updated, now.timeIntervalSince(last.at) < 3600 {
                    guard let update = try await linear.changed(since: since) else { break }
                    newest = update
                }
                let window = try await linear.window()
                items[config.id] = window.items
                // The later of the two: a closed issue's update is newer than any open one's.
                let updated = [newest, window.updated].compactMap { $0 }.max()
                linearSeen[config.id] = (updated, now)
            case .clickup:
                // As Linear: a task taken off you is no update to your tasks, so an hour reads all.
                let clickup = ClickUpTasks(token: token, http: http)
                let now = clock()
                var newest = clickupSeen[config.id]?.updated
                if let last = clickupSeen[config.id], let since = last.updated, now.timeIntervalSince(last.at) < 3600 {
                    guard let update = try await clickup.changed(since: since) else { break }
                    newest = update
                }
                let window = try await clickup.window()
                items[config.id] = window.items
                let updated = [newest, window.updated].compactMap { $0 }.max()
                clickupSeen[config.id] = (updated, now)
            case .github:
                let github = GitHubItems(token: token, http: http)
                var all: [SourceItem] = []
                for query in GitHubItems.Query.allCases {
                    let key = "\(config.id)#\(query.rawValue)"
                    let read = try await github.search(query, tag: githubTags[key])
                    if let found = read.items { githubItems[key] = found }
                    githubTags[key] = read.tag
                    all += githubItems[key] ?? []
                }
                // A pull request of yours whose review you were asked for shows once, where it
                // presses most.
                var ids = Set<String>()
                items[config.id] = all.filter { ids.insert($0.id).inserted }
            }
            problems[config.id] = nil
            readAt[config.id] = clock()
        } catch SourceError.unauthorized {
            problems[config.id] = "The token was refused. Sign in again on this device."
            seen[config.id] = nil
            forgetCalendars(of: config.id)
            linearSeen[config.id] = nil
            clickupSeen[config.id] = nil
            forgetGitHub(of: config.id)
        } catch {
            problems[config.id] = "Couldn't reach \(config.name). Bud will try again."
        }
        publish()
    }

    // MARK: the span the calendars are read over

    /// The span a calendar is to be read over: the one it has, or the months around today.
    private func span(of key: String) -> DateInterval {
        calendarSpans[key] ?? EventSpan.initial(now: clock(), calendar: calendar)
    }

    /// Asks for the events of `interval`, as a calendar view does for what it shows. Each calendar
    /// whose span does not hold it widens to month edges and is read again a moment later, so a
    /// quick run of asks reads once.
    public func wants(_ interval: DateInterval) {
        let now = clock()
        for config in configs where config.kind == .calendar {
            for pick in config.calendarPicks {
                let key = "\(config.id)#\(pick.url.absoluteString)"
                let span = span(of: key)
                guard !(span.start <= interval.start && interval.end <= span.end) else { continue }
                let wider = EventSpan.widened(span, toCover: interval, now: now, calendar: calendar)
                guard wider != span else { continue }
                calendarSpans[key] = wider
                if !spanWaiting.contains(config.id), tokens.token(for: config.id) != nil { spanWaiting.insert(config.id) }
            }
        }
        guard !spanWaiting.isEmpty else { return }
        spanRead?.cancel()
        let delay = spanDelay
        spanRead = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            for config in self.configs where self.spanWaiting.contains(config.id) { await self.read(config) }
        }
    }

    /// Where a calendar account's events stop being known: the end of the narrowest span its
    /// calendars were last read over, the midnight after its last day. Nil before each was read.
    private func loadedEnd(of config: SourceConfig) -> Date? {
        var ends: [Date] = []
        for pick in config.calendarPicks {
            guard let seen = calendarSeen["\(config.id)#\(pick.url.absoluteString)"] else { return nil }
            ends.append(seen.span.end)
        }
        return ends.min()
    }

    private func publish() {
        writable = Set(configs.filter(canWrite).map(\.id))
        let today = calendar.startOfDay(for: clock())
        let ahead = calendar.date(byAdding: .day, value: Self.upcomingDays, to: today) ?? today
        accounts = configs.map { config in
            let read = (items[config.id] ?? []).filter { !$0.cancelled }
            guard config.kind == .calendar else {
                return SourceAccount(id: config.id, kind: config.kind, name: config.name, locked: tokens.token(for: config.id) == nil, items: read)
            }
            // The soil shows what comes next; the calendar views read every event of the span.
            let upcoming = read.filter { item in
                guard let start = item.date else { return false }
                return start < ahead && max(item.end ?? start, start) >= today
            }
            return SourceAccount(
                id: config.id, kind: config.kind, name: config.name, locked: tokens.token(for: config.id) == nil,
                items: upcoming, events: read, calendars: config.calendarPicks.count)
        }
        refreshed += 1
    }

    // MARK: keeping planted buds live

    /// Counts the reads, so a store can keep its planted buds live after each one.
    @Published public private(set) var refreshed = 0
    /// When each account was last read without a problem.
    public private(set) var readAt: [String: Date] = [:]

    /// What this device can say now about planted items, by `from` key: seen, gone, or left out
    /// when it cannot tell: no token here, a problem reading, or an event outside the span read.
    /// `when` is the bud's day, which says whether a calendar event should have been read.
    public func sightings(for planted: [(from: String, when: Date?)]) async -> [String: Sighting] {
        var found: [String: Sighting] = [:]
        let now = clock()
        for kind in SourceKind.allCases {
            let accounts = configs.filter { $0.kind == kind }
            let readable = accounts.filter { problems[$0.id] == nil && readAt[$0.id] != nil && tokens.token(for: $0.id) != nil }
            let mine = planted.filter { SourceRowText.origin($0.from).kind == kind }
            guard !readable.isEmpty, !mine.isEmpty else { continue }
            // Only when every account of this kind was read can an item missing from all of them be gone.
            let everyone = readable.count == accounts.count
            for config in readable {
                for item in items[config.id] ?? [] where found[kind.key(item.id)] == nil {
                    found[kind.key(item.id)] = .seen(item)
                }
            }
            var left = mine.filter { found[$0.from] == nil }
            switch kind {
            case .calendar:
                // A bud keeps the day only, so today and the days before are never said to be gone.
                // From tomorrow, an event inside the span every calendar was read over that none
                // of them showed is gone.
                let ends = readable.map(loadedEnd(of:))
                guard everyone, !ends.contains(where: { $0 == nil }), let end = ends.compactMap({ $0 }).min(),
                      let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else { break }
                for item in left {
                    if let when = item.when, when >= tomorrow, when < end { found[item.from] = .gone }
                }
            case .mail:
                var missingEverywhere = Set(left.map { SourceRowText.origin($0.from).id })
                var answered = 0
                for config in readable where !left.isEmpty {
                    guard let token = tokens.token(for: config.id), let session = config.session,
                          let endpoint = seen[config.id]?.endpoint else { continue }
                    let ids = left.map { SourceRowText.origin($0.from).id }
                    guard let answer = try? await JMAPMail(session: session, token: token, http: http).emails(at: endpoint, ids: ids) else { continue }
                    answered += 1
                    for item in answer.found {
                        found[kind.key(item.id)] = .seen(item)
                        missingEverywhere.remove(item.id)
                    }
                    left = left.filter { found[$0.from] == nil }
                }
                if everyone, answered == readable.count {
                    for id in missingEverywhere { found[kind.key(id)] = .gone }
                }
            case .linear:
                // A closed issue leaves the window but is still there to read.
                await lookUp(left, of: kind, readable: readable, everyone: everyone, into: &found) { token, ids in
                    try await LinearIssues(token: token, http: http).issues(ids)
                }
            case .github:
                // A closed issue or merged pull request leaves the searches but is still there to read.
                await lookUp(left, of: kind, readable: readable, everyone: everyone, into: &found) { token, ids in
                    try await GitHubItems(token: token, http: http).issues(ids)
                }
            case .clickup:
                // A closed or reassigned task leaves the window but is still there to read.
                await lookUp(left, of: kind, readable: readable, everyone: everyone, into: &found) { token, ids in
                    try await ClickUpTasks(token: token, http: http).tasks(ids)
                }
            }
        }
        return found.filter { key, _ in planted.contains { $0.from == key } }
    }

    /// Asks each readable account of a kind for the planted items its window did not show, with
    /// `ask`, which says which were found and which the account no longer has. Found ones are
    /// seen; one every account said it no longer has is gone, once every account answered. One no
    /// account could answer for, unreadable there or a read that failed, is left out.
    private func lookUp(
        _ left: [(from: String, when: Date?)], of kind: SourceKind, readable: [SourceConfig], everyone: Bool,
        into found: inout [String: Sighting], ask: (String, [String]) async throws -> (found: [SourceItem], missing: [String])
    ) async {
        var left = left
        var missingEverywhere = Set(left.map { SourceRowText.origin($0.from).id })
        var answered = 0
        for config in readable where !left.isEmpty {
            guard let token = tokens.token(for: config.id) else { continue }
            let ids = left.map { SourceRowText.origin($0.from).id }
            guard let answer = try? await ask(token, ids) else { continue }
            answered += 1
            for item in answer.found { found[kind.key(item.id)] = .seen(item) }
            missingEverywhere.formIntersection(answer.missing)
            left = left.filter { found[$0.from] == nil }
        }
        if everyone, answered == readable.count {
            for id in missingEverywhere { found[kind.key(id)] = .gone }
        }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(configs), forKey: Self.configsKey)
    }

    // MARK: the list and the leases in the vault

    /// Which device keeps an account's planted buds live, until when, and when it last synced.
    public struct Lease: Codable, Hashable, Sendable {
        public var holder: String
        public var name: String
        public var until: Date
        public var synced: Date
    }

    private var vault: Vault?
    public private(set) var leases: [String: Lease] = [:]
    /// What this device is called on a source row: "Mac", "iPad".
    public var deviceName = "This device"
    /// This install, as a lease names it.
    public let device: String
    nonisolated static let deviceKey = "sourceDevice"
    static let movedKey = "sourcesMovedToVault"
    /// How long a lease runs without renewal: a few reads, so a device that went away hands over soon.
    public static let leaseLength: TimeInterval = 600

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Keeps the list of sources in the vault from now on, so every device sees it. A list this
    /// device kept before moves there the first time.
    public func use(_ vault: Vault) async {
        self.vault = vault
        await reloadShared()
    }

    /// Reads the list and the leases again, after a sync brought someone else's changes.
    public func reloadShared() async {
        guard let vault else { return }
        // What was here before the read: an account connected while this reads is kept.
        let known = Set(configs.map(\.id))
        guard var stored = try? await vault.shared(.sources) else { return }
        // Once only, the accounts this device kept itself join the vault's list; after that an
        // account missing from the vault was disconnected somewhere. Also the ones connected
        // before the vault was attached.
        let unshared = defaults.bool(forKey: Self.movedKey) ? configs.filter { waiting.contains($0.id) } : configs
        var moved = true
        for config in unshared where stored[config.id] == nil && !removed.contains(config.id) {
            guard let text = await share(config) else { moved = false; continue }
            waiting.remove(config.id)
            stored[config.id] = text
        }
        if moved { defaults.set(true, forKey: Self.movedKey) }
        var list = stored.filter { !removed.contains($0.key) }.values
            .compactMap { try? Self.decoder.decode(SourceConfig.self, from: Data($0.utf8)) }
        let ids = Set(list.map(\.id))
        // Kept too: one connected while this read, and one whose share has not landed yet.
        list += configs.filter {
            (!known.contains($0.id) || waiting.contains($0.id) || sharing.contains($0.id))
                && !ids.contains($0.id) && !removed.contains($0.id)
        }
        list.sort { ($0.added ?? .distantPast, $0.id) < ($1.added ?? .distantPast, $1.id) }
        let leased = (try? await vault.shared(.leases)) ?? [:]
        leases = leased.compactMapValues { try? Self.decoder.decode(Lease.self, from: Data($0.utf8)) }
        if list != configs {
            // An account whose calendars another device changed is read afresh.
            for config in list where configs.first(where: { $0.id == config.id })?.calendarPicks != config.calendarPicks {
                forgetCalendars(of: config.id)
            }
            configs = list
            save()
            publish()
        }
    }

    /// Puts an account's settings in the vault and hands back what was written; nil when it could
    /// not, or before a vault is attached, when it waits for one.
    @discardableResult
    private func share(_ config: SourceConfig) async -> String? {
        guard let vault, let data = try? Self.encoder.encode(config) else {
            waiting.insert(config.id)
            return nil
        }
        let text = String(decoding: data, as: UTF8.self)
        sharing.insert(config.id)
        defer { sharing.remove(config.id) }
        do {
            try await vault.setShared(.sources, config.id, text)
            // Disconnected while it was being written: the removal may have landed first.
            if removed.contains(config.id) {
                try? await vault.setShared(.sources, config.id, nil)
                return nil
            }
            return text
        } catch {
            waiting.insert(config.id)
            return nil
        }
    }

    /// Accounts whose settings are being written to the vault.
    private var sharing: Set<String> = []
    /// Accounts connected here and not yet in the vault.
    private var waiting: Set<String> = []
    /// Accounts disconnected here, which a read of the vault before the removal lands must not bring back.
    private var removed: Set<String> = []

    /// Takes or renews the lease of each account this device reads, unless another device holds
    /// one that still runs, and says which kinds this device keeps live now.
    public func holdLeases() async -> Set<SourceKind> {
        let now = clock()
        if let vault {
            let leased = (try? await vault.shared(.leases)) ?? [:]
            leases = leased.compactMapValues { try? Self.decoder.decode(Lease.self, from: Data($0.utf8)) }
        }
        // A kind is kept live here when this device holds the lease of any of its accounts; two
        // devices holding two accounts of one kind write the same values, which merge as one.
        var held = Set<SourceKind>()
        for config in configs where problems[config.id] == nil && readAt[config.id] != nil && tokens.token(for: config.id) != nil {
            if let lease = leases[config.id], lease.holder != device, lease.until > now { continue }
            held.insert(config.kind)
            // Renewed only when half run out: each write is history the vault keeps.
            if let lease = leases[config.id], lease.holder == device, lease.until.timeIntervalSince(now) > Self.leaseLength / 2 {
                continue
            }
            let lease = Lease(holder: device, name: deviceName, until: now.addingTimeInterval(Self.leaseLength), synced: now)
            leases[config.id] = lease
            if let vault, let data = try? Self.encoder.encode(lease) {
                try? await vault.setShared(.leases, config.id, String(decoding: data, as: UTF8.self))
            }
        }
        return held
    }

    /// The latest sync of any account of this kind, and the device that ran it.
    public func lastSync(of kind: SourceKind) -> Lease? {
        configs.filter { $0.kind == kind }.compactMap { leases[$0.id] }.max { $0.synced < $1.synced }
    }
}
