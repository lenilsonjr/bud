import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BudKit

final class CalDAVTests: XCTestCase {
    private let server = URL(string: "https://cal.example.org/")!

    func testEventsReadTheirUidSummaryStartPlaceAndStatus() throws {
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:ev-1\r\nSUMMARY:Flat viewing\\, Elm Street\r\nDTSTART:20261106T090000Z\r\nLOCATION:Elm \r\n Street 4\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:ev-2\r\nSUMMARY:Dentist\r\nSTATUS:CANCELLED\r\nDTSTART;TZID=Europe/Lisbon:20261107T100000\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:ev-3\r\nRECURRENCE-ID:20261108T080000Z\r\nDTSTART;VALUE=DATE:20261108\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        let events = ICS.events(in: text)
        XCTAssertEqual(events.map(\.uid), ["ev-1", "ev-2", "ev-3"])
        XCTAssertEqual(events[0].summary, "Flat viewing, Elm Street")
        XCTAssertEqual(events[0].location, "Elm Street 4")
        XCTAssertEqual(events[0].start, Date(timeIntervalSince1970: 1_793_955_600))
        XCTAssertTrue(events[1].cancelled)
        let lisbon = try XCTUnwrap(TimeZone(identifier: "Europe/Lisbon"))
        let expected = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: lisbon, year: 2026, month: 11, day: 7, hour: 10).date
        XCTAssertEqual(events[1].start, expected)
        XCTAssertEqual(events[2].summary, "Untitled event")
        XCTAssertEqual(events[2].item.id, "ev-3/20261108T080000Z")
        XCTAssertNotNil(events[2].start)
    }

    func testDiscoveryFollowsThePrincipalToTheCalendarsThatHoldEvents() async throws {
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
        <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:response><d:href>/calendars/sam/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
          <d:response><d:href>/calendars/sam/home/</d:href><d:propstat><d:prop><d:displayname>Home</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
            <c:supported-calendar-component-set><c:comp name="VEVENT"/></c:supported-calendar-component-set></d:prop></d:propstat></d:response>
          <d:response><d:href>/calendars/sam/chores/</d:href><d:propstat><d:prop><d:displayname>Chores</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
            <c:supported-calendar-component-set><c:comp name="VTODO"/></c:supported-calendar-component-set></d:prop></d:propstat></d:response>
          <d:response><d:href>/calendars/sam/away/</d:href><d:propstat><d:prop><d:displayname>Away</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype></d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        let http = ScriptedHTTP([(principal, 207), (home, 207), (list, 207)])
        let cal = CalDAV(server: server, user: "sam", password: "app-pass", http: http)
        let calendars = try await cal.calendars()
        XCTAssertEqual(calendars.map(\.name), ["Away", "Home"])
        XCTAssertEqual(calendars.last?.url.absoluteString, "https://cal.example.org/calendars/sam/home/")
        XCTAssertEqual(http.asked.map(\.httpMethod), ["PROPFIND", "PROPFIND", "PROPFIND"])
        XCTAssertEqual(http.asked[1].url?.absoluteString, "https://cal.example.org/principals/sam/")
        XCTAssertEqual(http.asked[2].value(forHTTPHeaderField: "Depth"), "1")
        XCTAssertEqual(http.asked[0].value(forHTTPHeaderField: "Authorization"), "Basic " + Data("sam:app-pass".utf8).base64EncodedString())
    }

    func testDiscoveryReadsEachCalendarsColourAndOrder() async throws {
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
          <d:response><d:href>/calendars/sam/issues/</d:href><d:propstat><d:prop><d:displayname>Issues</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
            <ic:calendar-color> #FF5733FF </ic:calendar-color><ic:calendar-order>2</ic:calendar-order></d:prop></d:propstat></d:response>
          <d:response><d:href>/calendars/sam/readers/</d:href><d:propstat><d:prop><d:displayname>Readers</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
            <ic:calendar-color>#3B7A45</ic:calendar-color><ic:calendar-order>1</ic:calendar-order></d:prop></d:propstat></d:response>
          <d:response><d:href>/calendars/sam/archive/</d:href><d:propstat><d:prop><d:displayname>Archive</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype>
            <ic:calendar-color>blue</ic:calendar-color></d:prop></d:propstat></d:response>
          <d:response><d:href>/calendars/sam/drafts/</d:href><d:propstat><d:prop><d:displayname>Drafts</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype></d:prop></d:propstat>
            <d:propstat><d:prop><ic:calendar-color/><ic:calendar-order/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat></d:response>
        </d:multistatus>
        """
        let http = ScriptedHTTP([(principal, 207), (home, 207), (list, 207)])
        let calendars = try await CalDAV(server: server, user: "sam", password: "app-pass", http: http).calendars()
        XCTAssertEqual(calendars.map(\.name), ["Readers", "Issues", "Archive", "Drafts"], "By the server's order, then by name")
        XCTAssertEqual(calendars.map(\.color), ["#3B7A45", "#FF5733FF", nil, nil])
        XCTAssertEqual(calendars.map(\.order), [1, 2, nil, nil])
        let asked = String(decoding: http.asked[2].httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(asked.contains("xmlns:ic=\"http://apple.com/ns/ical/\""))
        XCTAssertTrue(asked.contains("<ic:calendar-color/>"))
        XCTAssertTrue(asked.contains("<ic:calendar-order/>"))
    }

    func testOnlyAHashAndSixOrEightHexDigitsAreAColour() {
        XCTAssertEqual(Swatch.hashed(" #ff5733ff\n"), "#ff5733ff")
        XCTAssertEqual(Swatch.hashed("#FF5733"), "#FF5733")
        for bad in [nil, "", "FF5733", "#FF573", "#FF5733F", "#GG5733", "blue"] {
            XCTAssertNil(Swatch.hashed(bad), bad ?? "nil")
        }
    }

    func testARootWithoutDavIsAskedAtTheHostsWellKnownPath() async throws {
        let principal = """
        <d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/calendars</d:href><d:propstat><d:prop>
        <d:current-user-principal><d:href>/dav/principals/user/sam/</d:href></d:current-user-principal>
        </d:prop></d:propstat></d:response></d:multistatus>
        """
        let home = """
        <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/dav/principals/user/sam/</d:href>
        <d:propstat><d:prop><c:calendar-home-set><d:href>/dav/calendars/user/sam/</d:href></c:calendar-home-set></d:prop></d:propstat>
        </d:response></d:multistatus>
        """
        let list = """
        <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:response><d:href>/dav/calendars/user/sam/home/</d:href><d:propstat><d:prop><d:displayname>Home</d:displayname>
            <d:resourcetype><d:collection/><c:calendar/></d:resourcetype></d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        // A 404 root, a 405 root, and a root that hands back a web page all lead to .well-known.
        for (root, status) in [("not here", 404), ("no", 405), ("<html><body>Welcome</body></html>", 200)] {
            let http = ScriptedHTTP([(root, status), (principal, 207), (home, 207), (list, 207)])
            let cal = CalDAV(server: URL(string: "https://cal.example.org/calendar/")!, user: "sam", password: "app-pass", http: http)
            let calendars = try await cal.calendars()
            XCTAssertEqual(calendars.map(\.name), ["Home"], "\(status)")
            XCTAssertEqual(http.asked.count, 4)
            XCTAssertEqual(http.asked[0].url?.absoluteString, "https://cal.example.org/calendar/")
            XCTAssertEqual(http.asked[1].url?.absoluteString, "https://cal.example.org/.well-known/caldav")
            XCTAssertEqual(http.asked[1].httpMethod, "PROPFIND")
            XCTAssertEqual(http.asked[2].url?.absoluteString, "https://cal.example.org/dav/principals/user/sam/")
        }
    }

    func testARefusedPasswordAtTheRootIsNotAskedAgain() async {
        let http = ScriptedHTTP([("", 401), ("", 401)])
        let cal = CalDAV(server: server, user: "sam", password: "wrong", http: http)
        do {
            _ = try await cal.calendars()
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? SourceError, .unauthorized)
        }
        XCTAssertEqual(http.asked.count, 1)
    }

    func testTheWindowMarksCancelledEvents() async throws {
        let report = """
        <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:response><d:href>/calendars/sam/home/a.ics</d:href><d:propstat><d:prop><c:calendar-data>BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:a
        SUMMARY:Flight to Lisbon
        DTSTART:20261110T070000Z
        END:VEVENT
        END:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response>
          <d:response><d:href>/calendars/sam/home/b.ics</d:href><d:propstat><d:prop><c:calendar-data>BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:b
        SUMMARY:Flat viewing
        STATUS:CANCELLED
        DTSTART:20261106T090000Z
        END:VEVENT
        END:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        let http = ScriptedHTTP([(report, 207)])
        let cal = CalDAV(server: server, user: "sam", password: "p", http: http)
        let span = DateInterval(start: Date(timeIntervalSince1970: 1_793_900_000), duration: 40 * 86_400)
        let items = try await cal.window(of: URL(string: "https://cal.example.org/calendars/sam/home/")!, span: span)
        XCTAssertEqual(items.map(\.title), ["Flight to Lisbon", "Flat viewing"])
        XCTAssertEqual(items.map(\.cancelled), [false, true])
        XCTAssertEqual(http.asked.first?.httpMethod, "REPORT")
        let body = String(data: http.asked.first?.httpBody ?? Data(), encoding: .utf8) ?? ""
        let start = CalDAV.stamp(span.start), end = CalDAV.stamp(span.end)
        XCTAssertTrue(body.contains("<c:expand start=\"\(start)\" end=\"\(end)\"/>"), body)
        XCTAssertTrue(body.contains("<c:time-range start=\"\(start)\" end=\"\(end)\"/>"), body)
        XCTAssertTrue(start.hasSuffix("Z"), "stamps stay in UTC")
        XCTAssertEqual(start.count, 16)
    }

    func testTheSyncTokenIsReadFromTheCalendar() async throws {
        let reply = """
        <d:multistatus xmlns:d="DAV:"><d:response><d:href>/calendars/sam/home/</d:href><d:propstat><d:prop>
        <d:sync-token>http://example.org/sync/42</d:sync-token></d:prop></d:propstat></d:response></d:multistatus>
        """
        let cal = CalDAV(server: server, user: "sam", password: "p", http: ScriptedHTTP([(reply, 207)]))
        let token = try await cal.syncToken(of: URL(string: "https://cal.example.org/calendars/sam/home/")!)
        XCTAssertEqual(token, "http://example.org/sync/42")
    }

    func testARefusedPasswordSaysSo() async {
        let cal = CalDAV(server: server, user: "sam", password: "wrong", http: ScriptedHTTP([("", 401)]))
        do {
            _ = try await cal.calendars()
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error as? SourceError, .unauthorized)
        }
    }

    // MARK: what reading keeps for writing

    func testTheWindowKeepsEachObjectsAddressAndEtagAndWhatRepeats() async throws {
        let report = """
        <d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:response><d:href>/calendars/sam/home/proof.ics</d:href><d:propstat><d:prop><d:getetag>"e-7"</d:getetag><c:calendar-data>BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:proof
        SUMMARY:Proof read issue 12
        DTSTART:20261110T070000Z
        LOCATION:Studio\\, Elm Street 4
        END:VEVENT
        END:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response>
          <d:response><d:href>/calendars/sam/home/standup.ics</d:href><d:propstat><d:prop><d:getetag>"e-9"</d:getetag><c:calendar-data>BEGIN:VCALENDAR
        BEGIN:VEVENT
        UID:standup
        RECURRENCE-ID:20261111T090000Z
        SUMMARY:Standup
        DTSTART:20261111T090000Z
        END:VEVENT
        END:VCALENDAR</c:calendar-data></d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        let http = ScriptedHTTP([(report, 207)])
        let cal = CalDAV(server: server, user: "sam", password: "p", http: http)
        let home = URL(string: "https://cal.example.org/calendars/sam/home/")!
        let items = try await cal.window(of: home, span: DateInterval(start: Date(timeIntervalSince1970: 1_793_900_000), duration: 40 * 86_400))
        XCTAssertEqual(items.map(\.resource?.absoluteString), [
            "https://cal.example.org/calendars/sam/home/proof.ics", "https://cal.example.org/calendars/sam/home/standup.ics",
        ])
        XCTAssertEqual(items.map(\.etag), ["\"e-7\"", "\"e-9\""])
        XCTAssertEqual(items.map(\.repeats), [false, true])
        XCTAssertEqual(items.first?.location, "Studio, Elm Street 4")
        XCTAssertEqual(items.first?.detail, "Studio, Elm Street 4", "the detail keeps its meaning")
        let body = String(decoding: http.asked.first?.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("<d:getetag/>"), body)
    }

    func testARepeatIsMarkedByItsRuleItsDatesOrItsOccurrence() {
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:a\r\nRRULE:FREQ=WEEKLY\r\nDTSTART:20261110T070000Z\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:b\r\nRDATE:20261112T070000Z\r\nDTSTART:20261110T070000Z\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:c\r\nDTSTART:20261110T070000Z\r\nBEGIN:VALARM\r\nRRULE:FREQ=DAILY\r\nEND:VALARM\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        XCTAssertEqual(ICS.events(in: text).map(\.item.repeats), [true, true, false], "an alarm's lines are not the event's")
    }

    // MARK: changing an event

    /// An object another app wrote: people invited, an alarm, its own line, a description and an
    /// attendee folded over lines, and a duration in place of an end.
    private let held = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Example//Calendar//EN\r\nBEGIN:VEVENT\r\n"
        + "UID:sponsor-call\r\nDTSTAMP:20261101T080000Z\r\nSEQUENCE:2\r\nSUMMARY:Sponsor call\r\n"
        + "DTSTART;TZID=Europe/Lisbon:20261110T140000\r\nDURATION:PT1H\r\n"
        + "ORGANIZER;CN=Editor:mailto:editor@example.com\r\n"
        + "ATTENDEE;CN=Brightwell and Lane Advertising;PARTSTAT=NEEDS-ACTION;RSVP=TRU\r\n E:mailto:ads@example.org\r\n"
        + "X-EXAMPLE-COLOUR:teal\r\n"
        + "DESCRIPTION:The autumn issue\\, the reader survey and the caf\u{E9}'s ad slot\\, with\r\n  the rate card.\r\n"
        + "BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Sponsor call soon\r\nTRIGGER:-PT15M\r\nEND:VALARM\r\n"
        + "END:VEVENT\r\nEND:VCALENDAR\r\n"

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return utc.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    func testChangingAnEventPutsItOverTheObjectReadWithItsEtagKeepingEveryLineBudDoesNotWrite() async throws {
        let http = ScriptedHTTP([(held, 200), ("", 204)])
        let cal = CalDAV(server: server, user: "sam", password: "p", http: http)
        let url = URL(string: "https://cal.example.org/calendars/sam/home/sponsor-call.ics")!
        let notes = try XCTUnwrap(ICS.events(in: held).first?.notes)
        let event = CalDAV.Event(uid: "sponsor-call", title: "Sponsor call, moved", start: at(11, 15), end: at(11, 16), notes: notes)
        try await cal.update(event, at: url, etag: "\"e-3\"", now: at(5, 10))
        XCTAssertEqual(http.asked.map(\.httpMethod), ["GET", "PUT"])
        XCTAssertEqual(http.asked.map(\.url), [url, url])
        let put = http.asked[1]
        XCTAssertEqual(put.value(forHTTPHeaderField: "If-Match"), "\"e-3\"", "only over the object as it was read")
        XCTAssertNil(put.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(put.value(forHTTPHeaderField: "Content-Type"), "text/calendar; charset=utf-8")
        let body = String(decoding: put.httpBody ?? Data(), as: UTF8.self)
        let expected = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//Example//Calendar//EN\r\nBEGIN:VEVENT\r\n"
            + "UID:sponsor-call\r\nDTSTAMP:20261105T100000Z\r\nSEQUENCE:3\r\nSUMMARY:Sponsor call\\, moved\r\n"
            + "DTSTART:20261111T150000Z\r\n"
            + "ORGANIZER;CN=Editor:mailto:editor@example.com\r\n"
            + "ATTENDEE;CN=Brightwell and Lane Advertising;PARTSTAT=NEEDS-ACTION;RSVP=TRU\r\n E:mailto:ads@example.org\r\n"
            + "X-EXAMPLE-COLOUR:teal\r\n"
            + ICS.fold("DESCRIPTION:" + ICS.escape(notes)) + "\r\n"
            + "BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Sponsor call soon\r\nTRIGGER:-PT15M\r\nEND:VALARM\r\n"
            + "DTEND:20261111T160000Z\r\n"
            + "END:VEVENT\r\nEND:VCALENDAR\r\n"
        XCTAssertEqual(body, expected)
        let read = try XCTUnwrap(ICS.events(in: body).first)
        XCTAssertEqual(read.summary, "Sponsor call, moved")
        XCTAssertEqual(read.start, at(11, 15))
        XCTAssertEqual(read.end, at(11, 16))
        XCTAssertEqual(read.notes, notes)
        XCTAssertEqual(read.attendees, ["ads@example.org"])
    }

    func testAChangeTheServerRefusesAsStaleSaysSo() async {
        let http = ScriptedHTTP([(held, 200), ("", 412)])
        let cal = CalDAV(server: server, user: "sam", password: "p", http: http)
        do {
            try await cal.update(
                CalDAV.Event(uid: "sponsor-call", title: "Sponsor call", start: at(11, 15), end: at(11, 16)),
                at: URL(string: "https://cal.example.org/calendars/sam/home/sponsor-call.ics")!, etag: "\"e-3\"")
            XCTFail("Expected the server's status")
        } catch {
            XCTAssertEqual(error as? SourceError, .status(412))
        }
    }

    func testRewritingAddsWhatIsMissingAndDropsAPlaceOrNotesTheEventNoLongerHas() {
        let text = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:fair\nSUMMARY:Summer fair\nLOCATION:Elm Street\nDESCRIPTION:Stall 4\n"
            + "DTSTART:20261110T090000Z\nEND:VEVENT\nEND:VCALENDAR\n"
        let placed = CalDAV.Event(uid: "fair", title: "Summer fair", start: at(10, 9), end: at(10, 12), location: "Park Road")
        XCTAssertEqual(
            ICS.replacing(placed, in: text, stamp: at(5, 10)),
            "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:fair\nSUMMARY:Summer fair\nLOCATION:Park Road\n"
                + "DTSTART:20261110T090000Z\nDTSTAMP:20261105T100000Z\nDTEND:20261110T120000Z\nSEQUENCE:1\nEND:VEVENT\nEND:VCALENDAR\n",
            "line feeds alone stay line feeds; the stamp, end and sequence are added before the end")
    }

    func testOnlyTheEventOfTheUidIsRewritten() {
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VTIMEZONE\r\nTZID:Europe/Lisbon\r\nBEGIN:STANDARD\r\nDTSTART:19701025T020000\r\nEND:STANDARD\r\nEND:VTIMEZONE\r\n"
            + "BEGIN:VEVENT\r\nUID:other\r\nSUMMARY:Other\r\nEND:VEVENT\r\n"
            + "BEGIN:VEVENT\r\nUID:mine\r\nSUMMARY:Mine\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        let out = ICS.replacing(CalDAV.Event(uid: "mine", title: "Changed", start: at(10, 9), end: at(10, 10)), in: text, stamp: at(5, 10))
        XCTAssertTrue(out.hasPrefix("BEGIN:VCALENDAR\r\nBEGIN:VTIMEZONE\r\nTZID:Europe/Lisbon\r\nBEGIN:STANDARD\r\nDTSTART:19701025T020000\r\n"), out)
        XCTAssertTrue(out.contains("UID:other\r\nSUMMARY:Other\r\nEND:VEVENT"), out)
        XCTAssertTrue(out.contains("UID:mine\r\nSUMMARY:Changed\r\n"), out)
    }

    func testPutAndGetCarryTheObjectAsItIs() async throws {
        let http = ScriptedHTTP([(held, 200), ("", 201), ("", 204)])
        let cal = CalDAV(server: server, user: "sam", password: "p", http: http)
        let url = URL(string: "https://cal.example.org/calendars/sam/home/sponsor-call.ics")!
        let text = try await cal.object(at: url)
        XCTAssertEqual(text, held)
        try await cal.put(text: text, at: url)
        try await cal.delete(at: url, etag: "\"e-4\"")
        XCTAssertEqual(http.asked.map(\.httpMethod), ["GET", "PUT", "DELETE"])
        XCTAssertEqual(http.asked[1].value(forHTTPHeaderField: "If-None-Match"), "*", "put back only where nothing stands")
        XCTAssertEqual(String(decoding: http.asked[1].httpBody ?? Data(), as: UTF8.self), held)
        XCTAssertEqual(http.asked[2].value(forHTTPHeaderField: "If-Match"), "\"e-4\"")
    }
}
