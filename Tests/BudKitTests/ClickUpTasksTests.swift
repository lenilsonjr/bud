import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BudKit

/// Canned ClickUp replies, shared by the client's tests and the store's.
enum ClickUpReplies {
    static let user = "{\"user\": {\"id\": 123, \"username\": \"Fieldnotes Editor\"}}"

    static func teams(_ ids: String...) -> String {
        "{\"teams\": [\(ids.map { "{\"id\": \"\($0)\", \"name\": \"Team \($0)\"}" }.joined(separator: ","))]}"
    }

    static func task(
        _ id: String, _ name: String, custom: String? = nil, status: String = "in progress", type: String = "custom",
        due: String? = nil, priority: String? = nil, updated: String = "1793000000000", folder: String = "Launch",
        hidden: Bool = false, archived: Bool = false
    ) -> String {
        let customText = custom.map { "\"\($0)\"" } ?? "null"
        let dueText = due.map { "\"\($0)\"" } ?? "null"
        let priorityText = priority.map { "{\"id\": \"2\", \"priority\": \"\($0)\"}" } ?? "null"
        return """
        {"id": "\(id)", "custom_id": \(customText), "name": "\(name)", "status": {"status": "\(status)", "type": "\(type)"}, \
        "date_updated": "\(updated)", "due_date": \(dueText), "priority": \(priorityText), "url": "https://app.clickup.com/t/\(id)", \
        "list": {"name": "Newsletter"}, "folder": {"name": "\(folder)", "hidden": \(hidden)}, "space": {"id": "9"}, "archived": \(archived)}
        """
    }

    static func page(_ tasks: String..., last: Bool = true) -> String {
        "{\"tasks\": [\(tasks.joined(separator: ","))], \"last_page\": \(last)}"
    }
}

/// Answers by the whole address, path and query, for requests sent at once.
final class AddressedHTTP: HTTP, @unchecked Sendable {
    private let lock = NSLock()
    private let answer: (URL) -> (String, Int)
    private(set) var asked: [URL] = []

    init(_ answer: @escaping (URL) -> (String, Int)) { self.answer = answer }

    func exchange(_ request: URLRequest) async throws -> HTTPReply {
        let url = request.url!
        lock.withLock { asked.append(url) }
        let (body, status) = answer(url)
        return HTTPReply(body: Data(body.utf8), status: status)
    }
}

final class ClickUpTasksTests: XCTestCase {
    private typealias R = ClickUpReplies

    private func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    }

    private func json(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }

    func testTheUserIsAskedWithTheTokenAsItIs() async throws {
        let http = ScriptedHTTP([(R.user, 200)])
        let user = try await ClickUpTasks(token: "pk_1_x", http: http).user()
        XCTAssertEqual(user.id, 123)
        XCTAssertEqual(user.name, "Fieldnotes Editor")
        XCTAssertEqual(http.asked[0].value(forHTTPHeaderField: "Authorization"), "pk_1_x", "no Bearer")
        XCTAssertEqual(http.asked[0].url?.path, "/api/v2/user")
    }

    func testTheWindowReadsEveryWorkspaceAndShowsATaskInTwoOnce() async throws {
        let http = ScriptedHTTP([
            (R.user, 200), (R.teams("1", "2"), 200),
            (R.page(R.task("86a", "Order the sticker run", updated: "1793000000000"), last: false), 200),
            (R.page(R.task("86b", "Book the photographer", updated: "1793000500000")), 200),
            (R.page(R.task("86a", "Order the sticker run"), R.task("86c", "Write the welcome email", updated: "1793000100000")), 200),
        ])
        let window = try await ClickUpTasks(token: "k", http: http).window()
        XCTAssertEqual(window.items.map(\.id), ["86a", "86b", "86c"])
        XCTAssertEqual(window.updated, Date(timeIntervalSince1970: 1_793_000_500))
        let pages = http.asked.dropFirst(2).map { ($0.url!.path, query($0)["page"]) }
        XCTAssertEqual(pages.map(\.0), ["/api/v2/team/1/task", "/api/v2/team/1/task", "/api/v2/team/2/task"])
        XCTAssertEqual(pages.map(\.1), ["0", "1", "0"])
        let first = query(http.asked[2])
        XCTAssertEqual(first["assignees[]"], "123")
        XCTAssertEqual(first["include_closed"], "false")
        XCTAssertEqual(first["subtasks"], "true")
        XCTAssertEqual(first["order_by"], "updated")
        XCTAssertEqual(first["reverse"], "true", "newest first, as the changes are asked")
    }

    func testAHugeWorkspaceStopsAtThreePages() async throws {
        let more = R.page(R.task("86a", "One more"), last: false)
        let http = ScriptedHTTP([(R.user, 200), (R.teams("1"), 200), (more, 200), (more, 200), (more, 200), (more, 200)])
        _ = try await ClickUpTasks(token: "k", http: http).window()
        XCTAssertEqual(http.asked.count, 5, "the user, the workspaces, then three pages and no more")
    }

    func testATaskReadsItsListStatusDueDayAndPriority() throws {
        let due = "1794268800000"
        let item = try XCTUnwrap(ClickUpTasks.item(json(R.task("86a", "Order the sticker run", due: due, priority: "high"))))
        XCTAssertEqual(item.title, "Order the sticker run")
        XCTAssertEqual(item.detail, "Launch · Newsletter · In progress")
        XCTAssertEqual(item.date, ClickUpTasks.day(Date(timeIntervalSince1970: 1_794_268_800)))
        XCTAssertEqual(item.priority, 2)
        XCTAssertTrue(item.todo)
        XCTAssertFalse(item.cancelled)
        XCTAssertEqual(item.url, URL(string: "https://app.clickup.com/t/86a"))
        let hidden = try XCTUnwrap(ClickUpTasks.item(json(R.task("86a", "x", hidden: true))))
        XCTAssertEqual(hidden.detail, "Newsletter · In progress", "a hidden folder is left out")
        XCTAssertNil(hidden.date)
        XCTAssertNil(hidden.priority)
        let named = try XCTUnwrap(ClickUpTasks.item(json(R.task("86a", ""))))
        XCTAssertEqual(named.title, "86a")
    }

    func testADueDateIsTheDayItWasSetForWhereverItIsRead() throws {
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        // Friday 18 December, set in Lisbon (04:00 UTC) and in Tokyo (04:00 there, Thursday 19:00 UTC).
        for ms in [1_797_566_400_000.0, 1_797_534_000_000] {
            let day = ClickUpTasks.day(Date(timeIntervalSince1970: ms / 1000), in: losAngeles)
            let parts = losAngeles.dateComponents([.year, .month, .day, .hour, .minute], from: day)
            XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2026, 12, 18, 0, 0], "\(ms)")
        }
    }

    func testPrioritiesRunFromUrgentToLow() {
        XCTAssertEqual(["urgent", "high", "normal", "low"].map { ClickUpTasks.priority($0) }, [1, 2, 3, 4])
        XCTAssertNil(ClickUpTasks.priority(nil))
    }

    func testClosedDoneAndArchivedAreNoLongerToDosAndNeverCancelled() throws {
        for (type, archived, todo) in [("open", false, true), ("custom", false, true), ("closed", false, false), ("done", false, false), ("open", true, false)] {
            let item = try XCTUnwrap(ClickUpTasks.item(json(R.task("86a", "x", type: type, archived: archived))))
            XCTAssertEqual(item.todo, todo, "\(type), archived \(archived)")
            XCTAssertFalse(item.cancelled)
        }
    }

    func testTheCustomIdIsTheIdAndMatchesThePastedLink() throws {
        let item = try XCTUnwrap(ClickUpTasks.item(json(R.task("86a", "x", custom: "PRJ-12"))))
        XCTAssertEqual(item.id, "PRJ-12")
        let custom = try XCTUnwrap(URL(string: "https://app.clickup.com/t/9012345/PRJ-12"))
        XCTAssertEqual(LinkParser.parse(custom)?.service, .clickup)
        XCTAssertEqual(LinkParser.parse(custom)?.id, item.id)
        let plain = try XCTUnwrap(ClickUpTasks.item(json(R.task("86abc1de2", "x"))))
        XCTAssertEqual(LinkParser.parse(try XCTUnwrap(plain.url))?.id, plain.id)
    }

    func testChangesAreAskedSinceTheLastUpdateInEveryWorkspace() async throws {
        let since = Date(timeIntervalSince1970: 1_793_000_000)
        let quiet = ScriptedHTTP([(R.user, 200), (R.teams("1", "2"), 200), (R.page(), 200), (R.page(), 200)])
        let none = try await ClickUpTasks(token: "k", http: quiet).changed(since: since)
        XCTAssertNil(none)
        let asked = query(quiet.asked[2])
        XCTAssertEqual(asked["date_updated_gt"], "1793000000000")
        XCTAssertEqual(asked["include_closed"], "true")
        XCTAssertEqual(asked["reverse"], "true")
        XCTAssertEqual(quiet.asked.count, 4)

        let moved = ScriptedHTTP([
            (R.user, 200), (R.teams("1", "2"), 200),
            (R.page(R.task("86a", "x", updated: "1793000600000")), 200),
            (R.page(R.task("86b", "y", type: "closed", updated: "1793000900000")), 200),
        ])
        let newest = try await ClickUpTasks(token: "k", http: moved).changed(since: since)
        XCTAssertEqual(newest, Date(timeIntervalSince1970: 1_793_000_900))

        let more = ScriptedHTTP([(R.user, 200), (R.teams("1"), 200), (R.page(R.task("86a", "x", updated: "1793000600000"), last: false), 200)])
        let partial = try await ClickUpTasks(token: "k", http: more).changed(since: since)
        XCTAssertEqual(partial, since, "more than a page changed: the window is read and sets the cursor")

        let garbled = ScriptedHTTP([(R.user, 200), (R.teams("1"), 200), ("{\"err\": 1}", 200)])
        let unread = try await ClickUpTasks(token: "k", http: garbled).changed(since: since)
        XCTAssertEqual(unread, since, "a reply that cannot be read counts as an update")
    }

    func testTasksAreLookedUpAtOnceAndA404IsMissing() async throws {
        let http = AddressedHTTP { url in
            let query = url.query ?? ""
            switch url.path {
            case "/api/v2/team": return (R.teams("1", "2"), 200)
            case "/api/v2/task/PRJ-12" where query.contains("team_id=2") && query.contains("custom_task_ids=true"):
                return (R.task("86a", "Pick the date", custom: "PRJ-12", type: "closed"), 200)
            case "/api/v2/task/86b" where query.isEmpty: return (R.task("86b", "Renamed since planting"), 200)
            default: return ("{\"err\": \"Task not found\"}", 404)
            }
        }
        let answer = try await ClickUpTasks(token: "k", http: http).tasks(["PRJ-12", "86b", "86gone"])
        XCTAssertEqual(answer.found.map(\.id), ["PRJ-12", "86b"])
        XCTAssertFalse(answer.found[0].todo)
        XCTAssertEqual(answer.missing, ["86gone"])
        XCTAssertEqual(http.asked.filter { $0.path == "/api/v2/task/PRJ-12" }.count, 2, "a custom id is asked of each workspace until one answers")
    }

    func testATaskOutsideTheTokensWorkspacesIsNeitherFoundNorMissing() async throws {
        let http = AddressedHTTP { url in
            switch url.path {
            case "/api/v2/task/86a": return (R.task("86a", "Open one"), 200)
            case "/api/v2/task/86b": return ("{\"err\": \"Team not authorized\", \"ECODE\": \"OAUTH_027\"}", 401)
            default: return ("{\"err\": \"Task not found\"}", 404)
            }
        }
        let answer = try await ClickUpTasks(token: "k", http: http).tasks(["86a", "86b", "86gone"])
        XCTAssertEqual(answer.found.map(\.id), ["86a"])
        XCTAssertEqual(answer.missing, ["86gone"])
    }

    func testACustomIdWithNoWorkspaceToAskIsNoAnswer() async {
        do {
            _ = try await ClickUpTasks(token: "k", http: ScriptedHTTP([(R.teams(), 200)])).tasks(["PRJ-12"])
            XCTFail("Expected no answer")
        } catch {
            XCTAssertEqual(error as? SourceError, .unreadable("teams"))
        }
    }

    func testARefusedTokenIsUnauthorizedAndOtherFailuresSaySo() async {
        for status in [401, 403] {
            do {
                _ = try await ClickUpTasks(token: "bad", http: ScriptedHTTP([("{\"err\": \"Token invalid\"}", status)])).user()
                XCTFail("Expected a refusal")
            } catch {
                XCTAssertEqual(error as? SourceError, .unauthorized)
            }
        }
        do {
            _ = try await ClickUpTasks(token: "k", http: ScriptedHTTP([("", 500)])).user()
            XCTFail("Expected a failure")
        } catch {
            XCTAssertEqual(error as? SourceError, .status(500))
        }
        do {
            _ = try await ClickUpTasks(token: "k", http: ScriptedHTTP([("not json", 200)])).user()
            XCTFail("Expected a failure")
        } catch {
            guard case .unreadable = error as? SourceError else { return XCTFail("\(error)") }
        }
    }
}

@MainActor
final class ClickUpSourceTests: XCTestCase {
    private typealias R = ClickUpReplies

    private func store(_ http: HTTP) -> SourceStore {
        SourceStore(defaults: UserDefaults(suiteName: "cu-\(UUID().uuidString)")!, tokens: MemoryTokens(), http: http)
    }

    func testCheckingTheTokenNamesTheAccountAfterTheUser() async throws {
        let name = try await store(ScriptedHTTP([(R.user, 200)])).check(.clickup, token: "k")
        XCTAssertEqual(name, "Fieldnotes Editor")
    }

    func testTheFirstReadIsFullThenChangesAreAskedAndNothingChangedSkipsTheWindow() async {
        let http = ScriptedHTTP([
            (R.user, 200), (R.teams("1"), 200), (R.page(R.task("86a", "Order the sticker run", priority: "low"), R.task("86b", "Book the photographer", priority: "urgent")), 200),
            (R.user, 200), (R.teams("1"), 200), (R.page(), 200),
            (R.user, 200), (R.teams("1"), 200), (R.page(R.task("86a", "x", type: "closed", updated: "1793000900000")), 200),
            (R.page(R.task("86b", "Book the photographer", priority: "urgent")), 200),
        ])
        let store = store(http)
        var now = Date(timeIntervalSince1970: 1_793_001_000)
        store.clock = { now }
        let config = await store.connect(.clickup, name: "Work", token: "k")
        XCTAssertEqual(http.asked.count, 3, "the first read is the window")
        let root = Root(store.accounts[0], now: now)
        XCTAssertEqual(root.items.map(\.id), ["86b", "86a"], "urgent first")
        XCTAssertTrue(root.leaf)

        now += 600
        await store.refresh()
        XCTAssertEqual(http.asked.count, 6, "nothing changed: the window is not read")
        XCTAssertEqual(http.asked[5].url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "date_updated_gt" }?.value, "1793000000000")

        now += 600
        await store.refresh()
        XCTAssertEqual(http.asked.count, 10, "a change reads the window again, with the same user and workspaces")
        XCTAssertEqual(store.accounts[0].items.map(\.id), ["86b"])
        XCTAssertNil(store.problems[config.id])
    }

    func testAnHourOnTheWindowIsReadWithoutAsking() async {
        let window = R.page(R.task("86a", "Order the sticker run"))
        let http = ScriptedHTTP([(R.user, 200), (R.teams("1"), 200), (window, 200), (R.user, 200), (R.teams("1"), 200), (window, 200)])
        let store = store(http)
        var now = Date(timeIntervalSince1970: 1_793_001_000)
        store.clock = { now }
        await store.connect(.clickup, name: "Work", token: "k")
        now += 3700
        await store.refresh()
        XCTAssertEqual(http.asked.count, 6)
        XCTAssertEqual(http.asked[5].url?.query?.contains("include_closed=false"), true, "the window, not the changes")
    }

    func testARefusedTokenSaysSoAndReadsInFullOnceSignedInAgain() async {
        let window = R.page(R.task("86a", "Order the sticker run"))
        let http = ScriptedHTTP([
            (R.user, 200), (R.teams("1"), 200), (window, 200),
            ("{\"err\": \"Token invalid\"}", 401),
            (R.user, 200), (R.teams("1"), 200), (window, 200),
        ])
        let store = store(http)
        let config = await store.connect(.clickup, name: "Work", token: "k")
        await store.refresh()
        XCTAssertEqual(store.problems[config.id], "The token was refused. Sign in again on this device.")
        await store.signIn(config.id, token: "k2")
        XCTAssertEqual(http.asked[6].url?.query?.contains("include_closed=false"), true, "signed in again, the window is read in full")
        XCTAssertNil(store.problems[config.id])
    }

    func testAPlantedTaskOutsideTheWindowIsLookedUpAndADeletedOneIsGone() async {
        let http = ScriptedHTTP([(R.user, 200), (R.teams("1"), 200), (R.page(R.task("86a", "Open one")), 200)], routes: [
            "/api/v2/task/86b": (R.task("86b", "Closed one", type: "closed"), 200),
            "/api/v2/task/86gone": ("{\"err\": \"Task not found\"}", 404),
        ])
        let store = store(http)
        await store.connect(.clickup, name: "Work", token: "k")
        let found = await store.sightings(for: [("clickup:86a", nil), ("clickup:86b", nil), ("clickup:86gone", nil)])
        guard case .seen(let open) = found["clickup:86a"], case .seen(let closed) = found["clickup:86b"] else {
            return XCTFail("Expected both seen: \(found)")
        }
        XCTAssertTrue(open.todo)
        XCTAssertFalse(closed.todo)
        XCTAssertEqual(found["clickup:86gone"], .gone)
    }
}
