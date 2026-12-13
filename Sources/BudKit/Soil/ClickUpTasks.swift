import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// ClickUp over its REST API: a personal API token reads the open tasks assigned to you in every
/// workspace it reaches, and asks what was updated since the last read before reading again.
public struct ClickUpTasks: Sendable {
    public let token: String
    public let http: HTTP
    public var endpoint = URL(string: "https://api.clickup.com/api/v2")!
    /// How many pages of tasks one workspace gives the window: three pages of a hundred. ClickUp
    /// allows a hundred requests a minute, so a huge workspace stops at 300 tasks rather than
    /// paging on.
    public var pages = 3

    public init(token: String, http: HTTP = NetworkHTTP()) {
        self.token = token
        self.http = http
    }

    /// The user the token signs in as, which also checks the token: the id the task filter needs
    /// and the name the account takes.
    public func user() async throws -> (id: Int, name: String) {
        let json = try await read("user")
        guard let user = json["user"] as? [String: Any], let id = (user["id"] as? NSNumber)?.intValue ?? (user["id"] as? String).flatMap(Int.init) else {
            throw SourceError.unreadable("user")
        }
        let name = (user["username"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? SourceKind.clickup.name
        return (id, name)
    }

    /// What one read asks with: the user the task filter names and the workspaces to ask in,
    /// fetched once per read so a refresh that finds a change does not ask for them twice.
    public struct Session: Sendable {
        public let user: Int
        public let teams: [String]

        public init(user: Int, teams: [String]) {
            self.user = user
            self.teams = teams
        }
    }

    /// The user and the workspaces, which also checks the token.
    public func session() async throws -> Session {
        let user = try await user()
        return Session(user: user.id, teams: try await teams())
    }

    /// The ids of the workspaces the token reaches.
    func teams() async throws -> [String] {
        let json = try await read("team")
        guard let teams = json["teams"] as? [[String: Any]] else { throw SourceError.unreadable("teams") }
        return teams.compactMap { Self.text($0["id"]) }
    }

    /// The open tasks assigned to you in every workspace, each once, and the newest update among
    /// them to ask for changes since.
    public func window() async throws -> (items: [SourceItem], updated: Date?) {
        try await window(in: session())
    }

    public func window(in session: Session) async throws -> (items: [SourceItem], updated: Date?) {
        var items: [SourceItem] = []
        var ids = Set<String>()
        var updated: Date?
        for team in session.teams {
            for page in 0..<pages {
                let json = try await read("team/\(team)/task", Self.filter(session, closed: false) + [("page", String(page))])
                guard let tasks = json["tasks"] as? [[String: Any]] else { throw SourceError.unreadable("tasks") }
                for task in tasks {
                    if let date = Self.instant(task["date_updated"]) { updated = max(updated ?? date, date) }
                    guard let item = Self.item(task), ids.insert(item.id).inserted else { continue }
                    items.append(item)
                }
                if Self.last(json, tasks) { break }
            }
        }
        return (items, updated)
    }

    /// When the newest update after `since` to a task assigned to you was made, in any workspace,
    /// closed ones included; nil when there was none. A reply Bud cannot read, or more changes
    /// than one page holds, counts as an update at `since`, so the window is read and its own
    /// newest update becomes the cursor; this device's clock never stands in for ClickUp's.
    public func changed(since: Date) async throws -> Date? {
        try await changed(since: since, in: session())
    }

    public func changed(since: Date, in session: Session) async throws -> Date? {
        let after = String(Int64((since.timeIntervalSince1970 * 1000).rounded(.down)))
        var newest: Date?
        for team in session.teams {
            let json = try await read("team/\(team)/task", Self.filter(session, closed: true) + [("date_updated_gt", after), ("page", "0")])
            guard let tasks = json["tasks"] as? [[String: Any]], Self.last(json, tasks) else { return since }
            for task in tasks {
                let date = Self.instant(task["date_updated"]) ?? since
                newest = max(newest ?? date, date)
            }
        }
        return newest
    }

    /// The tasks assigned to the session's user, newest update first. The window and the changes
    /// ask with the same order; were ClickUp's order the other way, the full read every hour
    /// corrects whatever the cap or the cursor missed.
    private static func filter(_ session: Session, closed: Bool) -> [(String, String)] {
        [
            ("assignees[]", String(session.user)), ("subtasks", "true"), ("include_closed", closed ? "true" : "false"),
            ("order_by", "updated"), ("reverse", "true"),
        ]
    }

    /// Whether a page of tasks is the last: as ClickUp says, or a page short of a hundred.
    private static func last(_ json: [String: Any], _ tasks: [[String: Any]]) -> Bool {
        json["last_page"] as? Bool ?? (tasks.count < 100)
    }

    /// Particular tasks by the id a planted bud carries, whatever their state or assignee now: the
    /// ones found, under the id they were asked by, and the ids no workspace of this token has.
    /// A custom id is asked of each workspace in turn until one answers. One ClickUp would not
    /// answer for, refused or failed, is in neither list: a task in a workspace the token does
    /// not reach answers 401, and only `user()` says whether the token itself is refused. They
    /// are read at once, in the order asked.
    public func tasks(_ ids: [String], teams known: [String]? = nil) async throws -> (found: [SourceItem], missing: [String]) {
        var teams: [String] = []
        if ids.contains(where: Self.custom) {
            if let known { teams = known } else { teams = try await self.teams() }
            // No workspace to ask in is no answer at all, not every task gone.
            guard !teams.isEmpty else { throw SourceError.unreadable("teams") }
        }
        let answers = try await withThrowingTaskGroup(of: (Int, SourceItem?, Bool).self) { group in
            for (i, id) in ids.enumerated() {
                let asks: [[(String, String)]] = Self.custom(id) ? teams.map { [("custom_task_ids", "true"), ("team_id", $0)] } : [[]]
                group.addTask {
                    var gone = true
                    for query in asks {
                        let reply = try await get("task/\(id)", query, refused: [])
                        switch reply.status {
                        case 404, 410: continue
                        case 200..<300:
                            guard let json = Self.json(reply.body), var item = Self.item(json) else { throw SourceError.unreadable("task") }
                            item.id = id
                            return (i, item, false)
                        default: gone = false
                        }
                    }
                    return (i, nil, gone)
                }
            }
            var answers: [(Int, SourceItem?, Bool)] = []
            for try await answer in group { answers.append(answer) }
            return answers.sorted { $0.0 < $1.0 }
        }
        return (answers.compactMap(\.1), answers.filter(\.2).map { ids[$0.0] })
    }

    /// One task as a soil item: its name, the folder, list and status, due day and priority; a
    /// to-do until its status is closed or done, or it is archived. ClickUp has no cancelled. The
    /// id is the custom one when the workspace gives tasks one, as the task's link shows it.
    static func item(_ task: [String: Any]) -> SourceItem? {
        guard let id = text(task["custom_id"]) ?? text(task["id"]) else { return nil }
        let title = (task["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
        let folder = task["folder"] as? [String: Any]
        let status = task["status"] as? [String: Any]
        let type = status?["type"] as? String
        let detail = [
            (folder?["hidden"] as? Bool ?? false) ? nil : text(folder?["name"]),
            text((task["list"] as? [String: Any])?["name"]),
            text(status?["status"])?.firstCapitalized,
        ].compactMap { $0 }.joined(separator: " · ")
        let closed = type == "closed" || type == "done" || (task["archived"] as? Bool ?? false)
        return SourceItem(
            id: id, title: title, detail: detail.isEmpty ? nil : detail,
            date: instant(task["due_date"]).map { day($0) },
            priority: priority((task["priority"] as? [String: Any])?["priority"] as? String),
            todo: !closed, cancelled: false,
            url: (task["url"] as? String).flatMap(URL.init(string:))
        )
    }

    /// The day a due date falls on, midnight here. ClickUp keeps a due date with no time at
    /// 04:00 in the zone of whoever set it, so the instant alone can fall on the day before
    /// where this device is. The day is the UTC calendar day of the instant eight hours on, which
    /// is the day that was set for every setter from UTC-11 to UTC+12; then midnight of that day
    /// in this device's zone.
    static func day(_ instant: Date, in calendar: Calendar = .current) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let parts = utc.dateComponents([.year, .month, .day], from: instant.addingTimeInterval(8 * 3600))
        return calendar.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day)) ?? calendar.startOfDay(for: instant)
    }

    /// Urgent 1 to low 4, as Linear numbers them; nil for none.
    static func priority(_ name: String?) -> Int? {
        switch name?.lowercased() {
        case "urgent": return 1
        case "high": return 2
        case "normal": return 3
        case "low": return 4
        default: return nil
        }
    }

    /// A custom task id, as `PRJ-12`: a dash and letters. ClickUp's own ids have no dash.
    static func custom(_ id: String) -> Bool {
        id.contains("-") && id.contains(where: \.isLetter)
    }

    /// Milliseconds since the epoch, as a string or a number.
    static func instant(_ value: Any?) -> Date? {
        let ms: Double?
        if let number = value as? NSNumber { ms = number.doubleValue } else { ms = (value as? String).flatMap(Double.init) }
        return ms.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    /// A string, or a number written as one; nil for none or empty.
    private static func text(_ value: Any?) -> String? {
        if let string = value as? String { return string.isEmpty ? nil : string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func json(_ body: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    }

    /// Reads one address and hands back its JSON: a refused token is unauthorized, any other
    /// status outside 2xx says which.
    private func read(_ path: String, _ query: [(String, String)] = []) async throws -> [String: Any] {
        let reply = try await get(path, query)
        guard (200..<300).contains(reply.status) else { throw SourceError.status(reply.status) }
        guard let json = Self.json(reply.body) else { throw SourceError.unreadable(path) }
        return json
    }

    /// Asks one address with the token. A refused token is unauthorized; `refused` says which
    /// statuses mean that. Any other status is the caller's to read.
    private func get(_ path: String, _ query: [(String, String)], refused: Set<Int> = [401, 403]) async throws -> HTTPReply {
        var parts = URLComponents(url: endpoint.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        var request = URLRequest(url: parts.url!)
        // A personal token goes as it is, with no Bearer.
        request.setValue(token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let reply = try await http.exchange(request)
        if refused.contains(reply.status) { throw SourceError.unauthorized }
        return reply
    }
}
