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

    /// The ids of the workspaces the token reaches.
    func teams() async throws -> [String] {
        let json = try await read("team")
        guard let teams = json["teams"] as? [[String: Any]] else { throw SourceError.unreadable("teams") }
        return teams.compactMap { Self.text($0["id"]) }
    }

    /// The open tasks assigned to you in every workspace, each once, and the newest update among
    /// them to ask for changes since.
    public func window() async throws -> (items: [SourceItem], updated: Date?) {
        let user = try await user()
        var items: [SourceItem] = []
        var ids = Set<String>()
        var updated: Date?
        for team in try await teams() {
            for page in 0..<pages {
                let json = try await read("team/\(team)/task", [
                    ("assignees[]", String(user.id)), ("subtasks", "true"), ("include_closed", "false"),
                    ("order_by", "updated"), ("page", String(page)),
                ])
                guard let tasks = json["tasks"] as? [[String: Any]] else { throw SourceError.unreadable("tasks") }
                for task in tasks {
                    if let date = Self.instant(task["date_updated"]) { updated = max(updated ?? date, date) }
                    guard let item = Self.item(task), ids.insert(item.id).inserted else { continue }
                    items.append(item)
                }
                if json["last_page"] as? Bool ?? (tasks.count < 100) { break }
            }
        }
        return (items, updated)
    }

    /// When the newest update after `since` to a task assigned to you was made, in any workspace,
    /// closed ones included; nil when there was none. A reply Bud cannot read counts as an update
    /// at `since`, so the window is read and this device's clock never stands in for ClickUp's.
    public func changed(since: Date) async throws -> Date? {
        let user = try await user()
        let after = String(Int64((since.timeIntervalSince1970 * 1000).rounded(.down)))
        var newest: Date?
        for team in try await teams() {
            let json = try await read("team/\(team)/task", [
                ("assignees[]", String(user.id)), ("subtasks", "true"), ("include_closed", "true"),
                ("date_updated_gt", after), ("order_by", "updated"), ("reverse", "true"), ("page", "0"),
            ])
            guard let tasks = json["tasks"] as? [[String: Any]] else { return since }
            for task in tasks {
                let date = Self.instant(task["date_updated"]) ?? since
                newest = max(newest ?? date, date)
            }
        }
        return newest
    }

    /// Particular tasks by the id a planted bud carries, whatever their state or assignee now: the
    /// ones found, under the id they were asked by, and the ids no workspace of this token has.
    /// A custom id is asked of each workspace in turn until one answers. One ClickUp could not
    /// answer for is in neither list.
    public func tasks(_ ids: [String]) async throws -> (found: [SourceItem], missing: [String]) {
        let teams = ids.contains(where: Self.custom) ? try await teams() : []
        var found: [SourceItem] = []
        var missing: [String] = []
        for id in ids {
            let asks: [[(String, String)]] = Self.custom(id) ? teams.map { [("custom_task_ids", "true"), ("team_id", $0)] } : [[]]
            var gone = true
            for query in asks {
                let reply = try await get("task/\(id)", query)
                if reply.status == 404 { continue }
                gone = false
                guard (200..<300).contains(reply.status) else { break }
                guard let json = Self.json(reply.body), var item = Self.item(json) else { throw SourceError.unreadable("task") }
                item.id = id
                found.append(item)
                break
            }
            if gone { missing.append(id) }
        }
        return (found, missing)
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
            date: instant(task["due_date"]).map { Calendar.current.startOfDay(for: $0) },
            priority: priority((task["priority"] as? [String: Any])?["priority"] as? String),
            todo: !closed, cancelled: false,
            url: (task["url"] as? String).flatMap(URL.init(string:))
        )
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

    /// Asks one address with the token. A refused token is unauthorized; any other status is the
    /// caller's to read.
    private func get(_ path: String, _ query: [(String, String)]) async throws -> HTTPReply {
        var parts = URLComponents(url: endpoint.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        var request = URLRequest(url: parts.url!)
        // A personal token goes as it is, with no Bearer.
        request.setValue(token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let reply = try await http.exchange(request)
        if reply.status == 401 || reply.status == 403 { throw SourceError.unauthorized }
        return reply
    }
}
