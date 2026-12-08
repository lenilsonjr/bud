import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BudKit

/// A CalDAV server that holds events and answers a report with the ones in the span it was asked
/// for, as a real one does, and keeps each span asked.
final class SpanServer: HTTP, @unchecked Sendable {
    private let lock = NSLock()
    private var events: [(uid: String, start: Date)]
    private var token = "1"
    private(set) var spans: [DateInterval] = []

    init(_ events: [(uid: String, start: Date)]) {
        self.events = events
    }

    var reports: Int { lock.withLock { spans.count } }

    /// Moves the sync token, as a change on the server does.
    func change(_ events: [(uid: String, start: Date)]) {
        lock.withLock {
            self.events = events
            token += "1"
        }
    }

    func exchange(_ request: URLRequest) async throws -> HTTPReply {
        lock.withLock {
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            guard request.httpMethod == "REPORT", let span = Self.span(in: body) else {
                let reply = "<d:multistatus xmlns:d=\"DAV:\"><d:response><d:propstat><d:prop><d:sync-token>\(token)</d:sync-token></d:prop></d:propstat></d:response></d:multistatus>"
                return HTTPReply(body: Data(reply.utf8), status: 207)
            }
            spans.append(span)
            let inside = events.filter { $0.start < span.end && $0.start.addingTimeInterval(3_600) > span.start }
            let data = inside.map {
                "<d:response><d:propstat><d:prop><c:calendar-data>BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:\($0.uid)\nSUMMARY:\($0.uid)\nDTSTART:\(CalDAV.stamp($0.start))\nDTEND:\(CalDAV.stamp($0.start.addingTimeInterval(3_600)))\nEND:VEVENT\nEND:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response>"
            }.joined()
            let reply = "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\">\(data)</d:multistatus>"
            return HTTPReply(body: Data(reply.utf8), status: 207)
        }
    }

    private static func span(in body: String) -> DateInterval? {
        guard let range = body.range(of: "<c:time-range start=\"") else { return nil }
        let rest = body[range.upperBound...]
        let start = String(rest.prefix(16))
        guard let endRange = rest.range(of: "end=\"") else { return nil }
        let end = String(rest[endRange.upperBound...].prefix(16))
        guard let from = ICS.date(start, params: [:]), let to = ICS.date(end, params: [:]) else { return nil }
        return DateInterval(start: from, end: to)
    }
}

final class EventSpanTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    func testTheFirstSpanRunsFromTheMonthBeforeThroughTheMonthAfter() {
        let span = EventSpan.initial(now: at(2026, 11, 5, 15), calendar: utc)
        XCTAssertEqual(span, DateInterval(start: at(2026, 10, 1), end: at(2027, 1, 1)), "to the midnight after the last day of December")
        let january = EventSpan.initial(now: at(2027, 1, 20), calendar: utc)
        XCTAssertEqual(january, DateInterval(start: at(2026, 12, 1), end: at(2027, 3, 1)), "across a year's turn")
    }

    func testWideningReachesMonthEdges() {
        let now = at(2026, 11, 5, 15)
        let span = EventSpan.initial(now: now, calendar: utc)
        let week = DateInterval(start: at(2027, 2, 15), end: at(2027, 2, 22))
        XCTAssertEqual(EventSpan.widened(span, toCover: week, now: now, calendar: utc), DateInterval(start: at(2026, 10, 1), end: at(2027, 3, 1)))
        let past = DateInterval(start: at(2026, 6, 30), end: at(2026, 7, 1))
        XCTAssertEqual(EventSpan.widened(span, toCover: past, now: now, calendar: utc), DateInterval(start: at(2026, 6, 1), end: at(2027, 1, 1)))
        XCTAssertEqual(EventSpan.widened(span, toCover: span, now: now, calendar: utc), span, "a span that holds it stays")
    }

    func testASpanNeverPassesTwoYearsAndAlwaysHoldsToday() {
        let now = at(2026, 11, 5, 15)
        let span = EventSpan.initial(now: now, calendar: utc)
        let farBack = DateInterval(start: at(2022, 3, 1), end: at(2022, 4, 1))
        let back = EventSpan.widened(span, toCover: farBack, now: now, calendar: utc)
        XCTAssertEqual(back, DateInterval(start: at(2025, 1, 1), end: at(2027, 1, 1)), "the end furthest from today comes in")
        let farOn = DateInterval(start: at(2030, 3, 1), end: at(2030, 4, 1))
        let on = EventSpan.widened(span, toCover: farOn, now: now, calendar: utc)
        XCTAssertEqual(on, DateInterval(start: at(2026, 10, 1), end: at(2028, 10, 1)))
        let both = EventSpan.widened(span, toCover: DateInterval(start: at(2020, 1, 1), end: at(2033, 1, 1)), now: now, calendar: utc)
        for wide in [back, on, both] {
            XCTAssertLessThanOrEqual(wide.end, utc.date(byAdding: .year, value: 2, to: wide.start)!)
            XCTAssertTrue(wide.start <= now && now < wide.end, "\(wide) holds today")
        }
        let elsewhere = EventSpan.bounded(DateInterval(start: at(2029, 1, 1), end: at(2029, 2, 1)), now: now, calendar: utc)
        XCTAssertTrue(elsewhere.start <= now && now < elsewhere.end, "a span without today takes it in")
    }
}

@MainActor
final class CalendarSpanStoreTests: XCTestCase {
    private let server = URL(string: "https://cal.example.org/")!
    private let home = URL(string: "https://cal.example.org/calendars/sam/home/")!

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Thursday 5 November 2026, 15:00.
    private var now: Date { at(2026, 11, 5, 15) }

    private func store(_ server: SpanServer) -> SourceStore {
        let store = SourceStore(defaults: UserDefaults(suiteName: "span-\(UUID().uuidString)")!, tokens: MemoryTokens(), http: server)
        let now = now
        store.clock = { now }
        store.calendar = utc
        store.spanDelay = .zero
        return store
    }

    private func titles(_ store: SourceStore) -> [String] {
        (store.accounts.first?.items.map(\.title) ?? []).sorted()
    }

    func testPastDaysAndEarlierTodayShowWhatTheServerHolds() async {
        let caldav = SpanServer([
            ("Morning standup", at(2026, 11, 5, 9)),
            ("Proof review", at(2026, 11, 4, 10)),
            ("Sponsor call", at(2026, 10, 29, 14)),
            ("Print run", at(2026, 10, 12, 8)),
            ("Launch party", at(2026, 11, 20, 18)),
        ])
        let store = store(caldav)
        await store.connectCalendar(name: "Home", server: server, user: "sam", password: "p", calendar: home)
        XCTAssertEqual(caldav.spans, [DateInterval(start: at(2026, 10, 1), end: at(2027, 1, 1))])
        XCTAssertEqual(titles(store), ["Launch party", "Morning standup", "Print run", "Proof review", "Sponsor call"])
        XCTAssertTrue(titles(store).contains("Morning standup"), "at 15:00 the 09:00 event is still on the day")
    }

    func testAMonthOutsideTheSpanIsReadOnceAndOneInsideIsNot() async {
        let caldav = SpanServer([("Morning standup", at(2026, 11, 5, 9)), ("Spring issue", at(2027, 3, 10, 9)), ("Old issue", at(2026, 2, 3, 9))])
        let store = store(caldav)
        await store.connectCalendar(name: "Home", server: server, user: "sam", password: "p", calendar: home)
        XCTAssertEqual(caldav.reports, 1)

        store.wants(DateInterval(start: at(2026, 12, 1), end: at(2027, 1, 1)))
        await store.spanRead?.value
        XCTAssertEqual(caldav.reports, 1, "December is held: nothing is read")

        store.wants(DateInterval(start: at(2027, 3, 1), end: at(2027, 4, 1)))
        await store.spanRead?.value
        XCTAssertEqual(caldav.reports, 2)
        XCTAssertEqual(caldav.spans.last, DateInterval(start: at(2026, 10, 1), end: at(2027, 4, 1)))
        XCTAssertEqual(titles(store), ["Morning standup", "Spring issue"])

        store.wants(DateInterval(start: at(2026, 2, 1), end: at(2026, 3, 1)))
        await store.spanRead?.value
        XCTAssertEqual(caldav.spans.last, DateInterval(start: at(2026, 2, 1), end: at(2027, 4, 1)), "last February: the span reaches back")
        XCTAssertEqual(titles(store), ["Morning standup", "Old issue", "Spring issue"])

        await store.refresh()
        XCTAssertEqual(caldav.reports, 3, "same token, same span: the refresh reads nothing")
        store.wants(DateInterval(start: at(2026, 6, 1), end: at(2026, 7, 1)))
        await store.spanRead?.value
        XCTAssertEqual(caldav.reports, 3, "a month inside the span reads nothing")
    }

    func testPagingQuicklyThroughMonthsReadsOnce() async {
        let caldav = SpanServer([("Morning standup", at(2026, 11, 5, 9))])
        let store = store(caldav)
        store.spanDelay = .milliseconds(50)
        await store.connectCalendar(name: "Home", server: server, user: "sam", password: "p", calendar: home)
        for month in [1, 2, 3, 4] {
            store.wants(DateInterval(start: at(2027, month, 1), end: at(2027, month + 1, 1)))
        }
        await store.spanRead?.value
        XCTAssertEqual(caldav.reports, 2, "one read for the run of asks")
        XCTAssertEqual(caldav.spans.last, DateInterval(start: at(2026, 10, 1), end: at(2027, 5, 1)))
    }

    func testANewEventFarAheadWidensItsCalendarToItsDay() async throws {
        let caldav = SpanServer([("Morning standup", at(2026, 11, 5, 9))])
        let store = store(caldav)
        await store.connectCalendar(name: "Home", server: server, user: "sam", password: "p", calendar: home)
        let target = try XCTUnwrap(store.eventCalendars.first)
        let start = at(2027, 6, 14, 10)
        // The server takes the PUT and then holds the event.
        caldav.change([("Morning standup", at(2026, 11, 5, 9)), ("Summer fair", start)])
        try await store.createEvent(CalDAV.Event(uid: "fair", title: "Summer fair", start: start, end: start.addingTimeInterval(3_600)), in: target)
        XCTAssertEqual(caldav.spans.last, DateInterval(start: at(2026, 10, 1), end: at(2027, 7, 1)))
        XCTAssertEqual(titles(store), ["Morning standup", "Summer fair"])
    }

    func testSightingsSayGoneOnlyFromTomorrowToTheEndOfTheSpan() async {
        let threeWeeks = at(2026, 11, 26, 10)
        let caldav = SpanServer([("held", threeWeeks)])
        let store = store(caldav)
        await store.connectCalendar(name: "Home", server: server, user: "sam", password: "p", calendar: home)
        let found = await store.sightings(for: [
            ("calendar:held", utc.startOfDay(for: threeWeeks)),
            ("calendar:moved", at(2026, 11, 27)),
            ("calendar:yesterday", at(2026, 11, 4)),
            ("calendar:today", at(2026, 11, 5)),
            ("calendar:tomorrow", at(2026, 11, 6)),
            ("calendar:lastday", at(2026, 12, 31)),
            ("calendar:beyond", at(2027, 2, 1)),
        ])
        if case .seen(let item) = found["calendar:held"] { XCTAssertEqual(item.title, "held") } else { XCTFail("three weeks ahead: seen") }
        XCTAssertEqual(found["calendar:moved"], .gone, "three weeks ahead and missing: gone")
        XCTAssertEqual(found["calendar:tomorrow"], .gone)
        XCTAssertNil(found["calendar:yesterday"], "a past day is never gone")
        XCTAssertNil(found["calendar:today"], "today is never gone")
        XCTAssertNil(found["calendar:lastday"], "the span's last day is left out")
        XCTAssertNil(found["calendar:beyond"], "outside the span: nothing is said")
    }
}
