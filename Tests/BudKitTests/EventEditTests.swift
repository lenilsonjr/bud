import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BudKit

/// A CalDAV server that holds calendar objects as a real one does: each with its etag, which
/// moves with every write; a write against an etag that moved is refused with a 412. A report
/// answers every object of the calendar asked with its address and etag, and can be held back
/// until released.
final class ObjectServer: HTTP, @unchecked Sendable {
    private let lock = NSLock()
    private var objects: [String: (text: String, etag: String)] = [:]
    private var count = 0
    private var token = 1
    private(set) var asked: [(method: String, path: String, headers: [String: String], body: String)] = []
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []

    /// Puts an object on the server, as another client would.
    func store(_ text: String, at path: String) {
        lock.withLock {
            count += 1
            token += 1
            objects[path] = (text, "\"e-\(count)\"")
        }
    }

    /// Takes an object out, as another client would.
    func remove(at path: String) {
        lock.withLock {
            token += 1
            objects[path] = nil
        }
    }

    func text(at path: String) -> String? { lock.withLock { objects[path]?.text } }
    func etag(at path: String) -> String? { lock.withLock { objects[path]?.etag } }
    func methods() -> [String] { lock.withLock { asked.map(\.method) } }
    var waiting: Int { lock.withLock { held.count } }

    /// Reports wait from now until `release`.
    func hold() { lock.withLock { holding = true } }

    func release() {
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            holding = false
            defer { held = [] }
            return held
        }
        for continuation in waiting { continuation.resume() }
    }

    func exchange(_ request: URLRequest) async throws -> HTTPReply {
        let method = request.httpMethod ?? "GET"
        if method == "REPORT", lock.withLock({ holding }) {
            await withCheckedContinuation { continuation in
                lock.withLock { held.append(continuation) }
            }
        }
        return lock.withLock { answer(request, method: method) }
    }

    private func answer(_ request: URLRequest, method: String) -> HTTPReply {
        let path = request.url?.path ?? ""
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        asked.append((method, path, request.allHTTPHeaderFields ?? [:], body))
        func reply(_ text: String, _ status: Int) -> HTTPReply { HTTPReply(body: Data(text.utf8), status: status) }
        let match = request.value(forHTTPHeaderField: "If-Match")
        switch method {
        case "PROPFIND":
            return reply("<d:multistatus xmlns:d=\"DAV:\"><d:response><d:propstat><d:prop><d:sync-token>\(token)</d:sync-token></d:prop></d:propstat></d:response></d:multistatus>", 207)
        case "REPORT":
            let responses = objects.keys.filter { $0.hasPrefix(path) }.sorted().map { path in
                "<d:response><d:href>\(path)</d:href><d:propstat><d:prop><d:getetag>\(objects[path]!.etag)</d:getetag><c:calendar-data>\(objects[path]!.text)</c:calendar-data></d:prop></d:propstat></d:response>"
            }.joined()
            return reply("<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\(responses)</d:multistatus>", 207)
        case "GET":
            guard let object = objects[path] else { return reply("", 404) }
            return reply(object.text, 200)
        case "PUT":
            if request.value(forHTTPHeaderField: "If-None-Match") == "*", objects[path] != nil { return reply("", 412) }
            if let match, objects[path]?.etag != match { return reply("", 412) }
            count += 1
            token += 1
            objects[path] = (body, "\"e-\(count)\"")
            return reply("", 201)
        case "DELETE":
            guard objects[path] != nil else { return reply("", 404) }
            if let match, objects[path]?.etag != match { return reply("", 412) }
            objects[path] = nil
            token += 1
            return reply("", 204)
        default:
            return reply("", 405)
        }
    }
}

/// Opening, changing and deleting an event Bud read: what the source store writes, what it shows
/// before the calendar is read again, and what it refuses.
@MainActor
final class EventEditTests: XCTestCase {
    private let server = URL(string: "https://cal.example.org/")!
    private let home = URL(string: "https://cal.example.org/calendars/sam/home/")!
    private let path = "/calendars/sam/home/proof.ics"

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func object(_ title: String, uid: String = "proof", extra: String = "") -> String {
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:\(uid)\r\nSUMMARY:\(title)\r\nDTSTART:20261110T090000Z\r\n"
            + "DTEND:20261110T100000Z\r\n\(extra)ATTENDEE;CN=Designer:mailto:designer@example.com\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
    }

    /// A store reading one calendar of the server, as the Home account.
    private func connected(_ caldav: ObjectServer, tokens: TokenStore = MemoryTokens()) async throws -> (SourceStore, String) {
        let store = SourceStore(defaults: try freshDefaults(), tokens: tokens, http: caldav)
        store.clock = { Date(timeIntervalSince1970: 1_793_900_000) }
        store.calendar = utc
        let config = await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p", calendars: [CalDAV.Calendar(url: home, name: "Home")])
        return (store, config.id)
    }

    private func events(_ store: SourceStore) -> [CalendarEvent] {
        CalendarEvent.list(in: store.accounts, calendar: utc)
    }

    func testAnEventReadKeepsWhatAChangeNeedsAndNamesItsCalendar() async throws {
        let caldav = ObjectServer()
        caldav.store(object("Proof read", extra: "LOCATION:Studio\r\n"), at: path)
        let (store, account) = try await connected(caldav)
        let event = try XCTUnwrap(events(store).first)
        XCTAssertEqual(event.id, "\(account)/proof")
        XCTAssertEqual(event.uid, "proof")
        XCTAssertEqual(event.account, account)
        XCTAssertEqual(event.calendar, home)
        XCTAssertEqual(event.calendarName, "Home", "the calendar's name, not the account's")
        XCTAssertEqual(event.resource?.absoluteString, "https://cal.example.org\(path)")
        XCTAssertEqual(event.etag, caldav.etag(at: path))
        XCTAssertEqual(event.location, "Studio")
        XCTAssertFalse(event.repeats)
        XCTAssertTrue(store.canEdit(event))
    }

    func testARepeatOrAnEventWithoutItsObjectOrPasswordIsNotOffered() async throws {
        let caldav = ObjectServer()
        caldav.store(object("Proof read"), at: path)
        let tokens = MemoryTokens()
        let (store, account) = try await connected(caldav, tokens: tokens)
        let event = try XCTUnwrap(events(store).first)
        XCTAssertTrue(store.canEdit(event))
        var repeating = event
        repeating.repeats = true
        XCTAssertFalse(store.canEdit(repeating), "a repeat offers no Edit, Duplicate or Delete")
        var unknown = event
        unknown.etag = nil
        XCTAssertFalse(store.canEdit(unknown))
        unknown = event
        unknown.resource = nil
        XCTAssertFalse(store.canEdit(unknown))
        let asked = caldav.methods().count
        do {
            try await store.updateEvent(CalDAV.Event(repeating), of: repeating)
            XCTFail("Expected a repeat to be refused")
        } catch {
            XCTAssertEqual(error as? SourceError, .unreadable("repeat"))
        }
        do {
            _ = try await store.deleteEvent(repeating)
            XCTFail("Expected a repeat to be refused")
        } catch {
            XCTAssertEqual(error as? SourceError, .unreadable("repeat"))
        }
        XCTAssertEqual(caldav.methods().count, asked, "nothing is asked of the server")
        let elsewhere = SourceStore(defaults: try freshDefaults(), tokens: MemoryTokens(), http: caldav)
        await elsewhere.reloadShared()
        XCTAssertFalse(elsewhere.canEdit(event), "no account here")
        tokens.set(nil, for: account)
        await store.refresh()
        XCTAssertFalse(store.canEdit(event), "no password on this device")
    }

    func testAChangeShowsAtOnceAndIsWrittenOverTheObjectAsRead() async throws {
        let caldav = ObjectServer()
        caldav.store(object("Proof read", extra: "X-EXAMPLE-COLOUR:teal\r\n"), at: path)
        let (store, _) = try await connected(caldav)
        let event = try XCTUnwrap(events(store).first)
        let etag = try XCTUnwrap(event.etag)
        caldav.hold()
        let change = CalDAV.Event(uid: event.uid, title: "Proof read issue 12", start: at(11, 14), end: at(11, 15), location: "Studio")
        let writing = Task { try await store.updateEvent(change, of: event) }
        while caldav.waiting == 0 { await Task.yield() }
        let shown = try XCTUnwrap(events(store).first)
        XCTAssertEqual(shown.title, "Proof read issue 12", "the block moves before the calendar is read again")
        XCTAssertEqual(shown.start, at(11, 14))
        XCTAssertEqual(shown.end, at(11, 15))
        XCTAssertEqual(shown.location, "Studio")
        caldav.release()
        try await writing.value
        let put = try XCTUnwrap(caldav.asked.first { $0.method == "PUT" })
        XCTAssertEqual(put.path, path)
        XCTAssertEqual(put.headers["If-Match"], etag)
        XCTAssertTrue(put.body.contains("X-EXAMPLE-COLOUR:teal\r\n"))
        XCTAssertTrue(put.body.contains("ATTENDEE;CN=Designer:mailto:designer@example.com\r\n"))
        XCTAssertTrue(put.body.contains("SUMMARY:Proof read issue 12\r\n"))
        let read = try XCTUnwrap(events(store).first)
        XCTAssertEqual(read.title, "Proof read issue 12", "read again from the server")
        XCTAssertEqual(read.etag, caldav.etag(at: path), "with its new etag, for the next change")
        XCTAssertNotEqual(read.etag, etag)
    }

    func testAChangeOverAnEventChangedElsewhereLeavesItAsTheServerHasItAndSaysSoOnce() async throws {
        let caldav = ObjectServer()
        caldav.store(object("Proof read"), at: path)
        let (store, _) = try await connected(caldav)
        let event = try XCTUnwrap(events(store).first)
        caldav.store(object("Proof read, moved by the editor"), at: path)
        var refusals = 0
        do {
            try await store.updateEvent(CalDAV.Event(uid: event.uid, title: "Mine", start: at(11, 14), end: at(11, 15)), of: event)
        } catch {
            refusals += 1
            XCTAssertEqual(error as? SourceError, .status(412))
            XCTAssertEqual(NewEventDraft.failure(error, verb: "change"), "The event changed elsewhere and was read again")
        }
        XCTAssertEqual(refusals, 1)
        XCTAssertEqual(caldav.methods().filter { $0 == "PUT" }.count, 1, "written once, never forced")
        XCTAssertEqual(caldav.text(at: path), object("Proof read, moved by the editor"))
        let shown = try XCTUnwrap(events(store).first)
        XCTAssertEqual(shown.title, "Proof read, moved by the editor", "read again as the server has it")
        XCTAssertEqual(shown.etag, caldav.etag(at: path))
    }

    func testDeleteTakesTheObjectOutAndUndoPutsTheSameTextBack() async throws {
        let caldav = ObjectServer()
        let original = object("Proof read", extra: "X-EXAMPLE-COLOUR:teal\r\n")
        caldav.store(original, at: path)
        let (store, account) = try await connected(caldav)
        let event = try XCTUnwrap(events(store).first)
        let before = caldav.methods().count
        let text = try await store.deleteEvent(event)
        XCTAssertEqual(text, original)
        let deleting = Array(caldav.asked.dropFirst(before))
        XCTAssertEqual(deleting.map(\.method), ["GET", "DELETE", "PROPFIND", "REPORT"])
        XCTAssertEqual(deleting[1].path, path)
        XCTAssertEqual(deleting[1].headers["If-Match"], event.etag)
        XCTAssertNil(caldav.text(at: path))
        XCTAssertEqual(events(store), [], "the block goes")

        let restoring = caldav.methods().count
        try await store.restoreEvent(text: text, at: try XCTUnwrap(event.resource), in: account)
        let undo = Array(caldav.asked.dropFirst(restoring))
        XCTAssertEqual(undo.map(\.method), ["PUT", "PROPFIND", "REPORT"])
        XCTAssertEqual(undo[0].path, path, "back where it was")
        XCTAssertEqual(undo[0].body, original, "the same text")
        XCTAssertEqual(undo[0].headers["If-None-Match"], "*")
        XCTAssertEqual(events(store).map(\.title), ["Proof read"])
    }

    func testADuplicateIsANewObjectWithTheSameFields() async throws {
        let caldav = ObjectServer()
        caldav.store(object("Proof read", extra: "LOCATION:Studio\r\nDESCRIPTION:Issue 12\r\n"), at: path)
        let (store, _) = try await connected(caldav)
        let event = try XCTUnwrap(events(store).first)
        let target = try XCTUnwrap(store.eventCalendars.first { $0.account == event.account && $0.url == event.calendar })
        let copy = CalDAV.Event(event, uid: "proof-copy")
        try await store.createEvent(copy, in: target)
        let made = try XCTUnwrap(caldav.text(at: "/calendars/sam/home/proof-copy.ics"))
        let read = try XCTUnwrap(ICS.events(in: made).first)
        XCTAssertEqual(read.uid, "proof-copy")
        XCTAssertEqual(read.summary, "Proof read")
        XCTAssertEqual(read.location, "Studio")
        XCTAssertEqual(read.notes, "Issue 12")
        XCTAssertEqual(read.start, event.start)
        XCTAssertEqual(read.end, event.end)
        XCTAssertEqual(events(store).count, 2)
    }

    func testDeletingFromOneCalendarLeavesTheSameEventInAnother() async throws {
        let caldav = ObjectServer()
        let work = URL(string: "https://cal.example.org/calendars/sam/work/")!
        caldav.store(object("Offsite", uid: "offsite"), at: "/calendars/sam/home/offsite.ics")
        caldav.store(object("Offsite", uid: "offsite"), at: "/calendars/sam/work/offsite.ics")
        let store = SourceStore(defaults: try freshDefaults(), tokens: MemoryTokens(), http: caldav)
        store.clock = { Date(timeIntervalSince1970: 1_793_900_000) }
        store.calendar = utc
        await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p",
            calendars: [CalDAV.Calendar(url: home, name: "Home"), CalDAV.Calendar(url: work, name: "Work")])
        let event = try XCTUnwrap(events(store).first)
        XCTAssertEqual(events(store).count, 1, "an event in two calendars shows once")
        XCTAssertEqual(event.calendar, home)
        _ = try await store.deleteEvent(event)
        XCTAssertNil(caldav.text(at: "/calendars/sam/home/offsite.ics"))
        let left = try XCTUnwrap(events(store).first, "the other calendar's copy shows")
        XCTAssertEqual(left.calendar, work)
        XCTAssertEqual(left.resource?.path, "/calendars/sam/work/offsite.ics")
    }

    func testAnEventGoneElsewhereIsReadAgainRatherThanSaidToHaveFailed() async throws {
        let caldav = ObjectServer()
        caldav.store(object("Proof read"), at: path)
        let (store, _) = try await connected(caldav)
        let event = try XCTUnwrap(events(store).first)
        caldav.remove(at: path)
        do {
            try await store.updateEvent(CalDAV.Event(event), of: event)
            XCTFail("Expected the object to be gone")
        } catch {
            XCTAssertEqual(error as? SourceError, .status(404))
            XCTAssertEqual(NewEventDraft.failure(error, verb: "change"), "The event changed elsewhere and was read again")
        }
        XCTAssertEqual(caldav.methods().suffix(3), ["GET", "PROPFIND", "REPORT"], "nothing is written; the calendar is read again")
        XCTAssertEqual(events(store), [], "the stale block goes")
    }

    func testADeleteOfAnEventGoneElsewhereIsReadAgainToo() async throws {
        let caldav = ObjectServer()
        caldav.store(object("Proof read"), at: path)
        let (store, _) = try await connected(caldav)
        let event = try XCTUnwrap(events(store).first)
        caldav.remove(at: path)
        do {
            _ = try await store.deleteEvent(event)
            XCTFail("Expected the object to be gone")
        } catch {
            XCTAssertEqual(NewEventDraft.failure(error, verb: "delete"), "The event changed elsewhere and was read again")
        }
        XCTAssertEqual(events(store), [])
    }

    func testADuplicateLeavesTheCalendarTheNextNewEventPicks() async throws {
        let caldav = ObjectServer()
        let work = URL(string: "https://cal.example.org/calendars/sam/work/")!
        caldav.store(object("Proof read"), at: "/calendars/sam/work/proof.ics")
        let store = SourceStore(defaults: try freshDefaults(), tokens: MemoryTokens(), http: caldav)
        store.clock = { Date(timeIntervalSince1970: 1_793_900_000) }
        store.calendar = utc
        await store.connectCalendar(
            name: "Fastmail", server: server, user: "sam", password: "p",
            calendars: [CalDAV.Calendar(url: home, name: "Home"), CalDAV.Calendar(url: work, name: "Work")])
        XCTAssertEqual(store.eventCalendars.map(\.name), ["Home", "Work"])
        let event = try XCTUnwrap(events(store).first)
        try await store.createEvent(CalDAV.Event(event, uid: "proof-copy"), in: store.eventCalendars[1], remember: false)
        XCTAssertNotNil(caldav.text(at: "/calendars/sam/work/proof-copy.ics"))
        XCTAssertEqual(store.eventCalendars.map(\.name), ["Home", "Work"], "a copy does not move its calendar first")
        try await store.createEvent(CalDAV.Event(title: "Print run", start: at(12, 9), end: at(12, 10)), in: store.eventCalendars[1])
        XCTAssertEqual(store.eventCalendars.map(\.name), ["Work", "Home"], "a new event from the sheet does")
    }

    func testWhatBudRefusesItselfSaysWhy() {
        XCTAssertEqual(NewEventDraft.failure(SourceError.unreadable("repeat"), verb: "change"), "This event repeats and changes in Calendar for now")
        XCTAssertEqual(NewEventDraft.failure(SourceError.unreadable("resource"), verb: "delete"), "The event is no longer on this device's calendars")
        XCTAssertEqual(NewEventDraft.failure(SourceError.unreadable("event"), verb: "change"), "The event is no longer on this device's calendars")
        XCTAssertEqual(NewEventDraft.failure(SourceError.status(404)), "Couldn't create the event: the server answered 404")
        XCTAssertEqual(NewEventDraft.failure(SourceError.unreadable("x"), verb: "change"), "Couldn't change the event: the server didn't answer")
    }
}
