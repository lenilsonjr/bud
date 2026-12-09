import XCTest
@testable import BudKit

@MainActor
final class SourceStoreTests: XCTestCase {
    private let session = URL(string: "https://mail.example.org/jmap/session")!
    private let sessionReply = """
    {"apiUrl": "https://mail.example.org/jmap/api/", "primaryAccounts": {"urn:ietf:params:jmap:mail": "A1"}}
    """
    private func window(_ state: String, _ subjects: [String]) -> String {
        let list = subjects.enumerated().map { i, s in
            "{\"id\": \"e\(i)\", \"subject\": \"\(s)\", \"from\": [{\"name\": \"Sam\"}], \"receivedAt\": \"2026-11-05T09:0\(i):00Z\", \"keywords\": {}}"
        }.joined(separator: ",")
        return "{\"methodResponses\": [[\"Email/query\", {}, \"q\"], [\"Email/get\", {\"state\": \"\(state)\", \"list\": [\(list)]}, \"g\"]]}"
    }
    private let unchanged = """
    {"methodResponses": [["Email/changes", {"oldState": "S1", "newState": "S1", "created": [], "updated": [], "destroyed": []}, "c"]]}
    """

    private func defaults() -> UserDefaults {
        let name = "sources-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testConnectingMailReadsItsWindowAndKeepsTheTokenOffTheList() async throws {
        let tokens = MemoryTokens()
        let defaults = defaults()
        let http = ScriptedHTTP([(sessionReply, 200), (window("S1", ["Paper samples", "Lease draft"]), 200)])
        let store = SourceStore(defaults: defaults, tokens: tokens, http: http)
        let config = await store.connectMail(name: "Work mail", session: session, token: "secret", mailbox: "b1")
        XCTAssertEqual(store.accounts.map(\.name), ["Work mail"])
        XCTAssertEqual(store.accounts.first?.items.map(\.title), ["Paper samples", "Lease draft"])
        XCTAssertFalse(store.accounts.first?.locked ?? true)
        XCTAssertEqual(tokens.token(for: config.id), "secret")
        let saved = String(data: defaults.data(forKey: SourceStore.configsKey) ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(saved.contains("Work mail"))
        XCTAssertFalse(saved.contains("secret"), "the token never joins the list")
    }

    func testAnAccountWithoutATokenOnThisDeviceIsLocked() async {
        let defaults = defaults()
        let first = SourceStore(defaults: defaults, tokens: MemoryTokens(), http: ScriptedHTTP([(sessionReply, 200), (window("S1", ["x"]), 200)]))
        await first.connectMail(name: "Mail", session: session, token: "secret", mailbox: "b1")
        let elsewhere = SourceStore(defaults: defaults, tokens: MemoryTokens(), http: ScriptedHTTP([]))
        await elsewhere.refresh()
        XCTAssertEqual(elsewhere.accounts.count, 1)
        XCTAssertTrue(elsewhere.accounts[0].locked)
        XCTAssertEqual(Root(elsewhere.accounts[0]).items, [])
    }

    func testARefreshWithNoChangesKeepsTheWindowWithoutReadingIt() async {
        let http = ScriptedHTTP([(sessionReply, 200), (window("S1", ["Paper samples"]), 200), (unchanged, 200)])
        let store = SourceStore(defaults: defaults(), tokens: MemoryTokens(), http: http)
        await store.connectMail(name: "Mail", session: session, token: "t", mailbox: "b1")
        await store.refresh()
        XCTAssertEqual(http.asked.count, 3, "session, window, then only changes")
        XCTAssertEqual(store.accounts.first?.items.map(\.title), ["Paper samples"])
    }

    func testARefusedTokenIsReported() async {
        let store = SourceStore(defaults: defaults(), tokens: MemoryTokens(), http: ScriptedHTTP([("", 401)]))
        let config = await store.connectMail(name: "Mail", session: session, token: "old", mailbox: "b1")
        XCTAssertEqual(store.problems[config.id], "The token was refused. Sign in again on this device.")
    }

    func testDisconnectingForgetsTheAccountAndItsToken() async {
        let tokens = MemoryTokens()
        let store = SourceStore(defaults: defaults(), tokens: tokens, http: ScriptedHTTP([(sessionReply, 200), (window("S1", ["x"]), 200)]))
        let config = await store.connectMail(name: "Mail", session: session, token: "t", mailbox: "b1")
        store.disconnect(config.id)
        XCTAssertEqual(store.accounts, [])
        XCTAssertNil(tokens.token(for: config.id))
    }
}

final class SourcesTextTests: XCTestCase {
    func testTheStatusLineCountsItemsOrSaysWhereTheAccountLives() {
        XCTAssertEqual(SourcesText.status(SourceAccount(id: "a", kind: .mail, locked: true)), "Connected on another device")
        XCTAssertEqual(SourcesText.status(SourceAccount(id: "a", kind: .mail, items: [SourceItem(id: "1", title: "x")])), "1 item")
        XCTAssertEqual(SourcesText.status(SourceAccount(id: "a", kind: .mail)), "0 items")
    }

    func testProblemsAreSaidPlainly() {
        XCTAssertEqual(SourcesText.problem(SourceError.unauthorized), "The token was refused.")
        XCTAssertEqual(SourcesText.problem(SourceError.unreadable("x")), "That address did not answer as expected.")
        XCTAssertEqual(SourcesText.problem(SourceError.status(500)), "Couldn't reach that address.")
    }
}

@MainActor
final class CalendarSourceTests: XCTestCase {
    private let server = URL(string: "https://cal.example.org/")!
    private let calendar = URL(string: "https://cal.example.org/calendars/sam/home/")!
    private func token(_ value: String) -> String {
        "<d:multistatus xmlns:d=\"DAV:\"><d:response><d:propstat><d:prop><d:sync-token>\(value)</d:sync-token></d:prop></d:propstat></d:response></d:multistatus>"
    }
    private func report(_ title: String) -> String {
        "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:response><d:propstat><d:prop><c:calendar-data>BEGIN:VEVENT\nUID:\(title)\nSUMMARY:\(title)\nDTSTART:20261110T070000Z\nEND:VEVENT</c:calendar-data></d:prop></d:propstat></d:response></d:multistatus>"
    }

    func testACalendarIsReadAgainOnlyWhenItsTokenMovesItsSpanMovesOrAnHourPasses() async {
        let http = ScriptedHTTP([
            (token("1"), 207), (report("Dentist"), 207),
            (token("1"), 207),
            (token("2"), 207), (report("Flight"), 207),
            (token("2"), 207),
            (token("2"), 207), (report("Flight"), 207),
            (token("2"), 207), (report("Flight"), 207),
        ])
        let defaults = UserDefaults(suiteName: "cal-\(UUID().uuidString)")!
        let store = SourceStore(defaults: defaults, tokens: MemoryTokens(), http: http)
        var now = Date(timeIntervalSince1970: 1_793_900_000)
        store.clock = { now }
        await store.connectCalendar(name: "Home", server: server, user: "sam", password: "p", calendar: calendar)
        XCTAssertEqual(store.accounts.first?.events?.map(\.title), ["Dentist"])
        await store.refresh()
        XCTAssertEqual(http.asked.count, 3, "same token: no report")
        await store.refresh()
        XCTAssertEqual(store.accounts.first?.events?.map(\.title), ["Flight"])
        now += 1_800
        await store.refresh()
        XCTAssertEqual(http.asked.count, 6, "half an hour on, same token and span: no report")
        now += 1_801
        await store.refresh()
        XCTAssertEqual(http.asked.count, 8, "an hour on: read again")
        now += 30 * 86_400
        await store.refresh()
        XCTAssertEqual(http.asked.count, 10, "a month on, the span takes in the month after: read again")
        XCTAssertEqual(store.accounts.first?.kind, .calendar)
    }

    func testAnAccountReadsEachOfItsCalendarsAndOnlyTheOnesThatMoved() async {
        let work = URL(string: "https://cal.example.org/calendars/sam/work/")!
        let http = ScriptedHTTP([
            (token("1"), 207), (report("Dentist"), 207), (token("a"), 207), (report("Standup"), 207),
            (token("1"), 207), (token("b"), 207), (report("Review"), 207),
            (token("1"), 207), (report("Dentist"), 207),
        ])
        let defaults = UserDefaults(suiteName: "cals-\(UUID().uuidString)")!
        let store = SourceStore(defaults: defaults, tokens: MemoryTokens(), http: http)
        let now = Date(timeIntervalSince1970: 1_793_900_000)
        store.clock = { now }
        let picked = [CalDAV.Calendar(url: calendar, name: "Home"), CalDAV.Calendar(url: work, name: "Work")]
        let config = await store.connectCalendar(name: "Fastmail", server: server, user: "sam", password: "p", calendars: picked)
        XCTAssertEqual(store.accounts.first?.items.map(\.title), ["Dentist", "Standup"])
        XCTAssertEqual(store.accounts.first?.items.map(\.detail), ["Home", "Work"], "each item says which calendar it came from")
        XCTAssertEqual(store.accounts.first?.calendars, 2)
        XCTAssertEqual(SourcesText.status(store.accounts[0]), "2 calendars · 2 items")
        await store.refresh()
        XCTAssertEqual(http.asked.count, 7, "only the calendar whose token moved is read again")
        XCTAssertEqual(store.accounts.first?.items.map(\.title), ["Dentist", "Review"])
        await store.setCalendars(config.id, [picked[0]])
        XCTAssertEqual(store.accounts.first?.items.map(\.title), ["Dentist"], "the calendar dropped takes its items along")
        XCTAssertEqual(store.calendarPicks(of: config.id).map(\.name), ["Home"])
        XCTAssertEqual(http.asked.count, 9, "the calendar kept is read afresh")
        await store.setCalendars(config.id, [])
        XCTAssertEqual(store.calendarPicks(of: config.id).map(\.name), ["Home"], "an account reads at least one calendar")
        XCTAssertEqual(http.asked.count, 9)
    }

    func testAnEventInTwoCalendarsOfOneAccountShowsOnce() async {
        let work = URL(string: "https://cal.example.org/calendars/sam/work/")!
        let http = ScriptedHTTP([(token("1"), 207), (report("Offsite"), 207), (token("a"), 207), (report("Offsite"), 207)])
        let store = SourceStore(defaults: UserDefaults(suiteName: "dup-\(UUID().uuidString)")!, tokens: MemoryTokens(), http: http)
        store.clock = { Date(timeIntervalSince1970: 1_793_900_000) }
        await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p",
            calendars: [CalDAV.Calendar(url: calendar, name: "Home"), CalDAV.Calendar(url: work, name: "Work")])
        XCTAssertEqual(store.accounts.first?.items.map(\.detail), ["Home"])
    }

    func testAnAccountSavedWithOneCalendarByAnOlderBuildStillReadsIt() throws {
        let old = """
        {"id": "c1", "kind": "calendar", "name": "Home", "session": "https://cal.example.org/", "user": "sam", "calendar": "\(calendar.absoluteString)"}
        """
        let config = try JSONDecoder().decode(SourceConfig.self, from: Data(old.utf8))
        XCTAssertEqual(config.calendarPicks.map(\.url), [calendar])
        let fresh = SourceConfig(kind: .calendar, name: "Both", session: server, user: "sam", calendars: [.init(url: calendar, name: "Home"), .init(url: URL(string: "https://cal.example.org/calendars/sam/work/")!, name: "Work")])
        XCTAssertEqual(fresh.calendar, calendar, "an older build reads the first one")
        XCTAssertEqual(fresh.calendarPicks.count, 2)
    }

    /// The three requests that list an account's calendars, the last naming one calendar with
    /// `color`.
    private func listing(_ name: String, color: String?) -> [(String, Int)] {
        let principal = """
        <d:multistatus xmlns:d="DAV:"><d:response><d:href>/</d:href><d:propstat><d:prop>
        <d:current-user-principal><d:href>/principals/sam/</d:href></d:current-user-principal>
        </d:prop></d:propstat></d:response></d:multistatus>
        """
        let home = """
        <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/principals/sam/</d:href>
        <d:propstat><d:prop><c:calendar-home-set><d:href>/calendars/sam/</d:href></c:calendar-home-set></d:prop></d:propstat>
        </d:response></d:multistatus>
        """
        let list = """
        <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:ic="http://apple.com/ns/ical/">
          <d:response><d:href>/calendars/sam/home/</d:href><d:propstat><d:prop><d:displayname>\(name)</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>\(color.map { "<ic:calendar-color>\($0)</ic:calendar-color>" } ?? "")
          </d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        return [(principal, 207), (home, 207), (list, 207)]
    }

    func testCalendarNamesAndColoursRefreshFromTheServerWithoutReconnecting() async throws {
        let defaults = UserDefaults(suiteName: "colours-\(UUID().uuidString)")!
        let tokens = MemoryTokens()
        let now = Date(timeIntervalSince1970: 1_793_900_000)
        func run(_ replies: [(String, Int)]) -> (SourceStore, ScriptedHTTP) {
            let http = ScriptedHTTP(replies)
            let store = SourceStore(defaults: defaults, tokens: tokens, http: http)
            store.clock = { now }
            return (store, http)
        }

        // Connected by a build that read no colours. The picks were just made from the list, so
        // the read goes straight to the events.
        let (first, firstHTTP) = run([(token("1"), 207), (report("Issue review"), 207), (token("1"), 207)])
        let config = await first.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p", calendars: [CalDAV.Calendar(url: calendar, name: "Home")])
        XCTAssertEqual(firstHTTP.asked.count, 2)
        await first.refresh()
        XCTAssertEqual(firstHTTP.asked.count, 3)
        XCTAssertEqual(first.calendarPicks(of: config.id).map(\.color), [nil])
        XCTAssertEqual(first.accounts.first?.events?.map(\.color), [nil])
        XCTAssertEqual(first.accounts.first?.events?.map(\.calendar), ["Home"])

        // The next run lists the calendars first, and brings the colour and the name in.
        let (second, secondHTTP) = run(listing("Readers", color: "#3B7A45") + [(token("1"), 207), (report("Issue review"), 207), (token("1"), 207)])
        await second.refresh()
        XCTAssertEqual(secondHTTP.asked.count, 5)
        XCTAssertEqual(second.calendarPicks(of: config.id).map(\.name), ["Readers"])
        XCTAssertEqual(second.calendarPicks(of: config.id).map(\.color), ["#3B7A45"])
        XCTAssertEqual(second.accounts.first?.events?.map(\.color), ["#3B7A45"])
        XCTAssertEqual(second.accounts.first?.events?.map(\.calendar), ["Readers"])
        XCTAssertEqual(second.accounts.first?.events?.map(\.calendarURL), [calendar])
        XCTAssertEqual(second.readCalendars.map(\.color), ["#3B7A45"])
        await second.refresh()
        XCTAssertEqual(secondHTTP.asked.count, 6, "the list is read once a run")

        // A run that lists the same colour writes nothing.
        let saved = try XCTUnwrap(defaults.data(forKey: SourceStore.configsKey))
        let (third, thirdHTTP) = run(listing("Readers", color: "#3B7A45") + [(token("1"), 207), (report("Issue review"), 207)])
        let marked = try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: saved), options: [.prettyPrinted])
        defaults.set(marked, forKey: SourceStore.configsKey)
        await third.refresh()
        XCTAssertEqual(thirdHTTP.asked.count, 5)
        XCTAssertEqual(defaults.data(forKey: SourceStore.configsKey), marked, "an unchanged colour writes nothing")
        XCTAssertEqual(third.accounts.first?.events?.map(\.color), ["#3B7A45"])

        // Another run, after the colour and the name changed on the server.
        let (fourth, fourthHTTP) = run(listing("Subscribers", color: "#FF5733FF") + [(token("1"), 207), (report("Issue review"), 207)])
        await fourth.refresh()
        XCTAssertEqual(fourthHTTP.asked.count, 5)
        XCTAssertEqual(fourth.calendarPicks(of: config.id).map(\.color), ["#FF5733FF"])
        XCTAssertEqual(fourth.calendarPicks(of: config.id).map(\.name), ["Subscribers"])
        XCTAssertNotEqual(defaults.data(forKey: SourceStore.configsKey), marked, "a new colour is saved")
        XCTAssertEqual(fourth.accounts.first?.events?.map(\.color), ["#FF5733FF"])
        XCTAssertEqual(fourth.accounts.first?.events?.map(\.calendar), ["Subscribers"])
        let events = CalendarEvent.list(in: fourth.accounts)
        XCTAssertEqual(events.map(\.color), ["#FF5733FF"])
        XCTAssertEqual(events.map(\.calendarID), [SourceStore.EventCalendar.id(account: config.id, url: calendar)])
        XCTAssertEqual(fourth.readCalendars.map(\.id), events.compactMap(\.calendarID))
    }

    func testAListThatCannotBeReadIsAskedForOnceARun() async throws {
        let defaults = UserDefaults(suiteName: "unlisted-\(UUID().uuidString)")!
        let tokens = MemoryTokens()
        let now = Date(timeIntervalSince1970: 1_793_900_000)
        let before = SourceStore(defaults: defaults, tokens: tokens, http: ScriptedHTTP([(token("1"), 207), (report("Issue review"), 207)]))
        before.clock = { now }
        await before.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p", calendars: [CalDAV.Calendar(url: calendar, name: "Readers")])
        // The root and its well-known path both fail; the events are read all the same.
        let http = ScriptedHTTP([("", 500), ("", 500), (token("1"), 207), (report("Issue review"), 207), (token("1"), 207)])
        let store = SourceStore(defaults: defaults, tokens: tokens, http: http)
        store.clock = { now }
        await store.refresh()
        XCTAssertEqual(store.accounts.first?.events?.map(\.title), ["Issue review"])
        await store.refresh()
        XCTAssertEqual(http.asked.count, 5)
        XCTAssertEqual(http.asked.filter { $0.url?.path == "/" }.count, 1, "the list is asked for once")
        XCTAssertNil(store.problems.values.first)
    }

    func testConnectingOrChangingTheCalendarsReadsTheEventsWithoutAListFirst() async throws {
        let http = ScriptedHTTP([(token("1"), 207), (report("Issue review"), 207), (token("1"), 207), (report("Issue review"), 207)])
        let store = SourceStore(defaults: UserDefaults(suiteName: "relist-\(UUID().uuidString)")!, tokens: MemoryTokens(), http: http)
        store.clock = { Date(timeIntervalSince1970: 1_793_900_000) }
        let config = await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p", calendars: [CalDAV.Calendar(url: calendar, name: "Readers")])
        await store.setCalendars(config.id, [CalDAV.Calendar(url: calendar, name: "Readers", color: "#FF5733")])
        XCTAssertEqual(http.asked.count, 4)
        XCTAssertFalse(http.asked.contains { $0.url?.path == "/" })
        XCTAssertEqual(store.calendarPicks(of: config.id).map(\.color), ["#FF5733"])
        XCTAssertEqual(store.accounts.first?.events?.map(\.color), ["#FF5733"])
    }

    func testConnectingKeepsEachCalendarsColour() async {
        let http = ScriptedHTTP([(token("1"), 207), (report("Issue review"), 207)])
        let store = SourceStore(defaults: UserDefaults(suiteName: "keep-\(UUID().uuidString)")!, tokens: MemoryTokens(), http: http)
        store.clock = { Date(timeIntervalSince1970: 1_793_900_000) }
        let config = await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p",
            calendars: [CalDAV.Calendar(url: calendar, name: "Readers", color: "#FF5733FF")])
        XCTAssertEqual(store.calendarPicks(of: config.id).map(\.color), ["#FF5733FF"])
        XCTAssertEqual(store.accounts.first?.events?.map(\.color), ["#FF5733FF"])
        await store.setCalendars(config.id, [CalDAV.Calendar(url: calendar, name: "Readers", color: "#3B7A45")])
        XCTAssertEqual(store.calendarPicks(of: config.id).map(\.color), ["#3B7A45"])
    }

    func testAPickSavedBeforeColoursStillLoads() throws {
        let old = """
        {"id": "c1", "kind": "calendar", "name": "Fastmail", "session": "https://cal.example.org/", "user": "sam",
         "calendar": "\(calendar.absoluteString)", "calendars": [{"url": "\(calendar.absoluteString)", "name": "Readers"}]}
        """
        let config = try JSONDecoder().decode(SourceConfig.self, from: Data(old.utf8))
        XCTAssertEqual(config.calendarPicks.map(\.name), ["Readers"])
        XCTAssertEqual(config.calendarPicks.map(\.color), [nil])
        let item = try JSONDecoder().decode(SourceItem.self, from: Data(#"{"id": "e1", "title": "Issue review", "unread": false, "todo": false, "cancelled": false, "repeats": false}"#.utf8))
        XCTAssertNil(item.color)
        XCTAssertNil(item.calendar)
        let encoded = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        XCTAssertFalse(encoded.contains("color"), "a pick with no colour writes none, so older builds read it as before")
    }
}

@MainActor
final class SightingTests: XCTestCase {
    func testMailOutsideTheWindowIsAskedForByIdAndMissingMailIsGone() async {
        let session = URL(string: "https://mail.example.org/jmap/session")!
        let sessionReply = """
        {"apiUrl": "https://mail.example.org/jmap/api/", "primaryAccounts": {"urn:ietf:params:jmap:mail": "A1"}}
        """
        let window = """
        {"methodResponses": [["Email/query", {}, "q"], ["Email/get", {"state": "S1", "list": [
            {"id": "e1", "subject": "In the window", "keywords": {}}]}, "g"]]}
        """
        let byId = """
        {"methodResponses": [["Email/get", {"list": [{"id": "e2", "subject": "Filed away", "keywords": {"$seen": true}}], "notFound": ["e3"]}, "g"]]}
        """
        let http = ScriptedHTTP([(sessionReply, 200), (window, 200), (byId, 200)])
        let store = SourceStore(defaults: UserDefaults(suiteName: "s-\(UUID().uuidString)")!, tokens: MemoryTokens(), http: http)
        await store.connectMail(name: "Mail", session: session, token: "t", mailbox: "b1")
        let found = await store.sightings(for: [("mail:e1", nil), ("mail:e2", nil), ("mail:e3", nil), ("calendar:x", nil)])
        XCTAssertEqual(found["mail:e1"], .seen(SourceItem(id: "e1", title: "In the window", unread: true)))
        if case .seen(let item) = found["mail:e2"] { XCTAssertEqual(item.title, "Filed away") } else { XCTFail("e2 not seen") }
        XCTAssertEqual(found["mail:e3"], .gone)
        XCTAssertNil(found["calendar:x"], "no calendar here: nothing is said")
    }
}

@MainActor
final class TwoCalendarTests: XCTestCase {
    func testAnEventInTheSecondCalendarIsSeenNotGone() async {
        func token() -> String {
            "<d:multistatus xmlns:d=\"DAV:\"><d:response><d:propstat><d:prop><d:sync-token>1</d:sync-token></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"
        }
        func report(_ uid: String) -> String {
            "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:response><d:propstat><d:prop><c:calendar-data>BEGIN:VEVENT\nUID:\(uid)\nSUMMARY:\(uid)\nDTSTART:20261110T070000Z\nEND:VEVENT</c:calendar-data></d:prop></d:propstat></d:response></d:multistatus>"
        }
        let http = ScriptedHTTP([(token(), 207), (report("home"), 207), (token(), 207), (report("work"), 207)])
        let store = SourceStore(defaults: UserDefaults(suiteName: "two-\(UUID().uuidString)")!, tokens: MemoryTokens(), http: http)
        let now = Date(timeIntervalSince1970: 1_793_900_000)
        store.clock = { now }
        let server = URL(string: "https://cal.example.org/")!
        await store.connectCalendar(name: "Home", server: server, user: "sam", password: "p", calendar: URL(string: "https://cal.example.org/home/")!)
        await store.connectCalendar(name: "Work", server: server, user: "sam", password: "p", calendar: URL(string: "https://cal.example.org/work/")!)
        let soon = now.addingTimeInterval(3 * 86_400)
        let found = await store.sightings(for: [("calendar:work", soon), ("calendar:gone", soon)])
        if case .seen(let item) = found["calendar:work"] { XCTAssertEqual(item.title, "work") } else { XCTFail("work not seen") }
        XCTAssertEqual(found["calendar:gone"], .gone)
    }
}

@MainActor
final class SharedSourcesTests: XCTestCase {
    private let session = URL(string: "https://mail.example.org/jmap/session")!
    private let sessionReply = """
    {"apiUrl": "https://mail.example.org/jmap/api/", "primaryAccounts": {"urn:ietf:params:jmap:mail": "A1"}}
    """
    private let window = """
    {"methodResponses": [["Email/query", {}, "q"], ["Email/get", {"state": "S1", "list": [{"id": "e1", "subject": "x", "keywords": {}}]}, "g"]]}
    """
    private func device(_ http: ScriptedHTTP, tokens: TokenStore = MemoryTokens()) -> SourceStore {
        SourceStore(defaults: UserDefaults(suiteName: "dev-\(UUID().uuidString)")!, tokens: tokens, http: http)
    }

    func testASourceConnectedOnOneDeviceShowsLockedOnAnotherWithoutItsToken() async throws {
        let vault = MemoryVault(tree: Tree())
        let mac = device(ScriptedHTTP([(sessionReply, 200), (window, 200)]))
        await mac.use(vault)
        let config = await mac.connectMail(name: "Work mail", session: session, token: "secret", mailbox: "b1")
        let phone = device(ScriptedHTTP([]))
        await phone.use(vault)
        XCTAssertEqual(phone.accounts.map(\.name), ["Work mail"])
        XCTAssertTrue(phone.accounts[0].locked)
        let stored = try await vault.shared(.sources)
        XCTAssertFalse(stored[config.id]?.contains("secret") ?? true, "the token never enters the vault")
        mac.disconnect(config.id)
        try await Task.sleep(for: .milliseconds(50))
        await phone.reloadShared()
        XCTAssertEqual(phone.accounts, [])
    }

    func testAListKeptBeforeMovesIntoTheVault() async throws {
        let defaults = UserDefaults(suiteName: "old-\(UUID().uuidString)")!
        let before = SourceStore(defaults: defaults, tokens: MemoryTokens(), http: ScriptedHTTP([(sessionReply, 200), (window, 200)]))
        await before.connectMail(name: "Mail", session: session, token: "t", mailbox: "b1")
        let vault = MemoryVault(tree: Tree())
        let after = SourceStore(defaults: defaults, tokens: MemoryTokens(), http: ScriptedHTTP([]))
        await after.use(vault)
        let stored = try await vault.shared(.sources)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(after.accounts.map(\.name), ["Mail"])
    }

    func testOneDeviceAtATimeKeepsAnAccountLiveAndAnotherTakesOverWhenItsLeaseRunsOut() async {
        let vault = MemoryVault(tree: Tree())
        let tokens = MemoryTokens()
        let mac = device(ScriptedHTTP([(sessionReply, 200), (window, 200)]), tokens: tokens)
        let ipad = device(ScriptedHTTP([(sessionReply, 200), (window, 200)]), tokens: tokens)
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        mac.clock = { now }
        ipad.clock = { now }
        mac.deviceName = "Mac"
        await mac.use(vault)
        await ipad.use(vault)
        await mac.connectMail(name: "Mail", session: session, token: "t", mailbox: "b1")
        await ipad.reloadShared()
        await ipad.refresh()
        let macHolds = await mac.holdLeases()
        XCTAssertEqual(macHolds, [.mail])
        let ipadHolds = await ipad.holdLeases()
        XCTAssertEqual(ipadHolds, [], "the Mac's lease still runs")
        XCTAssertEqual(ipad.lastSync(of: .mail)?.name, "Mac")
        now += SourceStore.leaseLength + 1
        let later = await ipad.holdLeases()
        XCTAssertEqual(later, [.mail])
    }
}
