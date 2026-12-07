import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BudKit

/// New event here: the calendar object Bud writes, read back by its own reader; the requests
/// that create, change and remove an event; the calendars offered; and the draft the sheet holds.
final class NewEventTests: XCTestCase {
    private let server = URL(string: "https://cal.example.org/")!
    private let home = URL(string: "https://cal.example.org/calendars/sam/home/")!
    private let work = URL(string: "https://cal.example.org/calendars/sam/work/")!

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func at(_ d: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 11, day: d, hour: hour, minute: minute))!
    }

    // MARK: the calendar object

    func testTheEventCarriesItsUidStampStartEndAndTitle() {
        let event = CalDAV.Event(uid: "ev-42", title: "Issue 12 proof read", start: at(10, 14), end: at(10, 15, 30))
        let text = ICS.calendar(event, stamp: at(3, 10))
        XCTAssertEqual(
            text,
            "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Bud//Bud//EN\r\nCALSCALE:GREGORIAN\r\nBEGIN:VEVENT\r\n"
                + "UID:ev-42\r\nDTSTAMP:20261103T100000Z\r\nDTSTART:20261110T140000Z\r\nDTEND:20261110T153000Z\r\n"
                + "SUMMARY:Issue 12 proof read\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n")
    }

    func testTheReaderReadsBackTheSameEvent() {
        let title = "Sponsor call; Brightwell, Lane \\ Co: the autumn issue, the reader survey and the café's ad slot"
        let event = CalDAV.Event(uid: "ev-7", title: title, start: at(12, 9, 15), end: at(12, 10))
        let text = ICS.calendar(event, stamp: at(3, 10))
        for line in text.components(separatedBy: "\r\n") {
            XCTAssertLessThanOrEqual(line.utf8.count, 75, line)
        }
        let read = ICS.events(in: text)
        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(read.first?.uid, "ev-7")
        XCTAssertEqual(read.first?.summary, title)
        XCTAssertEqual(read.first?.start, at(12, 9, 15))
        XCTAssertEqual(read.first?.end, at(12, 10))
        XCTAssertEqual(read.first?.cancelled, false)
    }

    func testFoldingNeverSplitsACharacter() {
        let line = "SUMMARY:" + String(repeating: "é", count: 60)
        let folded = ICS.fold(line)
        XCTAssertTrue(folded.contains("\r\n "))
        XCTAssertEqual(ICS.unfold(folded), [line])
        for part in folded.components(separatedBy: "\r\n") { XCTAssertLessThanOrEqual(part.utf8.count, 75) }
    }

    func testTextIsEscapedAsTheReaderUnescapesIt() {
        XCTAssertEqual(ICS.escape("a;b,c\\d\ne"), "a\\;b\\,c\\\\d\\ne")
        XCTAssertEqual(ICS.unescape(ICS.escape("a;b,c\\d")), "a;b,c\\d")
    }

    // MARK: the requests

    func testCreatePutsTheEventUnderTheCalendarAtANewName() async throws {
        let http = ScriptedHTTP([("", 201)])
        let cal = CalDAV(server: server, user: "sam", password: "p", http: http)
        let event = CalDAV.Event(uid: "ev-1", title: "Printer pickup", start: at(10, 9), end: at(10, 10))
        let url = try await cal.create(event, in: home, now: at(3, 10))
        XCTAssertEqual(url.absoluteString, "https://cal.example.org/calendars/sam/home/ev-1.ics")
        let request = try XCTUnwrap(http.asked.first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.url, url)
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "*")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "text/calendar; charset=utf-8")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic " + Data("sam:p".utf8).base64EncodedString())
        XCTAssertEqual(String(decoding: request.httpBody ?? Data(), as: UTF8.self), ICS.calendar(event, stamp: at(3, 10)))
    }

    func testUpdateWritesOverTheSameObjectAndDeleteRemovesIt() async throws {
        let http = ScriptedHTTP([("", 204), ("", 204)])
        let cal = CalDAV(server: server, user: "sam", password: "p", http: http)
        let url = home.appendingPathComponent("ev-1.ics")
        try await cal.update(CalDAV.Event(uid: "ev-1", title: "Printer pickup", start: at(10, 9), end: at(10, 10)), at: url, etag: "\"e-3\"")
        try await cal.delete(at: url)
        XCTAssertEqual(http.asked.map(\.httpMethod), ["PUT", "DELETE"])
        XCTAssertEqual(http.asked.map(\.url), [url, url])
        XCTAssertNil(http.asked[0].value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(http.asked[0].value(forHTTPHeaderField: "If-Match"), "\"e-3\"", "only over the object as it was read")
        XCTAssertNil(http.asked[1].httpBody)
    }

    func testARefusedEventCarriesTheServersStatus() async {
        let cal = CalDAV(server: server, user: "sam", password: "p", http: ScriptedHTTP([("", 412)]))
        do {
            try await cal.create(CalDAV.Event(title: "Twice", start: at(10, 9), end: at(10, 10)), in: home)
            XCTFail("Expected the server's status")
        } catch {
            XCTAssertEqual(error as? SourceError, .status(412))
            XCTAssertEqual(NewEventDraft.failure(error), "Couldn't create the event: the server answered 412")
        }
        XCTAssertEqual(NewEventDraft.failure(SourceError.unauthorized), "Couldn't create the event: the server refused the password")
        XCTAssertEqual(NewEventDraft.failure(SourceError.notHeld), "This device no longer holds the account")
    }

    // MARK: the store

    private func token(_ value: String) -> String {
        "<d:multistatus xmlns:d=\"DAV:\"><d:response><d:propstat><d:prop><d:sync-token>\(value)</d:sync-token></d:prop></d:propstat></d:response></d:multistatus>"
    }

    private func report(_ titles: [String]) -> String {
        let events = titles.map { "BEGIN:VEVENT\nUID:\($0)\nSUMMARY:\($0)\nDTSTART:20261110T070000Z\nEND:VEVENT" }.joined(separator: "\n")
        return "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:response><d:propstat><d:prop><c:calendar-data>BEGIN:VCALENDAR\n\(events)\nEND:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response></d:multistatus>"
    }

    @MainActor
    func testCreatingAnEventReadsItsCalendarAgainAndPutsItFirstNextTime() async throws {
        let http = ScriptedHTTP([
            (token("h1"), 207), (report(["Dentist"]), 207), (token("w1"), 207), (report(["Standup"]), 207),
            ("", 201),
            (token("h1"), 207), (token("w2"), 207), (report(["Standup", "Printer pickup"]), 207),
        ])
        let store = SourceStore(defaults: try freshDefaults(), tokens: MemoryTokens(), http: http)
        store.clock = { Date(timeIntervalSince1970: 1_793_900_000) }
        XCTAssertTrue(store.eventCalendars.isEmpty, "no calendar account: nowhere to write")
        await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p",
            calendars: [CalDAV.Calendar(url: home, name: "Home"), CalDAV.Calendar(url: work, name: "Work")])
        XCTAssertEqual(store.eventCalendars.map(\.name), ["Home", "Work"])

        let target = store.eventCalendars[1]
        try await store.createEvent(CalDAV.Event(uid: "ev-1", title: "Printer pickup", start: at(10, 7), end: at(10, 8)), in: target)
        XCTAssertEqual(http.asked[4].httpMethod, "PUT")
        XCTAssertEqual(http.asked[4].url, work.appendingPathComponent("ev-1.ics"))
        XCTAssertEqual(http.asked.count, 8, "only the calendar written to is read again")
        XCTAssertEqual(store.accounts.first?.items.map(\.title), ["Dentist", "Standup", "Printer pickup"])
        XCTAssertEqual(store.eventCalendars.map(\.name), ["Work", "Home"], "the calendar last written to comes first")
    }

    @MainActor
    func testAFailedCreateReadsNothingAndKeepsTheOrder() async throws {
        let http = ScriptedHTTP([(token("h1"), 207), (report(["Dentist"]), 207), (token("w1"), 207), (report(["Standup"]), 207), ("", 500)])
        let store = SourceStore(defaults: try freshDefaults(), tokens: MemoryTokens(), http: http)
        await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p",
            calendars: [CalDAV.Calendar(url: home, name: "Home"), CalDAV.Calendar(url: work, name: "Work")])
        XCTAssertEqual(store.eventCalendars.map(\.name), ["Home", "Work"])
        do {
            try await store.createEvent(CalDAV.Event(title: "Printer pickup", start: at(10, 7), end: at(10, 8)), in: store.eventCalendars[1])
            XCTFail("Expected the server's status")
        } catch {
            XCTAssertEqual(error as? SourceError, .status(500))
        }
        XCTAssertEqual(http.asked.count, 5, "nothing is read after a refusal")
        XCTAssertEqual(store.eventCalendars.map(\.name), ["Home", "Work"], "a refused calendar does not move first")
    }

    @MainActor
    func testACalendarSavedWithNoNameTakesItsAccountsAndAGoneAccountIsNotHeld() async throws {
        let http = ScriptedHTTP([(token("h1"), 207), (report(["Dentist"]), 207)])
        let store = SourceStore(defaults: try freshDefaults(), tokens: MemoryTokens(), http: http)
        let config = await store.connectCalendar(name: "Home", server: server, user: "sam", password: "p", calendar: home)
        let target = try XCTUnwrap(store.eventCalendars.first)
        XCTAssertEqual(target.name, "Home")
        store.disconnect(config.id)
        XCTAssertTrue(store.eventCalendars.isEmpty, "no account: nowhere to write")
        do {
            try await store.createEvent(CalDAV.Event(title: "Printer pickup", start: at(10, 7), end: at(10, 8)), in: target)
            XCTFail("Expected the account to be gone")
        } catch {
            XCTAssertEqual(error as? SourceError, .notHeld)
        }
        XCTAssertEqual(http.asked.count, 2, "no server is asked")
    }

    // MARK: the draft

    func testTheDraftOpensAtTheSpotForAnHourInTheFirstCalendar() {
        let calendars = [SourceStore.EventCalendar(account: "a", url: work, name: "Work"), SourceStore.EventCalendar(account: "a", url: home, name: "Home")]
        let draft = NewEventDraft.at(NewTodoHere(day: at(10, 0), start: 14 * 60), calendars: calendars, now: at(3, 10), calendar: utc)
        XCTAssertEqual(draft.calendar, calendars[0].id)
        XCTAssertEqual(draft.slot, HourSlot(day: at(10, 0), start: 14 * 60, length: 60))
        XCTAssertFalse(draft.canCreate(in: calendars), "a draft needs a title")
        var named = draft
        named.name = "  Printer pickup "
        XCTAssertTrue(named.canCreate(in: calendars))
        XCTAssertFalse(named.canCreate(in: [calendars[1]]), "a calendar no longer offered takes nothing")
        var moved = named
        moved.keep(in: [calendars[1]])
        XCTAssertEqual(moved.calendar, calendars[1].id, "the first offered is picked instead")
        moved.keep(in: calendars)
        XCTAssertEqual(moved.calendar, calendars[1].id, "a calendar still offered stays picked")
        let event = named.event(uid: "ev-9", calendar: utc)
        XCTAssertEqual(event, CalDAV.Event(uid: "ev-9", title: "Printer pickup", start: at(10, 14), end: at(10, 15)))
        XCTAssertNil(NewEventDraft.at(NewTodoHere(day: at(10, 0)), calendars: [], now: at(3, 10), calendar: utc).calendar)
        XCTAssertEqual(NewEventDraft.menuTitle, "New event here")
    }
}
