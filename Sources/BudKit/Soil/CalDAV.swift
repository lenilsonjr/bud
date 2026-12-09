import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Calendars over CalDAV: a server, a user name and an app password find the calendars; Bud
/// reads the events of one over a span of days, and asks the calendar's sync token first,
/// reading again only when it moved.
public struct CalDAV: Sendable {
    public struct Calendar: Hashable, Sendable, Identifiable {
        public let url: URL
        public let name: String
        /// The colour the server gives it, "#RRGGBB" or "#RRGGBBAA"; nil when it gives none.
        public var color: String?
        /// Where the server puts it among the others; nil when it says nothing.
        public var order: Int?
        public var id: URL { url }

        public init(url: URL, name: String, color: String? = nil, order: Int? = nil) {
            self.url = url
            self.name = name
            self.color = color
            self.order = order
        }
    }

    public let server: URL
    public let user: String
    public let password: String
    public let http: HTTP

    public init(server: URL, user: String, password: String, http: HTTP = NetworkHTTP()) {
        self.server = server
        self.user = user
        self.password = password
        self.http = http
    }

    /// The calendars that hold events, in the server's order, then by name, each with its colour.
    public func calendars() async throws -> [Calendar] {
        let principal = try await principal()
        let home = try await href(
            at: principal, depth: 0,
            prop: "<c:calendar-home-set/>", inside: "calendar-home-set")
        let tree = try await xml(
            "PROPFIND", at: home, depth: 1,
            body: Self.propfind("<d:displayname/><d:resourcetype/><c:supported-calendar-component-set/><ic:calendar-color/><ic:calendar-order/>"))
        let calendars = tree.all("response").compactMap { response -> Calendar? in
            guard let path = response.first("href")?.text, response.first("resourcetype")?.first("calendar") != nil else { return nil }
            let comps = response.first("supported-calendar-component-set")?.all("comp").compactMap { $0.attributes["name"] } ?? ["VEVENT"]
            guard comps.contains("VEVENT"), let url = URL(string: path, relativeTo: home)?.absoluteURL else { return nil }
            let name = response.first("displayname")?.text ?? url.lastPathComponent
            let order = response.first("calendar-order").flatMap { Int($0.text.trimmingCharacters(in: .whitespaces)) }
            return Calendar(
                url: url, name: name.isEmpty ? url.lastPathComponent : name, color: Swatch.hashed(response.first("calendar-color")?.text),
                order: order)
        }
        // One with no order of its own comes after the ones that have one.
        return calendars.sorted { a, b in
            if a.order != b.order { return (a.order ?? .max) < (b.order ?? .max) }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// The calendar's sync token, which moves whenever an event in it changes.
    public func syncToken(of calendar: URL) async throws -> String? {
        let tree = try await xml("PROPFIND", at: calendar, depth: 0, body: Self.propfind("<d:sync-token/><cs:getctag/>"))
        return tree.first("sync-token")?.text ?? tree.first("getctag")?.text
    }

    /// The events that fall in `span`, repeats expanded by the server over it, cancelled ones marked.
    /// Each carries the object it lives in and that object's etag, which a change writes against.
    public func window(of calendar: URL, span: DateInterval) async throws -> [SourceItem] {
        let start = Self.stamp(span.start), end = Self.stamp(span.end)
        let body = """
        <?xml version="1.0" encoding="utf-8"?>
        <c:calendar-query xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">
          <d:prop><d:getetag/><c:calendar-data><c:expand start="\(start)" end="\(end)"/></c:calendar-data></d:prop>
          <c:filter><c:comp-filter name="VCALENDAR"><c:comp-filter name="VEVENT">
            <c:time-range start="\(start)" end="\(end)"/>
          </c:comp-filter></c:comp-filter></c:filter>
        </c:calendar-query>
        """
        let tree = try await xml("REPORT", at: calendar, depth: 1, body: body)
        return tree.all("response").flatMap { response -> [SourceItem] in
            guard let data = response.first("calendar-data") else { return [] }
            let resource = response.first("href").flatMap { URL(string: $0.text, relativeTo: calendar)?.absoluteURL }
            let etag = response.first("getetag")?.text
            return ICS.events(in: data.text).map { event in
                var item = event.item(me: user)
                item.resource = resource
                item.etag = etag.flatMap { $0.isEmpty ? nil : $0 }
                return item
            }
        }
    }

    /// An event Bud writes: a uid, a title, when it starts and ends, whether it is all day, and
    /// its place and notes. An all-day event starts at the midnight of its first day and ends at
    /// the midnight after its last.
    public struct Event: Hashable, Sendable {
        public var uid: String
        public var title: String
        public var start: Date
        public var end: Date
        public var allDay: Bool
        public var location: String?
        public var notes: String?

        public init(
            uid: String = UUID().uuidString, title: String, start: Date, end: Date, allDay: Bool = false, location: String? = nil,
            notes: String? = nil
        ) {
            self.uid = uid
            self.title = title
            self.start = start
            self.end = end
            self.allDay = allDay
            self.location = location
            self.notes = notes
        }
    }

    /// Puts a new event in a calendar, as a calendar object named for its uid, and hands back
    /// where it lives. The server refuses it rather than replace an object already there. An
    /// all-day event's days are written as they fall in `zone`.
    @discardableResult
    public func create(_ event: Event, in calendar: URL, now: Date = Date(), zone: TimeZone = .current) async throws -> URL {
        let url = Self.resource(of: event.uid, in: calendar)
        try await write("PUT", at: url, body: ICS.calendar(event, stamp: now, zone: zone), headers: ["If-None-Match": "*"])
        return url
    }

    /// Writes an event over the object at `url` only while the object is still the one read with
    /// `etag`: the server refuses it with a 412 when another client changed it since. The object
    /// is fetched and rewritten in place, so what Bud does not write, the people invited, the
    /// alarms, another app's own lines, stays as the server had it.
    public func update(_ event: Event, at url: URL, etag: String, now: Date = Date(), zone: TimeZone = .current) async throws {
        let text = try await object(at: url)
        let body = ICS.replacing(event, in: text, stamp: now, zone: zone)
        try await write("PUT", at: url, body: body, headers: ["If-Match": etag])
    }

    /// The calendar object at `url`, as the server holds it.
    public func object(at url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        return String(decoding: try await send(request), as: UTF8.self)
    }

    /// Puts a calendar object's text at `url` as a new object, as Undo puts back one taken out.
    /// The server refuses it rather than replace an object already there.
    public func put(text: String, at url: URL) async throws {
        try await write("PUT", at: url, body: text, headers: ["If-None-Match": "*"])
    }

    /// Takes the object at `url` out of its calendar; with `etag`, only while it is still the one
    /// read with it.
    public func delete(at url: URL, etag: String? = nil) async throws {
        try await write("DELETE", at: url, body: nil, headers: etag.map { ["If-Match": $0] } ?? [:])
    }

    /// Where an event of this uid lives in a calendar.
    static func resource(of uid: String, in calendar: URL) -> URL {
        calendar.appendingPathComponent("\(uid).ics")
    }

    // MARK: requests

    /// The principal behind the address given, or behind the host's `.well-known/caldav` (RFC 6764)
    /// when that address has no DAV to answer with: Fastmail's root says 404, a web server's says
    /// 405 or hands back a page. A refused password stops the search at once.
    private func principal() async throws -> URL {
        let wellKnown = URL(string: "/.well-known/caldav", relativeTo: server)?.absoluteURL ?? server
        do {
            return try await href(at: server, depth: 0, prop: "<d:current-user-principal/>", inside: "current-user-principal")
        } catch SourceError.unauthorized {
            throw SourceError.unauthorized
        } catch where wellKnown != server {
            return try await href(at: wellKnown, depth: 0, prop: "<d:current-user-principal/>", inside: "current-user-principal")
        }
    }

    private func href(at url: URL, depth: Int, prop: String, inside name: String) async throws -> URL {
        let tree = try await xml("PROPFIND", at: url, depth: depth, body: Self.propfind(prop))
        guard let path = tree.first(name)?.first("href")?.text, let found = URL(string: path, relativeTo: url)?.absoluteURL else {
            throw SourceError.unreadable(name)
        }
        return found
    }

    private func xml(_ method: String, at url: URL, depth: Int, body: String) async throws -> XMLNode {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("\(depth)", forHTTPHeaderField: "Depth")
        request.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        let data = try await send(request)
        guard let tree = XMLNode.parse(data) else { throw SourceError.unreadable(method) }
        tree.dropMissing()
        return tree
    }

    private func write(_ method: String, at url: URL, body: String?, headers: [String: String]) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body {
            request.setValue("text/calendar; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(body.utf8)
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        _ = try await send(request)
    }

    /// Sends a request with the account's password; a refused one throws `unauthorized`, any
    /// other answer outside 2xx its status.
    private func send(_ request: URLRequest) async throws -> Data {
        var request = request
        request.setValue("Basic \(Data("\(user):\(password)".utf8).base64EncodedString())", forHTTPHeaderField: "Authorization")
        let (data, status) = try await http.send(request)
        if status == 401 || status == 403 { throw SourceError.unauthorized }
        guard (200..<300).contains(status) else { throw SourceError.status(status) }
        return data
    }

    private static func propfind(_ props: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav" xmlns:cs="http://calendarserver.org/ns/"
          xmlns:ic="http://apple.com/ns/ical/">
          <d:prop>\(props)</d:prop>
        </d:propfind>
        """
    }

    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }
}

/// A parsed XML element: its local name without the namespace prefix, attributes, children and text.
final class XMLNode: @unchecked Sendable {
    let name: String
    var attributes: [String: String]
    var children: [XMLNode] = []
    var text = ""

    init(name: String, attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    /// The first element of this name at any depth, this one included.
    func first(_ name: String) -> XMLNode? {
        if self.name == name { return self }
        for child in children { if let found = child.first(name) { return found } }
        return nil
    }

    /// Every element of this name at any depth, in document order.
    func all(_ name: String) -> [XMLNode] {
        (self.name == name ? [self] : []) + children.flatMap { $0.all(name) }
    }

    /// Takes out each `propstat` whose status is not 200: a property the server does not have comes
    /// back empty under a 404, and reads as present otherwise.
    func dropMissing() {
        children.removeAll { $0.name == "propstat" && !($0.first("status")?.text.contains(" 200") ?? true) }
        for child in children { child.dropMissing() }
    }

    static func parse(_ data: Data) -> XMLNode? {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse() else { return nil }
        return builder.root
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var root: XMLNode?
        var stack: [XMLNode] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let local = name.split(separator: ":").last.map(String.init) ?? name
            let node = XMLNode(name: local, attributes: attributes)
            stack.last?.children.append(node)
            if root == nil { root = node }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if let node = stack.popLast() { node.text = node.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            stack.last?.text += String(decoding: data, as: UTF8.self)
        }
    }
}

/// Just enough iCalendar to read events: the uid, summary, start, location and status, and for
/// the event's details its link, how many people it invites and its description.
enum ICS {
    struct Event: Equatable {
        var uid: String
        var recurrence: String?
        var summary: String
        var start: Date?
        /// Where it ends: its DTEND, or its start plus its DURATION.
        var end: Date?
        var location: String?
        var cancelled: Bool
        /// Its URL: a meeting link, or the event's page.
        var url: URL? = nil
        /// The addresses of the people it invites who have not declined, lowercased; a room or a
        /// resource is no person. An attendee with no address counts as an empty one.
        var attendees: [String] = []
        /// Its DESCRIPTION, line breaks kept.
        var notes: String? = nil
        /// It repeats, or is one occurrence of a repeat: an RRULE or RDATE, or a RECURRENCE-ID.
        var repeats = false

        var item: SourceItem { item(me: nil) }

        /// One occurrence is one item: a repeat carries its occurrence in the id. With no URL of
        /// its own, a location that starts with a web address has that address as its link. `me`
        /// is the account's own address, which says whether the reader is among those invited.
        func item(me: String?) -> SourceItem {
            let id = recurrence.map { "\(uid)/\($0)" } ?? uid
            let me = me?.lowercased()
            return SourceItem(
                id: id, title: summary, detail: location, date: start, end: end, cancelled: cancelled,
                link: url ?? location.flatMap(ICS.webAddress), attendees: attendees.isEmpty ? nil : attendees.count,
                invitesYou: attendees.isEmpty ? nil : me.map { !$0.isEmpty && attendees.contains($0) } ?? false,
                notes: notes, repeats: repeats || recurrence != nil, location: location)
        }
    }

    static func events(in text: String) -> [Event] {
        var events: [Event] = []
        var current: Event?
        // An alarm inside an event has its own UID and SUMMARY; its lines are not the event's.
        var nested = 0
        var duration: (days: Int, seconds: TimeInterval)?
        // The zone the start is read in, so a duration's days are added as days there.
        var zone = TimeZone.current
        for line in unfold(text) {
            let (name, params, value) = split(line)
            if current != nil, name == "BEGIN", value != "VEVENT" { nested += 1; continue }
            if current != nil, nested > 0 {
                if name == "END" { nested -= 1 }
                continue
            }
            switch name {
            case "BEGIN" where value == "VEVENT":
                current = Event(uid: "", summary: "Untitled event", cancelled: false)
                duration = nil
            case "END" where value == "VEVENT":
                if var event = current, !event.uid.isEmpty {
                    if event.end == nil, let duration, let start = event.start {
                        var calendar = Calendar(identifier: .gregorian)
                        calendar.timeZone = zone
                        event.end = calendar.date(byAdding: .day, value: duration.days, to: start)?.addingTimeInterval(duration.seconds)
                    }
                    events.append(event)
                }
                current = nil
            case "UID": current?.uid = value
            case "RECURRENCE-ID": current?.recurrence = value
            case "RRULE", "RDATE": current?.repeats = true
            case "SUMMARY": if !value.isEmpty { current?.summary = unescape(value) }
            case "LOCATION": current?.location = value.isEmpty ? nil : unescape(value)
            case "URL": current?.url = webAddress(value)
            case "ATTENDEE":
                // A room or a resource is no person, and one who declined is not coming.
                let kind = params["CUTYPE"]?.uppercased() ?? "INDIVIDUAL"
                guard kind == "INDIVIDUAL", params["PARTSTAT"]?.uppercased() != "DECLINED" else { break }
                let address = value.lowercased().hasPrefix("mailto:") ? String(value.dropFirst(7)) : value
                current?.attendees.append(address.trimmingCharacters(in: .whitespaces).lowercased())
            case "DESCRIPTION":
                let notes = unescape(value, keepingLines: true).trimmingCharacters(in: .whitespacesAndNewlines)
                current?.notes = notes.isEmpty ? nil : notes
            case "STATUS": current?.cancelled = value.uppercased() == "CANCELLED"
            case "DTSTART":
                current?.start = date(value, params: params)
                zone = value.hasSuffix("Z") ? TimeZone(identifier: "UTC") ?? .current : params["TZID"].flatMap(TimeZone.init(identifier:)) ?? .current
            case "DTEND": current?.end = date(value, params: params)
            case "DURATION": duration = self.duration(value)
            default: break
            }
        }
        return events
    }

    /// One event as a calendar object: a VCALENDAR holding one VEVENT with its uid, the time it
    /// was written, its start and end, its title, its place and notes when it has them, and its
    /// first sequence; lines end in CRLF and fold at 75 octets, as RFC 5545 asks. A timed event's
    /// ends are UTC instants, an all-day event's its dates in `zone`.
    static func calendar(_ event: CalDAV.Event, stamp: Date, zone: TimeZone = .current) -> String {
        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Bud//Bud//EN",
            "CALSCALE:GREGORIAN",
            "BEGIN:VEVENT",
            "UID:\(event.uid)",
        ]
        lines += written(event, stamp: stamp, zone: zone, sequence: 0).map(\.line)
        lines += ["END:VEVENT", "END:VCALENDAR"]
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    /// The properties Bud writes for an event, in the order a new object carries them, by name;
    /// a place or notes it does not have are left out.
    static func written(_ event: CalDAV.Event, stamp: Date, zone: TimeZone, sequence: Int) -> [(name: String, line: String)] {
        let (start, end) = times(event, zone: zone)
        var lines = [("DTSTAMP", "DTSTAMP:\(CalDAV.stamp(stamp))"), ("DTSTART", start), ("DTEND", end), ("SUMMARY", "SUMMARY:\(escape(event.title))")]
        if let location = event.location { lines.append(("LOCATION", "LOCATION:\(escape(location))")) }
        if let notes = event.notes { lines.append(("DESCRIPTION", "DESCRIPTION:\(escape(notes))")) }
        lines.append(("SEQUENCE", "SEQUENCE:\(sequence)"))
        return lines.map { (name: $0.0, line: $0.1) }
    }

    /// DTSTART and DTEND as Bud writes them: UTC instants, or for an all-day event the first day
    /// and the day after the last as dates in `zone`.
    static func times(_ event: CalDAV.Event, zone: TimeZone) -> (start: String, end: String) {
        guard event.allDay else { return ("DTSTART:\(CalDAV.stamp(event.start))", "DTEND:\(CalDAV.stamp(event.end))") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = zone
        formatter.dateFormat = "yyyyMMdd"
        let first = calendar.startOfDay(for: event.start)
        let last = max(first, calendar.startOfDay(for: event.end.addingTimeInterval(-1)))
        let after = calendar.date(byAdding: .day, value: 1, to: last) ?? last.addingTimeInterval(86_400)
        return ("DTSTART;VALUE=DATE:\(formatter.string(from: first))", "DTEND;VALUE=DATE:\(formatter.string(from: after))")
    }

    /// A calendar object the server holds with one event's fields written over it: the VEVENT of
    /// the event's uid, or the first, has its SUMMARY, DTSTART, DTEND, LOCATION, DESCRIPTION,
    /// DTSTAMP and SEQUENCE lines rewritten where they stand, the sequence one past the one it
    /// had, and the ones it lacks added before its end. A DURATION goes, since DTEND says where it
    /// ends; a LOCATION or DESCRIPTION the event no longer has goes too. Every other line stays as
    /// it was, byte for byte, folds included: the people invited, the alarms inside, another
    /// app's own lines. Only the lines written are unfolded and folded again.
    static func replacing(_ event: CalDAV.Event, in text: String, stamp: Date, zone: TimeZone = .current) -> String {
        let crlf = text.contains("\r\n")
        // Each physical line keeps its own carriage return, so a line left alone goes back as it
        // came. Split by scalar: a CR and LF together are one character to a string.
        let physical = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
        func bare(_ line: String) -> String { line.hasSuffix("\r") ? String(line.dropLast()) : line }
        // Logical lines: a first physical line and the continuations that follow it.
        var units: [(range: Range<Int>, name: String, value: String)] = []
        var i = 0
        while i < physical.count {
            var logical = bare(physical[i])
            var j = i + 1
            while j < physical.count, let first = physical[j].first, first == " " || first == "\t" {
                logical += bare(physical[j]).dropFirst()
                j += 1
            }
            let (name, _, value) = split(logical)
            units.append((i..<j, name, value))
            i = j
        }
        // The VEVENTs at the top of the object: where each begins and ends, its uid and sequence.
        var events: [(begin: Int, end: Int, uid: String, occurrence: Bool, sequence: Int)] = []
        var depth = 0
        var open: (begin: Int, uid: String, occurrence: Bool, sequence: Int)?
        for (index, unit) in units.enumerated() {
            if unit.name == "BEGIN" {
                if open == nil, unit.value.uppercased() == "VEVENT" {
                    open = (index, "", false, 0)
                    depth = 0
                } else if open != nil {
                    depth += 1
                }
            } else if unit.name == "END", open != nil {
                if depth > 0 {
                    depth -= 1
                } else if let found = open {
                    events.append((found.begin, index, found.uid, found.occurrence, found.sequence))
                    open = nil
                }
            } else if open != nil, depth == 0 {
                switch unit.name {
                case "UID": open?.uid = unit.value
                case "RECURRENCE-ID": open?.occurrence = true
                case "SEQUENCE": open?.sequence = Int(unit.value.trimmingCharacters(in: .whitespaces)) ?? 0
                default: break
                }
            }
        }
        guard let target = events.first(where: { $0.uid == event.uid && !$0.occurrence }) ?? events.first else { return text }
        let lines = written(event, stamp: stamp, zone: zone, sequence: target.sequence + 1)
        var pending = lines
        func physicalLines(_ line: String) -> [String] {
            fold(line).replacingOccurrences(of: "\r\n", with: "\n").unicodeScalars
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { String(String.UnicodeScalarView($0)) + (crlf ? "\r" : "") }
        }
        let managed: Set<String> = ["SUMMARY", "DTSTART", "DTEND", "LOCATION", "DESCRIPTION", "DTSTAMP", "SEQUENCE", "DURATION"]
        var out: [String] = []
        depth = 0
        for (index, unit) in units.enumerated() {
            let inside = index > target.begin && index < target.end
            if inside, unit.name == "BEGIN" { depth += 1 }
            if inside, unit.name == "END" { depth -= 1 }
            if inside, depth == 0, managed.contains(unit.name) {
                // Written where the first of its name stands; a second of a name goes.
                if let at = pending.firstIndex(where: { $0.name == unit.name }) {
                    out += physicalLines(pending.remove(at: at).line)
                }
                continue
            }
            if index == target.end {
                for line in pending { out += physicalLines(line.line) }
                pending = []
            }
            out += physical[unit.range]
        }
        return out.joined(separator: "\n")
    }

    /// Text as a value: a backslash, a semicolon and a comma escaped, a line break as `\n`.
    static func escape(_ text: String) -> String {
        var out = ""
        for char in text {
            switch char {
            case "\\": out += "\\\\"
            case ";": out += "\\;"
            case ",": out += "\\,"
            case "\n", "\r\n", "\r": out += "\\n"
            default: out.append(char)
            }
        }
        return out
    }

    /// A line longer than 75 octets broken into a first line and continuations that start with
    /// a space, never inside a character.
    static func fold(_ line: String) -> String {
        var out = "", count = 0
        for char in line {
            let size = String(char).utf8.count
            if count + size > 75 {
                out += "\r\n "
                count = 1
            }
            out.append(char)
            count += size
        }
        return out
    }

    /// A long line continues on the next one after a space or a tab.
    static func unfold(_ text: String) -> [String] {
        var lines: [String] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = raw.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += raw.dropFirst()
            } else {
                lines.append(String(raw))
            }
        }
        return lines
    }

    /// `DTSTART;TZID=Europe/Lisbon:20261106T090000` into its name, parameters and value.
    static func split(_ line: String) -> (String, [String: String], String) {
        guard let colon = line.firstIndex(of: ":") else { return (line, [:], "") }
        let head = line[..<colon].split(separator: ";").map(String.init)
        var params: [String: String] = [:]
        for part in head.dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            if pair.count == 2 { params[pair[0].uppercased()] = pair[1] }
        }
        return ((head.first ?? "").uppercased(), params, String(line[line.index(after: colon)...]))
    }

    /// UTC with a Z, local to TZID, or floating in this device's zone; a date alone is midnight.
    static func date(_ value: String, params: [String: String]) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if value.count == 8 || params["VALUE"] == "DATE" {
            formatter.dateFormat = "yyyyMMdd"
            formatter.timeZone = .current
            return formatter.date(from: String(value.prefix(8)))
        }
        if value.hasSuffix("Z") {
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        } else {
            formatter.timeZone = params["TZID"].flatMap(TimeZone.init(identifier:)) ?? .current
            formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        }
        return formatter.date(from: value)
    }

    /// `PT1H30M`, `P1D`, `P1W` as days and seconds, kept apart so days are added on the
    /// calendar and a day over a clock change stays a day; nil for what it cannot read.
    static func duration(_ value: String) -> (days: Int, seconds: TimeInterval)? {
        var text = Substring(value.uppercased())
        let sign: Double = text.first == "-" ? -1 : 1
        if text.first == "-" || text.first == "+" { text = text.dropFirst() }
        guard text.first == "P" else { return nil }
        var days = 0.0, total = 0.0, number = ""
        for char in text.dropFirst() {
            if char.isNumber { number.append(char); continue }
            if char == "T" { continue }
            guard let amount = Double(number) else { return nil }
            switch char {
            case "W": days += amount * 7
            case "D": days += amount
            case "H": total += amount * 3_600
            case "M": total += amount * 60
            case "S": total += amount
            default: return nil
            }
            number = ""
        }
        return number.isEmpty ? (Int(sign * days), sign * total) : nil
    }

    /// A web address, http or https, from the first word of a value, so a room or a passcode
    /// after it stays out of the link; nil for anything else.
    static func webAddress(_ value: String) -> URL? {
        guard let first = value.split(whereSeparator: { $0.isWhitespace }).first, let url = URL(string: String(first)), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url
    }

    /// Text with its escapes read in one pass, so an escaped backslash stays a backslash: a line
    /// break becomes a space, or stays one with `keepingLines`.
    static func unescape(_ value: String, keepingLines: Bool = false) -> String {
        var out = ""
        var escaped = false
        for char in value {
            if escaped {
                switch char {
                case "n", "N": out.append(keepingLines ? "\n" : " ")
                default: out.append(char)
                }
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else {
                out.append(char)
            }
        }
        if escaped { out.append("\\") }
        return out
    }
}
