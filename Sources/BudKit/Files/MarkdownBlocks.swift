import Foundation

/// The body split into the blocks a page is made of: headings, lists, tables, code, quotes,
/// rules and paragraphs. A small line pass, enough for the notes people write; inline marks
/// (bold, links) stay in the text for the inline renderer. Nothing it cannot read is lost: an
/// odd line is a paragraph.
public enum MarkdownBlocks {
    public enum Block: Equatable, Sendable {
        case heading(level: Int, text: String)
        /// Items in their nesting, numbered when the first one is.
        case list(items: [Item], ordered: Bool)
        /// A pipe table: every row as wide as the header.
        case table(header: [String], aligns: [Align], rows: [[String]])
        /// A fenced block, its lines as written.
        case code(language: String?, lines: [String])
        case quote([Block])
        case rule
        /// One or more lines; a single newline inside is a line break.
        case paragraph(String)
    }

    /// One list item: its words, how deep it sits, its task mark, the items under it, the
    /// source line it is on (counted from zero) and its number in an ordered list.
    public struct Item: Equatable, Sendable {
        public var text: String
        public var depth: Int
        public var task: Task?
        public var children: [Item]
        public var line: Int
        public var number: Int?

        public init(text: String, depth: Int = 0, task: Task? = nil, line: Int = 0, number: Int? = nil, children: [Item] = []) {
            self.text = text
            self.depth = depth
            self.task = task
            self.children = children
            self.line = line
            self.number = number
        }
    }

    public enum Task: Equatable, Sendable {
        case open, done
    }

    public enum Align: Equatable, Sendable {
        case left, center, right
    }

    public static func parse(_ source: String) -> [Block] {
        let lines = split(source).enumerated().map { index, raw in
            (line: index, text: raw.unicodeScalars.last == "\r" ? String(raw.unicodeScalars.dropLast()) : raw)
        }
        return blocks(lines)
    }

    /// The source with the task mark on `line` (counted from zero) flipped between `[ ]` and
    /// `[x]`, every other character as it was. A line with no task mark leaves it unchanged.
    public static func toggleTask(in source: String, line: Int) -> String {
        var lines = split(source)
        guard lines.indices.contains(line) else { return source }
        let chars = Array(lines[line])
        var i = 0
        // Quote marks and the indent before the list mark.
        while i < chars.count, chars[i] == " " || chars[i] == "\t" || chars[i] == ">" { i += 1 }
        guard let after = listMarkEnd(chars, at: i), after + 2 < chars.count,
              chars[after] == "[", chars[after + 2] == "]" else { return source }
        let box = chars[after + 1]
        guard box == " " || box == "x" || box == "X" else { return source }
        var flipped = chars
        flipped[after + 1] = box == " " ? "x" : " "
        lines[line] = String(flipped)
        return lines.joined(separator: "\n")
    }

    /// The source's lines, cut at each newline; a carriage return before one stays on its line,
    /// where a `Character` split would keep `\r\n` whole.
    private static func split(_ source: String) -> [String] {
        source.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
    }

    // MARK: blocks

    private typealias Line = (line: Int, text: String)

    private static func blocks(_ lines: [Line]) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var items: [(item: Item, indent: Int)] = []

        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        func flushList() {
            if !items.isEmpty { blocks.append(.list(items: nest(items), ordered: items[0].item.number != nil)) }
            items = []
        }
        func flush() { flushParagraph(); flushList() }

        // Each line's table cells, read once: a line is a header candidate and the divider
        // candidate of the line before.
        var read: [Int: [String]?] = [:]
        func cellsOf(_ at: Int) -> [String]? {
            if let known = read[at] { return known }
            let found = cells(lines[at].text.trimmingCharacters(in: .whitespaces))
            read[at] = found
            return found
        }

        var index = 0
        while index < lines.count {
            let raw = lines[index].text
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
                index += 1
                continue
            }
            if let (mark, count, language) = fence(line) {
                flush()
                var code: [String] = []
                index += 1
                while index < lines.count {
                    let inner = lines[index].text.trimmingCharacters(in: .whitespaces)
                    if inner.count >= count, inner.allSatisfy({ $0 == mark }) { break }
                    code.append(lines[index].text)
                    index += 1
                }
                blocks.append(.code(language: language, lines: code))
                index += 1
                continue
            }
            if line.hasPrefix(">") {
                flush()
                var inner: [Line] = []
                while index < lines.count {
                    let quoted = lines[index].text.trimmingCharacters(in: .whitespaces)
                    guard quoted.hasPrefix(">") else { break }
                    var rest = quoted.dropFirst()
                    if rest.first == " " { rest = rest.dropFirst() }
                    inner.append((lines[index].line, String(rest)))
                    index += 1
                }
                blocks.append(.quote(Self.blocks(inner)))
                continue
            }
            if let (level, text) = heading(line) {
                flush()
                blocks.append(.heading(level: level, text: text))
                index += 1
                continue
            }
            // A line of `=` or `-` under a single paragraph line makes that line a heading.
            if paragraph.count == 1, let level = setext(line) {
                let text = paragraph[0]
                paragraph = []
                blocks.append(.heading(level: level, text: text))
                index += 1
                continue
            }
            if index + 1 < lines.count, let header = cellsOf(index),
               let aligns = cellsOf(index + 1).flatMap(divider), aligns.count == header.count {
                flush()
                var rows: [[String]] = []
                index += 2
                while index < lines.count {
                    guard let found = cellsOf(index) else { break }
                    rows.append(Array((found + Array(repeating: "", count: max(0, header.count - found.count))).prefix(header.count)))
                    index += 1
                }
                blocks.append(.table(header: header, aligns: aligns, rows: rows))
                continue
            }
            if isRule(line) {
                flush()
                blocks.append(.rule)
                index += 1
                continue
            }
            if let item = listItem(raw, line: lines[index].line) {
                flushParagraph()
                // An ordered list and a bulleted one side by side are two lists.
                if let first = items.first, item.indent <= first.indent, (item.item.number != nil) != (first.item.number != nil) {
                    flushList()
                }
                items.append(item)
                index += 1
                continue
            }
            flushList()
            paragraph.append(line)
            index += 1
        }
        flush()
        return blocks
    }

    private static func heading(_ line: String) -> (Int, String)? {
        let hashes = line.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count), line.dropFirst(hashes.count).first == " " else { return nil }
        let text = line.dropFirst(hashes.count + 1).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (hashes.count, text)
    }

    /// An opening fence: its character, its length and the language after it.
    private static func fence(_ line: String) -> (Character, Int, String?)? {
        guard let mark = line.first, mark == "`" || mark == "~" else { return nil }
        let count = line.prefix { $0 == mark }.count
        guard count >= 3 else { return nil }
        let info = line.dropFirst(count).trimmingCharacters(in: .whitespaces)
        if mark == "`", info.contains("`") { return nil }
        return (mark, count, info.isEmpty ? nil : info)
    }

    /// The level a setext underline sets: 1 for `=`, 2 for `-` (two or more, so a lone `-`
    /// stays text), nothing else on the line.
    private static func setext(_ line: String) -> Int? {
        if line.allSatisfy({ $0 == "=" }) { return 1 }
        if line.count >= 2, line.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    /// Three or more of one of `-`, `*` or `_`, spaces allowed between, and nothing else.
    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { $0 != " " && $0 != "\t" }
        guard let first = marks.first, "-*_".contains(first), marks.count >= 3 else { return false }
        return marks.allSatisfy { $0 == first }
    }

    // MARK: lists

    /// Where the words start after a list mark and its space at `i`, if there is one.
    private static func listMarkEnd(_ chars: [Character], at i: Int) -> Int? {
        guard i < chars.count else { return nil }
        if chars[i] == "-" || chars[i] == "*" || chars[i] == "+" {
            return i + 1 < chars.count && chars[i + 1] == " " ? i + 2 : nil
        }
        var j = i
        while j < chars.count, chars[j].isASCII, chars[j].isNumber, j - i < 9 { j += 1 }
        guard j > i, j + 1 < chars.count, chars[j] == ".", chars[j + 1] == " " else { return nil }
        return j + 2
    }

    /// A list item and its indent in columns, a tab counting four.
    private static func listItem(_ raw: String, line: Int) -> (item: Item, indent: Int)? {
        let chars = Array(raw)
        var i = 0
        var indent = 0
        while i < chars.count, chars[i] == " " || chars[i] == "\t" {
            indent += chars[i] == "\t" ? 4 : 1
            i += 1
        }
        guard let after = listMarkEnd(chars, at: i) else { return nil }
        let number = "-*+".contains(chars[i]) ? nil : Int(String(chars[i..<(after - 2)]))
        var text = String(chars[after...]).trimmingCharacters(in: .whitespaces)
        var task: Task?
        for (mark, kind) in [("[ ]", Task.open), ("[x]", .done), ("[X]", .done)] where text == mark || text.hasPrefix(mark + " ") || text.hasPrefix(mark + "\t") {
            task = kind
            text = String(text.dropFirst(mark.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        // A mark with nothing after it is not an item: `-` alone reads as it was written.
        guard task != nil || !text.isEmpty else { return nil }
        return (Item(text: text, task: task, line: line, number: number), indent)
    }

    /// The items in reading order: each one, then the items under it.
    public static func flatten(_ items: [Item]) -> [Item] {
        items.flatMap { [$0] + flatten($0.children) }
    }

    /// Flat items into a tree: an item indented past the one before goes under it, one level
    /// deeper, however many spaces or tabs it took.
    private static func nest(_ flat: [(item: Item, indent: Int)]) -> [Item] {
        var roots: [Item] = []
        // The path from a root to the last item placed: where each sits, and its indent.
        var path: [(index: Int, indent: Int)] = []

        func insert(_ item: Item, at path: ArraySlice<(index: Int, indent: Int)>, into items: inout [Item]) -> Int {
            guard let head = path.first else {
                items.append(item)
                return items.count - 1
            }
            return insert(item, at: path.dropFirst(), into: &items[head.index].children)
        }

        for entry in flat {
            var item = entry.item
            let indent = entry.indent
            while let last = path.last, indent <= last.indent { path.removeLast() }
            item.depth = path.count
            let index = insert(item, at: path[...], into: &roots)
            path.append((index, indent))
        }
        return roots
    }

    // MARK: tables

    /// The cells of a table line, or nil for a line with no pipe outside code and wiki links.
    /// Code spans are read as links read them; the outer pipes are optional and `\|` is a pipe
    /// in the cell.
    private static func cells(_ line: String) -> [String]? {
        let chars = Array(line)
        let blank = BudLinks.blankingCode(chars)
        var separators: [Int] = []
        var i = 0
        while i < blank.count {
            let c = blank[i]
            if c == "\\" { i += 2; continue }
            // A closed wiki link keeps its pipe: `[[Note|label]]`.
            if c == "[", i + 1 < blank.count, blank[i + 1] == "[", let close = wikiEnd(blank, from: i + 2) {
                i = close
                continue
            }
            if c == "|" { separators.append(i) }
            i += 1
        }
        guard !separators.isEmpty else { return nil }
        var bounds = [-1] + separators + [chars.count]
        // An outer pipe opens or closes the row, not a cell.
        if separators.first == 0 { bounds.removeFirst() }
        if separators.last == chars.count - 1 { bounds.removeLast() }
        return zip(bounds, bounds.dropFirst()).map { lower, upper in
            String(chars[(lower + 1)..<upper]).replacingOccurrences(of: "\\|", with: "|").trimmingCharacters(in: .whitespaces)
        }
    }

    /// Just past the `]]` that closes a wiki link whose words start at `from`, if one does.
    private static func wikiEnd(_ chars: [Character], from: Int) -> Int? {
        var j = from
        while j + 1 < chars.count {
            if chars[j] == "[", chars[j + 1] == "[" { return nil }
            if chars[j] == "]", chars[j + 1] == "]" { return j + 2 }
            j += 1
        }
        return nil
    }

    /// The alignments a divider line's cells set, or nil when it is not one: cells of dashes
    /// with an optional colon at either end.
    private static func divider(_ cells: [String]) -> [Align]? {
        guard !cells.isEmpty else { return nil }
        var aligns: [Align] = []
        for cell in cells {
            let left = cell.hasPrefix(":"), right = cell.hasSuffix(":")
            let dashes = cell.drop { $0 == ":" }.reversed().drop { $0 == ":" }
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            aligns.append(left && right ? .center : right ? .right : .left)
        }
        return aligns
    }

    /// Inline marks read: bold, italics, code, links. Source the reader cannot parse comes back
    /// as it was written, never as nothing.
    public static func inline(_ text: String) -> AttributedString {
        #if canImport(Darwin)
        let parsed = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return parsed ?? AttributedString(text)
        #else
        return AttributedString(text)
        #endif
    }
}
