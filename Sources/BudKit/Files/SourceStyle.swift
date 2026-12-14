import Foundation

/// How the source editor draws one run of the body: the step of the type scale, bold or
/// italic, the ink, and the quiet fill behind code. The text views turn it into attributes;
/// what it is comes from `MarkdownHighlighter` alone, so it is decided here, where it can be
/// tested anywhere.
struct SourceLook: Hashable, Sendable {
    enum Ink: Hashable, Sendable {
        case text, text2, text3, amethyst, leaf
    }

    var role: TextRole = .body
    var bold = false
    var italic = false
    var ink: Ink = .text
    var codeFill = false

    init() {}

    /// The step of the type scale a heading's level draws in, the same as the read mode's.
    static func headingRole(level: Int) -> TextRole { level == 1 ? .title : .heading }

    /// The look `kind` gives text already drawn as `self`: marks go quiet, content is drawn as
    /// what it is. A span inside another adds to the outer one's look, so bold inside a heading
    /// keeps the heading's size.
    mutating func add(_ kind: MarkdownHighlighter.Kind, linksToBud: Bool) {
        switch kind {
        case .headingMark(let level):
            role = Self.headingRole(level: level)
            ink = .text3
        case .heading(let level):
            role = Self.headingRole(level: level)
        case .bold:
            bold = true
        case .italic:
            italic = true
        case .code, .codeBlock:
            role = .mono
            codeFill = true
        case .codeMark:
            role = .mono
            codeFill = true
            ink = .text3
        case .fenceMark:
            role = .mono
            ink = .text3
        case .quote, .tag, .tagMark:
            ink = .text2
        case .linkText, .url:
            ink = .amethyst
        case .wikiLink:
            ink = linksToBud ? .leaf : .text3
        case .boldMark, .italicMark, .quoteMark, .listMark, .taskMark, .tableMark, .linkMark, .linkTarget, .wikiMark:
            ink = .text3
        }
    }
}

/// What a wiki link's colour is read against: the tree and its titles, indexed once per change
/// of the tree rather than once per keystroke.
struct SourceLinks {
    let tree: Tree
    let index: TitleIndex

    init(_ tree: Tree) {
        self.tree = tree
        index = tree.titles
    }

    /// Whether what is inside `[[…]]` names a bud, the way the read mode resolves it.
    func resolve(_ inner: String) -> Bool {
        for run in BudLinks.runs("[[\(inner)]]") {
            if case .link(let link) = run { return tree.resolve(link.target, in: index) != nil }
        }
        return false
    }

    /// What a wiki link's colour depends on in the tree: every bud's title and place. When it
    /// changes, a bud was planted, renamed or moved, and the links are drawn again.
    static func key(_ tree: Tree) -> Int {
        var hasher = Hasher()
        for bud in tree.buds {
            hasher.combine(bud.id)
            hasher.combine(bud.text)
            hasher.combine(bud.parent)
        }
        return hasher.finalize()
    }
}

/// The body kept as lines with their spans, so an edit reads only the lines it touched and
/// draws only the lines whose look changed. A line hands the next only the fence open after
/// it; when that differs from what the next line was read with, the next line is read again,
/// and so on until the two agree.
struct SourcePass {
    struct Run: Hashable, Sendable {
        let range: Range<Int>
        let look: SourceLook
    }

    private(set) var lines: [MarkdownHighlighter.Line] = []
    /// Where each line starts, in UTF-16.
    private(set) var starts: [Int] = []

    /// The body read afresh; every line is to be drawn.
    mutating func reset(_ text: NSString) -> [Int] {
        lines = MarkdownHighlighter.lines(Self.units(text, 0..<text.length), entering: nil, final: true)
        restart(from: 0)
        return Array(lines.indices)
    }

    /// The lines to draw after `edited` (UTF-16, in the text after the edit) changed the length
    /// by `delta`: the lines it touched, and any later line a fence opened or closed restyled.
    mutating func edit(_ text: NSString, edited: NSRange, delta: Int) -> [Int] {
        let oldLength = text.length - delta
        let oldStart = edited.location
        let oldEnd = edited.location + edited.length - delta
        guard let total = starts.last.map({ $0 + lines[lines.count - 1].length }), total == oldLength,
              oldStart >= 0, oldEnd >= oldStart, oldEnd <= oldLength, edited.location + edited.length <= text.length
        else { return reset(text) }

        let first = line(at: oldStart)
        let last = line(at: oldEnd)
        let regionStart = starts[first]
        let regionEnd = starts[last] + lines[last].length + delta
        let fresh = MarkdownHighlighter.lines(
            Self.units(text, regionStart..<regionEnd), entering: first > 0 ? lines[first - 1].leaves : nil,
            final: last == lines.count - 1)
        lines.replaceSubrange(first...last, with: fresh)
        restart(from: first)
        var drawn = Array(first..<(first + fresh.count))

        var j = first + fresh.count
        var fence = fresh.last?.leaves
        while j < lines.count, lines[j].enters != fence {
            let old = lines[j]
            let again = MarkdownHighlighter.lines(
                Self.units(text, starts[j]..<(starts[j] + old.length)), entering: fence, final: j == lines.count - 1)
            guard again.count == 1 else { return reset(text) }
            if again[0].spans != old.spans { drawn.append(j) }
            lines[j] = again[0]
            fence = again[0].leaves
            j += 1
        }
        return drawn
    }

    /// The lines that hold any of `range`.
    func lines(covering range: NSRange) -> [Int] {
        guard !lines.isEmpty else { return [] }
        let total = starts[starts.count - 1] + lines[lines.count - 1].length
        let lower = min(max(0, range.location), total)
        let upper = min(max(lower, range.location + range.length), total)
        return Array(line(at: lower)...line(at: upper))
    }

    /// The runs that draw `drawn`, each line covered with no gap.
    func runs(_ drawn: [Int], in text: NSString, links: SourceLinks?) -> [Run] {
        var out: [Run] = []
        for i in drawn where lines.indices.contains(i) {
            let line = lines[i]
            let start = starts[i]
            guard line.length > 0 else { continue }
            var looks = Array(repeating: SourceLook(), count: line.length)
            for span in line.spans {
                var linked = false
                if span.kind == .wikiLink, let links {
                    linked = links.resolve(text.substring(with: NSRange(location: start + span.range.lowerBound, length: span.range.count)))
                }
                for k in span.range where k < looks.count { looks[k].add(span.kind, linksToBud: linked) }
            }
            var from = 0
            for k in 1...looks.count where k == looks.count || looks[k] != looks[from] {
                out.append(Run(range: (start + from)..<(start + k), look: looks[from]))
                from = k
            }
        }
        return out
    }

    /// The last line starting at or before `offset`.
    private func line(at offset: Int) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }

    private mutating func restart(from first: Int) {
        if starts.count > lines.count { starts.removeLast(starts.count - lines.count) }
        var at = first > 0 ? starts[first - 1] + lines[first - 1].length : 0
        for i in first..<lines.count {
            if i < starts.count { starts[i] = at } else { starts.append(at) }
            at += lines[i].length
        }
    }

    static func units(_ text: NSString, _ range: Range<Int>) -> [UInt16] {
        guard !range.isEmpty else { return [] }
        var out = [UInt16](repeating: 0, count: range.count)
        out.withUnsafeMutableBufferPointer { buffer in
            text.getCharacters(buffer.baseAddress!, range: NSRange(location: range.lowerBound, length: range.count))
        }
        return out
    }
}
