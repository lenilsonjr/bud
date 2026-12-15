import Foundation

/// A link into the app from outside it, as the widgets open it: Today, the Inbox, the Inbox
/// with its add line taking the keyboard, or one bud. Anything else is no link at all. A bud's
/// link is the one a document's text draws for a link to a bud, the id as the host.
public enum DeepLink: Hashable, Sendable {
    case today
    case inbox
    case inboxAdd
    case bud(UUID)

    /// The scheme the iPhone app answers to.
    public static let scheme = "bud"

    /// The link `url` stands for: `bud://today`, `bud://inbox`, `bud://inbox/add` or
    /// `bud://<uuid>`. Nil for another scheme, another path or a host that is neither a page
    /// nor a bud id.
    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let host = url.host?.lowercased() else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        switch (host, parts.count) {
        case ("today", 0): self = .today
        case ("inbox", 0): self = .inbox
        case ("inbox", 1) where parts[0].lowercased() == "add": self = .inboxAdd
        case (_, 0):
            guard let id = UUID(uuidString: host) else { return nil }
            self = .bud(id)
        default: return nil
        }
    }

    /// Whether the link waits for `tree` to read more before it can be followed: a bud the tree
    /// does not hold yet. The pages are always there.
    public func waits(in tree: Tree) -> Bool {
        if case .bud(let id) = self { return tree.bud(id) == nil }
        return false
    }

    /// The link as a URL, which `init?(_:)` reads back as the same link.
    public var url: URL {
        let path: String
        switch self {
        case .today: path = "today"
        case .inbox: path = "inbox"
        case .inboxAdd: path = "inbox/add"
        case .bud(let id): path = id.uuidString
        }
        // Every part is plain ASCII, so the address always parses.
        return URL(string: "\(Self.scheme)://\(path)")!
    }
}
