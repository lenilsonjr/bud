import Foundation

/// What the source editor styles, found in one pass over the Markdown: each construct as its
/// marks and its content, so the editor can draw the marks quietly and the content as what it
/// is. A scanner, not a parser; nothing is hidden or rewritten, and text it cannot read stays
/// plain. Offsets are UTF-16, the way the text views count.
///
/// Headings, quotes, list, task and table marks hold to their line, and so do the inline marks: bold,
/// italic, code, links, URLs and tags never run on past the end of a line. Fenced code blocks
/// are the one construct that spans lines; nothing inside them is read.
public enum MarkdownHighlighter {
    public enum Kind: Hashable, Sendable {
        /// The `#…` and the space after them, and the words of the heading.
        case headingMark(level: Int), heading(level: Int)
        /// `**` or `__`, and the words between.
        case boldMark, bold
        /// `*` or `_`, and the words between.
        case italicMark, italic
        /// The backticks of an inline code span, and the code.
        case codeMark, code
        /// A whole ``` or ~~~ fence line, and each line inside the fence.
        case fenceMark, codeBlock
        /// The `>` and the space after it, and the quoted words.
        case quoteMark, quote
        /// `-`, `*`, `+`, `1.` or `1)` and the space after it.
        case listMark
        /// The `[ ]` or `[x]` after a list mark.
        case taskMark(done: Bool)
        /// A pipe of a table line, or a whole divider line of dashes, colons and pipes.
        case tableMark
        /// The brackets and parentheses of `[text](url)`, the text, and the url.
        case linkMark, linkText, linkTarget
        /// A web address written as it is.
        case url
        /// The `[[` and `]]` of a wiki link, and what is between them.
        case wikiMark, wikiLink
        /// The `#` of a tag, and its name.
        case tagMark, tag

        /// Whether this is syntax rather than the words it marks.
        public var isMark: Bool {
            switch self {
            case .headingMark, .boldMark, .italicMark, .codeMark, .fenceMark, .quoteMark, .listMark,
                 .taskMark, .tableMark, .linkMark, .linkTarget, .wikiMark, .tagMark:
                return true
            case .heading, .bold, .italic, .code, .codeBlock, .quote, .linkText, .url, .wikiLink, .tag:
                return false
            }
        }
    }

    public struct Span: Hashable, Sendable {
        public let range: Range<Int>
        public let kind: Kind

        public init(range: Range<Int>, kind: Kind) {
            self.range = range
            self.kind = kind
        }
    }

    /// An open code fence: its character and how many of them opened it.
    public struct Fence: Hashable, Sendable {
        let mark: UInt16
        let count: Int
    }

    /// One line read by itself: its length with the newline, its spans counted from the line's
    /// start, and the fence open as it starts and as it ends, which is all a line carries over
    /// to the next.
    public struct Line: Hashable, Sendable {
        public let length: Int
        public let spans: [Span]
        public let enters: Fence?
        public let leaves: Fence?
    }

    /// Every span in the text, in document order; a span that holds others comes before them.
    public static func spans(in text: String) -> [Span] {
        var offset = 0
        var out: [Span] = []
        for line in lines(Array(text.utf16), entering: nil, final: true) {
            out += line.spans.map { Span(range: ($0.range.lowerBound + offset)..<($0.range.upperBound + offset), kind: $0.kind) }
            offset += line.length
        }
        return out
    }

    /// The lines of `units`, each cut after its newline, read with `fence` open before the first.
    /// The last line of a body has no newline, so `final` adds the empty line after a closing
    /// newline, or for no text at all.
    public static func lines(_ units: [UInt16], entering fence: Fence?, final: Bool) -> [Line] {
        var scanner = Scanner(units)
        scanner.fence = fence
        var out: [Line] = []
        var start = 0
        while start < units.count || (final && start == units.count && (units.isEmpty || units[start - 1] == .newline)) {
            var end = start
            while end < units.count, units[end] != .newline { end += 1 }
            // A carriage return before the newline is not part of the line's text.
            let textEnd = end > start && units[end - 1] == .ret ? end - 1 : end
            let enters = scanner.fence
            scanner.found.removeAll(keepingCapacity: true)
            scanner.line(start, textEnd)
            let spans = scanner.found.map { Span(range: ($0.range.lowerBound - start)..<($0.range.upperBound - start), kind: $0.kind) }
                .sorted { a, b in
                    a.range.lowerBound != b.range.lowerBound ? a.range.lowerBound < b.range.lowerBound : a.range.upperBound > b.range.upperBound
                }
            let next = end < units.count ? end + 1 : end
            out.append(Line(length: next - start, spans: spans, enters: enters, leaves: scanner.fence))
            if end >= units.count { break }
            start = next
        }
        return out
    }
}

// MARK: scanner

private extension UInt16 {
    static let newline = UInt16(UInt8(ascii: "\n"))
    static let ret = UInt16(UInt8(ascii: "\r"))
    static let space = UInt16(UInt8(ascii: " "))
    static let tab = UInt16(UInt8(ascii: "\t"))
    static let hash = UInt16(UInt8(ascii: "#"))
    static let star = UInt16(UInt8(ascii: "*"))
    static let under = UInt16(UInt8(ascii: "_"))
    static let tick = UInt16(UInt8(ascii: "`"))
    static let tilde = UInt16(UInt8(ascii: "~"))
    static let gt = UInt16(UInt8(ascii: ">"))
    static let dash = UInt16(UInt8(ascii: "-"))
    static let plus = UInt16(UInt8(ascii: "+"))
    static let dot = UInt16(UInt8(ascii: "."))
    static let close = UInt16(UInt8(ascii: ")"))
    static let open = UInt16(UInt8(ascii: "("))
    static let lbracket = UInt16(UInt8(ascii: "["))
    static let rbracket = UInt16(UInt8(ascii: "]"))
    static let pipe = UInt16(UInt8(ascii: "|"))
    static let bang = UInt16(UInt8(ascii: "!"))
    static let backslash = UInt16(UInt8(ascii: "\\"))
    static let slash = UInt16(UInt8(ascii: "/"))
    static let colon = UInt16(UInt8(ascii: ":"))
    static let h = UInt16(UInt8(ascii: "h"))
    static let t = UInt16(UInt8(ascii: "t"))
    static let p = UInt16(UInt8(ascii: "p"))
    static let s = UInt16(UInt8(ascii: "s"))

    /// Punctuation that ends a sentence rather than an address.
    var endsSentence: Bool {
        switch self {
        case 46, 44, 59, 58, 33, 63, 39, 34, 41, 93, 42, 95: return true // . , ; : ! ? ' " ) ] * _
        default: return false
        }
    }

    var isBlank: Bool { self == .space || self == .tab }
    var isDigit: Bool { self >= 48 && self <= 57 }
    var isASCIILetter: Bool { (self >= 65 && self <= 90) || (self >= 97 && self <= 122) }
    /// A letter or a digit, for the word boundaries `_` and URLs need. Any unit past ASCII
    /// counts as a word character, so `_` inside a non-English word stays a letter too.
    var isWord: Bool { isDigit || isASCIILetter || self > 127 }
    var isASCIIPunctuation: Bool {
        (self >= 33 && self <= 47) || (self >= 58 && self <= 64) || (self >= 91 && self <= 96) || (self >= 123 && self <= 126)
    }
}

private struct Scanner {
    let u: [UInt16]
    var found: [MarkdownHighlighter.Span] = []
    /// The open fence.
    var fence: MarkdownHighlighter.Fence?

    init(_ units: [UInt16]) { u = units }

    mutating func add(_ lower: Int, _ upper: Int, _ kind: MarkdownHighlighter.Kind) {
        guard upper > lower else { return }
        found.append(.init(range: lower..<upper, kind: kind))
    }

    // MARK: lines

    mutating func line(_ start: Int, _ end: Int) {
        var i = start
        var indent = 0
        while i < end, u[i] == .space, indent < 4 { i += 1; indent += 1 }

        if let (char, count) = fenceRun(at: i, end) {
            if let open = fence {
                if char == open.mark, count >= open.count, onlyBlanks(i + count, end) {
                    add(i, end, .fenceMark)
                    fence = nil
                    return
                }
            } else if indent < 4, char == .tilde || !contains(.tick, i + count, end) {
                add(i, end, .fenceMark)
                fence = .init(mark: char, count: count)
                return
            }
        }
        if fence != nil {
            add(start, end, .codeBlock)
            return
        }
        guard indent < 4 else { return }

        // Quotes, each `>` with the space after it.
        var quoted = false
        let quoteStart = i
        while i < end, u[i] == .gt {
            i += 1
            if i < end, u[i] == .space { i += 1 }
            while i < end, u[i] == .space { i += 1 }
            quoted = true
        }
        if quoted {
            add(quoteStart, i, .quoteMark)
            add(i, end, .quote)
        }

        // A table: a divider line is all mark; a line that starts with a pipe has its pipes as
        // marks and its cells read as any line's words.
        if isDivider(i, end) {
            add(i, end, .tableMark)
            return
        }
        if i < end, u[i] == .pipe {
            inline(i, end)
            pipes(i, end)
            return
        }

        // A heading: one to six #, then a space or the end of the line.
        var hashes = 0
        while i + hashes < end, u[i + hashes] == .hash { hashes += 1 }
        if (1...6).contains(hashes), i + hashes == end || u[i + hashes].isBlank {
            var after = i + hashes
            while after < end, u[after].isBlank { after += 1 }
            add(i, after, .headingMark(level: hashes))
            add(after, end, .heading(level: hashes))
            inline(after, end)
            return
        }

        // A list mark, then perhaps a task mark.
        while i < end, u[i].isBlank { i += 1 }
        if let after = listMark(at: i, end) {
            add(i, after, .listMark)
            i = after
            if i + 2 < end, u[i] == .lbracket, u[i + 2] == .rbracket, i + 3 == end || u[i + 3].isBlank {
                let box = u[i + 1]
                if box == .space || box == UInt16(UInt8(ascii: "x")) || box == UInt16(UInt8(ascii: "X")) {
                    add(i, i + 3, .taskMark(done: box != .space))
                    i += 3
                }
            }
        }
        inline(i, end)
    }

    /// Whether `from..<end` is a table's divider: cells between pipes, each of dashes with an
    /// optional colon at either end, at least one pipe, and at least one cell of three dashes
    /// or more, so a list line such as `- | -` keeps its colours.
    func isDivider(_ from: Int, _ end: Int) -> Bool {
        var pipes = 0, cells = 0, long = false
        var cellStart = from
        var i = from
        while i <= end {
            if i < end, u[i] != .pipe { i += 1; continue }
            // One cell, from the last pipe (or the start) to here.
            var a = cellStart, b = i
            cellStart = i + 1
            while a < b, u[a].isBlank { a += 1 }
            while b > a, u[b - 1].isBlank { b -= 1 }
            if a < b {
                if u[a] == .colon { a += 1 }
                if b > a, u[b - 1] == .colon { b -= 1 }
                guard b > a else { return false }
                var k = a
                while k < b { if u[k] != .dash { return false }; k += 1 }
                if b - a >= 3 { long = true }
                cells += 1
            }
            if i < end { pipes += 1 }
            i += 1
        }
        return pipes > 0 && cells > 0 && long
    }

    /// The pipes between `from` and `end` that split cells: not escaped, and not inside code
    /// or a wiki link already found on the line. The spans arrive in order, so the line's own
    /// are the last ones.
    mutating func pipes(_ from: Int, _ end: Int) {
        var inside: [Range<Int>] = []
        for span in found.reversed() {
            if span.range.lowerBound < from { break }
            switch span.kind {
            case .code, .wikiLink, .linkTarget: inside.append(span.range)
            default: break
            }
        }
        inside.sort { $0.lowerBound < $1.lowerBound }
        var next = 0
        var i = from
        while i < end {
            if u[i] == .backslash { i += 2; continue }
            while next < inside.count, inside[next].upperBound <= i { next += 1 }
            if u[i] == .pipe, next == inside.count || !inside[next].contains(i) { add(i, i + 1, .tableMark) }
            i += 1
        }
    }

    func fenceRun(at i: Int, _ end: Int) -> (UInt16, Int)? {
        guard i < end, u[i] == .tick || u[i] == .tilde else { return nil }
        var n = 0
        while i + n < end, u[i + n] == u[i] { n += 1 }
        return n >= 3 ? (u[i], n) : nil
    }

    func onlyBlanks(_ from: Int, _ end: Int) -> Bool {
        var i = from
        while i < end { if !u[i].isBlank { return false }; i += 1 }
        return true
    }

    func contains(_ unit: UInt16, _ from: Int, _ end: Int) -> Bool {
        var i = from
        while i < end { if u[i] == unit { return true }; i += 1 }
        return false
    }

    /// Where the text after a list mark and its space starts, if a list mark is at `i`.
    func listMark(at i: Int, _ end: Int) -> Int? {
        guard i < end else { return nil }
        if u[i] == .dash || u[i] == .star || u[i] == .plus {
            return i + 1 < end && u[i + 1].isBlank ? i + 2 : nil
        }
        var j = i
        while j < end, u[j].isDigit, j - i < 9 { j += 1 }
        guard j > i, j + 1 < end, u[j] == .dot || u[j] == .close, u[j + 1].isBlank else { return nil }
        return j + 2
    }

    // MARK: inline

    /// Inline marks between `from` and `end`, which never cross a line.
    mutating func inline(_ from: Int, _ end: Int) {
        var i = from
        while i < end {
            let c = u[i]
            if c == .backslash, i + 1 < end, u[i + 1].isASCIIPunctuation {
                i += 2
                continue
            }
            if c == .tick, let next = codeSpan(at: i, end) { i = next; continue }
            if c == .lbracket, i + 1 < end, u[i + 1] == .lbracket, let next = wikiLink(at: i, end) { i = next; continue }
            if c == .lbracket || (c == .bang && i + 1 < end && u[i + 1] == .lbracket), let next = mdLink(at: i, end) { i = next; continue }
            if c == .h, let next = bareURL(at: i, end) { i = next; continue }
            if c == .hash, let next = tag(at: i, end) { i = next; continue }
            if c == .star || c == .under, let next = emphasis(at: i, end) { i = next; continue }
            i += 1
        }
    }

    mutating func codeSpan(at i: Int, _ end: Int) -> Int? {
        guard let close = codeEnd(at: i, end) else { return nil }
        var n = 0
        while u[i + n] == .tick { n += 1 }
        add(i, i + n, .codeMark)
        add(i + n, close - n, .code)
        add(close - n, close, .codeMark)
        return close
    }

    mutating func wikiLink(at i: Int, _ end: Int) -> Int? {
        var j = i + 2
        while j + 1 < end {
            if u[j] == .lbracket, u[j + 1] == .lbracket { return nil }
            if u[j] == .rbracket, u[j + 1] == .rbracket {
                guard j > i + 2 else { return nil }
                add(i, i + 2, .wikiMark)
                add(i + 2, j, .wikiLink)
                add(j, j + 2, .wikiMark)
                return j + 2
            }
            j += 1
        }
        return nil
    }

    mutating func mdLink(at i: Int, _ end: Int) -> Int? {
        let textStart = u[i] == .bang ? i + 2 : i + 1
        var j = textStart
        while j < end, u[j] != .rbracket {
            if u[j] == .lbracket { return nil }
            j += 1
        }
        guard j + 1 < end, u[j + 1] == .open else { return nil }
        let urlStart = j + 2
        var k = urlStart
        while k < end, u[k] != .close {
            if u[k].isBlank { return nil }
            k += 1
        }
        guard k < end, k > urlStart else { return nil }
        add(i, textStart, .linkMark)
        add(textStart, j, .linkText)
        // Bold or code in the words of a link still read as themselves.
        inline(textStart, j)
        add(j, urlStart, .linkMark)
        add(urlStart, k, .linkTarget)
        add(k, k + 1, .linkMark)
        return k + 1
    }

    mutating func bareURL(at i: Int, _ end: Int) -> Int? {
        guard i == 0 || !u[i - 1].isWord else { return nil }
        guard i + 7 <= end, u[i] == .h, u[i + 1] == .t, u[i + 2] == .t, u[i + 3] == .p else { return nil }
        var j = i + 4
        if u[j] == .s { j += 1 }
        guard j + 3 <= end, u[j] == .colon, u[j + 1] == .slash, u[j + 2] == .slash else { return nil }
        let hostStart = j + 3
        var k = hostStart
        while k < end, !u[k].isBlank { k += 1 }
        // Punctuation that ends a sentence is not part of the address.
        while k > hostStart, u[k - 1].endsSentence { k -= 1 }
        guard k > hostStart else { return nil }
        add(i, k, .url)
        return k
    }

    mutating func tag(at i: Int, _ end: Int) -> Int? {
        guard i == 0 || u[i - 1].isBlank || u[i - 1] == .open || u[i - 1] == .newline else { return nil }
        var j = i + 1
        var named = false
        while j < end, u[j].isWord || u[j] == .under || u[j] == .dash || u[j] == .slash {
            if !u[j].isDigit { named = true }
            j += 1
        }
        guard named else { return nil }
        add(i, i + 1, .tagMark)
        add(i + 1, j, .tag)
        return j
    }

    /// `**` / `__` for bold, `*` / `_` for italic. The words must not start or end on a space,
    /// and `_` must stand outside a word, so snake_case stays text.
    mutating func emphasis(at i: Int, _ end: Int) -> Int? {
        let c = u[i]
        var run = 0
        while i + run < end, u[i + run] == c { run += 1 }
        let width = run >= 2 ? 2 : 1
        let open = i + width
        guard open < end, !u[open].isBlank else { return nil }
        if c == .under, i > 0, u[i - 1].isWord { return nil }
        var j = open
        while j < end {
            let unit = u[j]
            if unit == .backslash { j += 2; continue }
            if unit == .tick, let skip = codeEnd(at: j, end) { j = skip; continue }
            if unit == c {
                var m = 0
                while j + m < end, u[j + m] == c { m += 1 }
                // A run of three closes both a bold and an italic: ***both***.
                let closes = m == width || m == 3
                if closes, j > open, !u[j - 1].isBlank, c != .under || j + m >= end || !u[j + m].isWord {
                    let closeStart = j + m - width
                    let mark: MarkdownHighlighter.Kind = width == 2 ? .boldMark : .italicMark
                    add(i, open, mark)
                    add(open, closeStart, width == 2 ? .bold : .italic)
                    add(closeStart, closeStart + width, mark)
                    inline(open, closeStart)
                    return closeStart + width
                }
                j += m
                continue
            }
            j += 1
        }
        return nil
    }

    /// Where an inline code span at `i` ends, so emphasis does not close inside code.
    func codeEnd(at i: Int, _ end: Int) -> Int? {
        var n = 0
        while i + n < end, u[i + n] == .tick { n += 1 }
        var j = i + n
        while j < end {
            if u[j] == .tick {
                var m = 0
                while j + m < end, u[j + m] == .tick { m += 1 }
                if m == n { return j + m }
                j += m
            } else {
                j += 1
            }
        }
        return nil
    }
}
