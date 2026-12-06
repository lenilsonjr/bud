import Foundation

/// What a link to a GitHub, Linear or ClickUp page is, read from the URL alone: nothing is asked
/// of the service, so the state an item has there is never shown.
public struct LinkedItem: Hashable, Sendable {
    public enum Service: String, Hashable, Sendable, CaseIterable {
        case github, linear, clickup

        /// The service's name, for the mark's spoken label.
        public var name: String {
            switch self {
            case .github: return "GitHub"
            case .linear: return "Linear"
            case .clickup: return "ClickUp"
            }
        }

        /// The SF Symbol that stands in for the service's mark; Bud carries no brand artwork.
        public var symbol: String {
            switch self {
            case .github: return "chevron.left.forwardslash.chevron.right"
            case .linear: return "checkmark.circle"
            case .clickup: return "c.square.fill"
            }
        }
    }

    public enum Kind: Hashable, Sendable {
        case pullRequest, issue, task, list
    }

    public var service: Service
    public var kind: Kind
    /// The item's own id as the URL has it: "482" for a pull request, "ABC-123" for a Linear
    /// issue, the task id for ClickUp. A list's id is the part of the URL that names it.
    public var id: String
    /// A title the URL carries, as a Linear issue's slug does.
    public var title: String?

    public init(service: Service, kind: Kind, id: String, title: String? = nil) {
        self.service = service
        self.kind = kind
        self.id = id
        self.title = title
    }

    /// What the row shows beside the mark: "PR #482", "#17", "ABC-123", the task id. Nil for a
    /// list, which shows only the mark.
    public var shown: String? {
        switch kind {
        case .pullRequest: return "PR #\(id)"
        case .issue: return service == .github ? "#\(id)" : id
        case .task: return id
        case .list: return nil
        }
    }
}

/// Reads GitHub, Linear and ClickUp links. One line of patterns per service, matched against the
/// URL's path once its host is known.
public enum LinkParser {
    private struct Pattern {
        let kind: LinkedItem.Kind
        let regex: NSRegularExpression
        /// The capture group that holds the id, and the one that holds a slug, if any.
        let id: Int
        let slug: Int?

        init(_ kind: LinkedItem.Kind, _ pattern: String, id: Int = 1, slug: Int? = nil) {
            self.kind = kind
            // The patterns are constants; one that does not compile is a bug the tests catch.
            regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            self.id = id
            self.slug = slug
        }
    }

    private static let services: [(LinkedItem.Service, Set<String>, [Pattern])] = [
        (.github, ["github.com"], [
            Pattern(.pullRequest, #"^/[^/]+/[^/]+/pull/(\d+)(?:/.*)?$"#),
            Pattern(.issue, #"^/[^/]+/[^/]+/issues/(\d+)(?:/.*)?$"#),
            Pattern(.list, #"^/([^/]+/[^/]+/(?:pulls|issues))/?$"#),
            Pattern(.list, #"^/(pulls|issues)(?:/.*)?$"#),
        ]),
        (.linear, ["linear.app"], [
            Pattern(.issue, #"^/[^/]+/issue/([a-z][a-z0-9]*-\d+)(?:/([^/]+))?/?$"#, slug: 2),
            Pattern(.list, #"^/([^/]+/(?:view|project|team|my-issues|projects|views)(?:/.*)?)$"#),
        ]),
        (.clickup, ["app.clickup.com"], [
            Pattern(.task, #"^/t/(?:\d+/)?([a-z0-9][a-z0-9_-]*)/?$"#),
            Pattern(.list, #"^/(\d+/v/.+?)/?$"#),
        ]),
    ]

    /// The item a URL points at, or nil when it is not a page on one of the services Bud reads.
    public static func parse(_ url: URL) -> LinkedItem? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard let entry = services.first(where: { $0.1.contains(host) }) else { return nil }
        let (service, _, patterns) = entry
        let path = url.path
        let whole = NSRange(path.startIndex..., in: path)
        for pattern in patterns {
            guard let match = pattern.regex.firstMatch(in: path, range: whole),
                  let idRange = Range(match.range(at: pattern.id), in: path) else { continue }
            var id = String(path[idRange])
            if service == .linear, pattern.kind == .issue { id = id.uppercased() }
            var named: String?
            if let group = pattern.slug, let slugRange = Range(match.range(at: group), in: path) {
                named = Self.title(fromSlug: String(path[slugRange]))
            }
            return LinkedItem(service: service, kind: pattern.kind, id: id, title: named)
        }
        return nil
    }

    /// "fix-the-quote-pdf" reads "Fix the quote pdf". Nil when the slug has no words.
    static func title(fromSlug slug: String) -> String? {
        let decoded = slug.removingPercentEncoding ?? slug
        let words = decoded.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == "+" }).map(String.init)
        guard let first = words.first else { return nil }
        let head: String = first.prefix(1).uppercased() + first.dropFirst()
        let line: String = ([head] + words.dropFirst()).joined(separator: " ")
        return line.trimmingCharacters(in: .whitespaces).isEmpty ? nil : line
    }
}
