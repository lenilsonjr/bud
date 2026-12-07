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
        guard TodoLink.url(from: url.absoluteString) != nil, let host = TodoText.host(url)?.lowercased() else { return nil }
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
        let line: String = ([first.firstCapitalized] + words.dropFirst()).joined(separator: " ")
        return line.trimmingCharacters(in: .whitespaces).isEmpty ? nil : line
    }
}

/// A link in a body to something in the vault, as written: a `[[wiki]]` link's target, or the
/// path of a Markdown link with no scheme, `[name](Folder/Doc.md)` or `[name](<Folder/Doc.md>)`.
public struct VaultLinkText: Hashable, Sendable {
    /// The `[[link]]`'s target, or the path with its percent escapes read and any `./` or
    /// `#heading` left off.
    public var target: String
    /// Whether it is a `[[link]]`; a Markdown link to a path otherwise.
    public var wiki: Bool
    /// Which line of the body holds it, from 0.
    public var line: Int
    /// The line, trimmed, when it holds this link and nothing else.
    public var alone: String?
    /// Whether the line is a list item, `- `, `* ` or `+ `.
    public var listed: Bool

    public init(target: String, wiki: Bool, line: Int, alone: String? = nil, listed: Bool = false) {
        self.target = target
        self.wiki = wiki
        self.line = line
        self.alone = alone
        self.listed = listed
    }
}

extension LinkParser {
    /// The links to the vault in a body, in the order written, never inside code. A Markdown
    /// link with a scheme, `https:` or `mailto:`, is a web link and not one of them; an image,
    /// `![...](...)`, neither.
    public static func vaultLinks(in body: String) -> [VaultLinkText] {
        BudLinks.prose(body).flatMap { line -> [VaultLinkText] in
            let wiki = BudLinks.links(in: line.blank).map { ($0.range, $0.link.target, true) }
            let paths = markdownLinks(in: line.blank).filter { found in
                !wiki.contains { $0.0.overlaps(found.0) }
            }.map { ($0.0, $0.1, false) }
            let text = String(line.written).trimmingCharacters(in: .whitespacesAndNewlines)
            let lead = String(line.written.drop { $0 == " " || $0 == "\t" })
            let listed = ["- ", "* ", "+ "].contains { lead.hasPrefix($0) }
            return (wiki + paths).sorted { $0.0.lowerBound < $1.0.lowerBound }.map { range, target, isWiki in
                let written = String(line.written[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                return VaultLinkText(
                    target: target, wiki: isWiki, line: line.index, alone: written == text ? text : nil, listed: listed)
            }
        }
    }

    /// Each `[name](path)` and `[name](<path>)` in a line whose path has no scheme, with the
    /// characters it takes. A path without angle brackets may hold brackets of its own as long
    /// as they pair up: `[plan](Notes/Plan (draft).md)`.
    private static func markdownLinks(in line: [Character]) -> [(Range<Int>, String)] {
        var out: [(Range<Int>, String)] = []
        var i = 0
        while i < line.count {
            guard line[i] == "[", i == 0 || (line[i - 1] != "!" && line[i - 1] != "["), i + 1 < line.count, line[i + 1] != "[",
                  let close = line[(i + 1)...].firstIndex(of: "]"), close + 1 < line.count, line[close + 1] == "(" else {
                i += 1
                continue
            }
            guard let (start, end, after) = destination(in: line, from: close + 2) else {
                i = close + 1
                continue
            }
            if let target = vaultPath(String(line[start..<end])) { out.append((i..<(after + 1), target)) }
            i = after + 1
        }
        return out
    }

    /// Where a destination that starts at `from` sits: its first character, the one after its
    /// last, and the `)` that closes the link. Nil when the link does not close on the line.
    private static func destination(in line: [Character], from: Int) -> (Int, Int, Int)? {
        if from < line.count, line[from] == "<" {
            guard let end = line[(from + 1)...].firstIndex(of: ">"), end + 1 < line.count, line[end + 1] == ")" else { return nil }
            return (from + 1, end, end + 1)
        }
        var depth = 0
        var j = from
        while j < line.count {
            switch line[j] {
            case "(": depth += 1
            case ")":
                if depth == 0 { return (from, j, j) }
                depth -= 1
            default: break
            }
            j += 1
        }
        return nil
    }

    /// The vault path a Markdown link's destination names: nil for one with a scheme, an empty
    /// one, or one that is only a `#heading`.
    static func vaultPath(_ destination: String) -> String? {
        var path = destination.trimmingCharacters(in: .whitespaces)
        if path.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) != nil { return nil }
        if let hash = path.firstIndex(of: "#") { path = String(path[..<hash]) }
        path = path.removingPercentEncoding ?? path
        while path.hasPrefix("./") { path.removeFirst(2) }
        return path.isEmpty || path.contains(where: \.isNewline) ? nil : path
    }

    /// A file's path as the vault names it: relative to `folder` when it sits inside it, whole
    /// otherwise.
    public static func vaultRelative(_ path: String, in folder: URL?) -> String {
        guard let root = folder?.standardizedFileURL.path, path.hasPrefix(root + "/") else { return path }
        return String(path.dropFirst(root.count + 1))
    }
}

/// Where a link to the vault leads: a bud, or a file on disk with no bud for it.
public enum LinkLanding: Hashable, Sendable {
    case bud(UUID)
    case file(URL)
}

/// What a link's path is read against beyond the titles: the vault's folder, the bud the vault
/// keeps at a path, and whether a file is on disk. The default knows none of them, as the
/// memory vault and a picture do.
public struct VaultPlaces {
    public var folder: URL?
    /// The bud the vault keeps at a path, if it knows one there.
    public var bud: (String) -> UUID?
    public var exists: (URL) -> Bool

    public init(folder: URL? = nil, bud: @escaping (String) -> UUID? = { _ in nil }, exists: @escaping (URL) -> Bool = { _ in false }) {
        self.folder = folder
        self.bud = bud
        self.exists = exists
    }
}

/// A to-do's link to something in the vault, as its row and card draw it: the thing's emoji or
/// the symbol of its kind, and its title; a link that leads nowhere draws its path, greyed.
public struct TodoVaultLink: Hashable, Sendable {
    /// The target as written.
    public var target: String
    /// Where it leads; nil when nowhere.
    public var landing: LinkLanding?
    public var emoji: String?
    /// The symbol of the thing's kind, drawn when it has no emoji.
    public var symbol: String
    /// The thing's title, a file's name, or the path as written when it leads nowhere.
    public var title: String
    /// The body's line that holds the link alone, trimmed: the card draws the link in its place.
    public var line: String?

    /// What the store opens on a click: the bud, or the path it reads again; nil when nowhere.
    public var opens: TimeFor? {
        switch landing {
        case .bud(let id): return .bud(id)
        case .file: return .file(target)
        case nil: return nil
        }
    }
}

extension Tree {
    /// Where a link to the vault leads: the bud its target names by title or place, then the
    /// bud the vault keeps at that path, then a file on disk. A path under the vault's folder
    /// is read relative to it.
    public func landing(_ target: String, places: VaultPlaces = VaultPlaces()) -> LinkLanding? {
        landing(target, index: TitleIndex(self), places: places)
    }

    func landing(_ target: String, index: TitleIndex, places: VaultPlaces) -> LinkLanding? {
        let path = LinkParser.vaultRelative(target, in: places.folder)
        if let id = resolve(path, in: index) { return .bud(id) }
        for written in path.hasSuffix(".md") ? [path] : [path, path + ".md"] {
            if let id = places.bud(written), bud(id) != nil { return .bud(id) }
        }
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : places.folder?.appendingPathComponent(path)
        if let url, places.exists(url) { return .file(url) }
        return nil
    }

    /// The first link to the vault in `id`'s body that is not a to-do inside it, the way its
    /// row and card draw it. A list line's link to a to-do is one of the to-dos inside, which
    /// the card shows as rows; a link to the to-do itself is left out too.
    func vaultLink(of id: UUID, index: TitleIndex, places: VaultPlaces) -> TodoVaultLink? {
        guard let holder = bud(id) else { return nil }
        for link in LinkParser.vaultLinks(in: holder.body) {
            let landing = landing(link.target, index: index, places: places)
            switch landing {
            case .bud(let to)?:
                guard to != id, let thing = bud(to) else { continue }
                if link.listed, thing.state != nil { continue }
                let row = AreaRow(thing)
                let kind = pageKind(to, index: index) ?? .document
                return TodoVaultLink(
                    target: link.target, landing: landing, emoji: row.emoji, symbol: kind.symbol,
                    title: row.name.isEmpty ? (row.emoji ?? link.target) : row.name, line: link.alone)
            case .file(let url)?:
                return TodoVaultLink(target: link.target, landing: landing, symbol: "doc", title: url.lastPathComponent, line: link.alone)
            case nil:
                return TodoVaultLink(target: link.target, symbol: "circle.dashed", title: link.target, line: link.alone)
            }
        }
        return nil
    }
}
