import Foundation

/// How the source editor draws one run of the body: the step of the type scale, bold or
/// italic, the ink, and the quiet fill behind code. The text views turn it into attributes;
/// what it is comes from `MarkdownHighlighter` alone, so it is decided here, where it can be
/// tested anywhere.
public struct SourceLook: Hashable, Sendable {
    public enum Ink: Hashable, Sendable {
        case text, text2, text3, amethyst, leaf
    }

    public var role: TextRole = .body
    public var bold = false
    public var italic = false
    public var ink: Ink = .text
    public var codeFill = false

    public init() {}

    /// The step of the type scale a heading's level draws in, the same as the read mode's.
    public static func headingRole(level: Int) -> TextRole { level == 1 ? .title : .heading }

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
        case .boldMark, .italicMark, .quoteMark, .listMark, .taskMark, .linkMark, .linkTarget, .wikiMark:
            ink = .text3
        }
    }
}

/// The part of the body to draw again after an edit, and how to draw it.
public struct SourcePass {
    public struct Run: Hashable, Sendable {
        public let range: Range<Int>
        public let look: SourceLook
    }

    /// How many fence lines the body had the last time it was drawn. A fence opened or closed
    /// changes every line after it, so then the whole body is drawn again; nil before the first.
    private(set) var fences: Int?

    public init() {}

    /// The runs for the lines an edit touched, covering them with no gap: the whole lines
    /// around `edited` (UTF-16, in the text after the edit), or the whole body when a fence
    /// came or went or the edited lines hold one. `tree` tells a wiki link to a bud from one to
    /// none.
    public mutating func restyle(_ text: NSString, edited: NSRange, tree: Tree?) -> (range: Range<Int>, runs: [Run]) {
        let spans = MarkdownHighlighter.spans(in: text as String)
        let fenceLines = spans.filter { $0.kind == .fenceMark }
        var range = Self.lines(around: edited, in: text)
        let fenceTouched = fenceLines.contains { $0.range.overlaps(range) }
        if fences != fenceLines.count || fenceTouched { range = 0..<text.length }
        fences = fenceLines.count
        return (range, Self.runs(in: range, spans: spans, text: text, tree: tree))
    }

    /// The runs for the whole body, after a change outside the text such as a bud planted.
    public mutating func restyleAll(_ text: NSString, tree: Tree?) -> (range: Range<Int>, runs: [Run]) {
        fences = nil
        return restyle(text, edited: NSRange(location: 0, length: text.length), tree: tree)
    }

    /// The whole lines `edited` touches, newline included.
    static func lines(around edited: NSRange, in text: NSString) -> Range<Int> {
        let length = text.length
        let location = min(max(0, edited.location), length)
        let clamped = NSRange(location: location, length: min(edited.length, length - location))
        let lines = text.lineRange(for: clamped)
        return lines.location..<(lines.location + lines.length)
    }

    /// Every unit of `range` with its look, joined into runs.
    static func runs(in range: Range<Int>, spans: [MarkdownHighlighter.Span], text: NSString, tree: Tree?) -> [Run] {
        guard !range.isEmpty else { return [] }
        var looks = Array(repeating: SourceLook(), count: range.count)
        var index: TitleIndex?
        for span in spans where span.range.overlaps(range) {
            var linked = false
            if span.kind == .wikiLink, let tree {
                if index == nil { index = TitleIndex(tree) }
                linked = Self.linksToBud(text.substring(with: NSRange(location: span.range.lowerBound, length: span.range.count)), tree: tree, index: index!)
            }
            let lower = max(span.range.lowerBound, range.lowerBound) - range.lowerBound
            let upper = min(span.range.upperBound, range.upperBound) - range.lowerBound
            for i in lower..<upper { looks[i].add(span.kind, linksToBud: linked) }
        }
        var out: [Run] = []
        var start = 0
        for i in 1...looks.count where i == looks.count || looks[i] != looks[start] {
            out.append(Run(range: (range.lowerBound + start)..<(range.lowerBound + i), look: looks[start]))
            start = i
        }
        return out
    }

    /// What a wiki link's colour depends on in the tree: every bud's title and place. When it
    /// changes, a bud was planted, renamed or moved, and the links are drawn again.
    public static func linkKey(_ tree: Tree) -> Int {
        var hasher = Hasher()
        for bud in tree.buds {
            hasher.combine(bud.id)
            hasher.combine(bud.text)
            hasher.combine(bud.parent)
        }
        return hasher.finalize()
    }

    /// Whether what is inside `[[…]]` names a bud, the way the read mode resolves it.
    static func linksToBud(_ inner: String, tree: Tree, index: TitleIndex) -> Bool {
        for run in BudLinks.runs("[[\(inner)]]") {
            if case .link(let link) = run { return tree.resolve(link.target, in: index) != nil }
        }
        return false
    }
}
