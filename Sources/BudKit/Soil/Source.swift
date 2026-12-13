import Foundation

/// The kinds of source Bud reads. The raw value starts the `from` key a planted bud carries.
public enum SourceKind: String, CaseIterable, Codable, Sendable {
    case mail, calendar, github, linear, clickup

    /// The name the soil shows when the account has none of its own.
    public var name: String {
        switch self {
        case .mail: return "Mail"
        case .calendar: return "Calendar"
        case .github: return "GitHub"
        case .linear: return "Linear"
        case .clickup: return "ClickUp"
        }
    }

    /// The `from` key of an item of this kind, as in `mail:M1234`.
    public func key(_ id: String) -> String { "\(rawValue):\(id)" }
}

/// A source that reads the items assigned to you as a window and can say whether anything
/// changed since an update, as Linear and ClickUp do. A session is what one read asks with,
/// fetched once for both.
protocol TrackedSource: Sendable {
    associatedtype Session: Sendable
    func session() async throws -> Session
    func changed(since: Date, in session: Session) async throws -> Date?
    func window(in session: Session) async throws -> (items: [SourceItem], updated: Date?)
}

extension ClickUpTasks: TrackedSource {}

extension LinearIssues: TrackedSource {
    /// Linear's queries need nothing first.
    struct Session: Sendable {}

    func session() async throws -> Session { Session() }
    func changed(since: Date, in _: Session) async throws -> Date? { try await changed(since: since) }
    func window(in _: Session) async throws -> (items: [SourceItem], updated: Date?) { try await window() }
}

/// Instants as sources write them, read with formatters made once.
public enum SourceDates {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let whole = ISO8601DateFormatter()

    /// `2026-11-05T10:00:00.000Z`, with or without the fraction.
    public static func instant(_ text: String) -> Date? {
        fractional.date(from: text) ?? whole.date(from: text)
    }

    /// The same, with the fraction, for a query that asks since an instant.
    public static func stamp(_ date: Date) -> String {
        fractional.string(from: date)
    }
}

/// One thing a source shows below the soil: an email, an event, an issue. Nothing about it is
/// written to the vault until it is planted.
public struct SourceItem: Hashable, Codable, Sendable, Identifiable {
    /// What the source calls it.
    public var id: String
    public var title: String
    /// The second line: a sender, a time, a repository.
    public var detail: String?
    /// Mail: when it came. Calendar: when it starts. Linear and ClickUp: when it is due. GitHub: last update.
    public var date: Date?
    /// Calendar: when it ends.
    public var end: Date?
    /// Mail only.
    public var unread: Bool
    /// GitHub only.
    public var role: Role?
    /// Linear and ClickUp only: 1 urgent to 4 low; nil for none.
    public var priority: Int?
    /// Whether it plants as a to-do: flagged mail, issues, pull requests.
    public var todo: Bool
    /// Calendar: the event was cancelled. The soil leaves it out; a bud planted from it says so.
    public var cancelled: Bool
    public var url: URL?
    /// Calendar: the meeting link or page the event carries, which its details open. Apart from
    /// `url`, which a planted bud keeps to open the item where it came from.
    public var link: URL?
    /// Calendar: how many people it invites who have not declined; nil for none.
    public var attendees: Int?
    /// Calendar: whether the account's own address is among those invited; nil with no one invited.
    public var invitesYou: Bool?
    /// Calendar: the event's description.
    public var notes: String?
    /// Calendar: where the calendar object that holds the event lives, which a change writes to.
    public var resource: URL?
    /// Calendar: the object's etag as it was read, so a change is written only over that object.
    public var etag: String?
    /// Calendar: the event repeats, or is one occurrence of a repeat.
    public var repeats: Bool
    /// Calendar: its LOCATION as text. `detail` shows it, after the calendar's name with several.
    public var location: String?
    /// Calendar: the calendar of the account it was read from, and that calendar's name when it
    /// has one.
    public var calendarURL: URL?
    public var calendar: String?
    /// Calendar: the colour of the calendar it came from, "#RRGGBB" or "#RRGGBBAA"; nil for none.
    public var color: String?

    /// Why a GitHub item is in front of you, most pressing first.
    public enum Role: Int, Codable, Sendable, Comparable {
        case reviewRequest, assigned, mine

        public static func < (a: Role, b: Role) -> Bool { a.rawValue < b.rawValue }
    }

    public init(
        id: String, title: String, detail: String? = nil, date: Date? = nil, end: Date? = nil, unread: Bool = false,
        role: Role? = nil, priority: Int? = nil, todo: Bool = false, cancelled: Bool = false, url: URL? = nil,
        link: URL? = nil, attendees: Int? = nil, invitesYou: Bool? = nil, notes: String? = nil, resource: URL? = nil,
        etag: String? = nil, repeats: Bool = false, location: String? = nil, calendarURL: URL? = nil, calendar: String? = nil,
        color: String? = nil
    ) {
        self.cancelled = cancelled
        self.id = id
        self.title = title
        self.detail = detail
        self.date = date
        self.end = end
        self.unread = unread
        self.role = role
        self.priority = priority
        self.todo = todo
        self.url = url
        self.link = link
        self.attendees = attendees
        self.invitesYou = invitesYou
        self.notes = notes
        self.resource = resource
        self.etag = etag
        self.repeats = repeats
        self.location = location
        self.calendarURL = calendarURL
        self.calendar = calendar
        self.color = color
    }
}

/// A connected account, read live on this device. The list of accounts syncs; the token that
/// reads one stays in this device's Keychain, so another device sees the account locked.
public struct SourceAccount: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var kind: SourceKind
    /// What the soil and the toast call it: "Work mail", "Home calendar".
    public var name: String
    /// True when this device holds no token for it.
    public var locked: Bool
    /// What the soil shows: for a calendar, the events from the start of today to two weeks ahead.
    public var items: [SourceItem]
    /// Calendar: every event of the span it was read over, which the calendar views draw; nil
    /// when they are the items.
    public var events: [SourceItem]?
    /// Calendar: how many calendars it reads.
    public var calendars: Int

    public init(
        id: String, kind: SourceKind, name: String? = nil, locked: Bool = false, items: [SourceItem] = [], events: [SourceItem]? = nil,
        calendars: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.calendars = calendars
        self.name = name ?? kind.name
        self.locked = locked
        self.items = items
        self.events = events
    }
}
