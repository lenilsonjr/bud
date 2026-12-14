import XCTest
@testable import BudKit

final class MarkdownHighlighterTests: XCTestCase {
    typealias Kind = MarkdownHighlighter.Kind

    private func pieces(_ text: String) -> [(Kind, String)] {
        let ns = text as NSString
        return MarkdownHighlighter.spans(in: text).map {
            ($0.kind, ns.substring(with: NSRange(location: $0.range.lowerBound, length: $0.range.count)))
        }
    }

    private func texts(_ kind: Kind, in text: String) -> [String] {
        pieces(text).filter { $0.0 == kind }.map(\.1)
    }

    func testHeadingsByLevelKeepTheirMarksApart() {
        let text = "# One\n## Two\n###### Six\n####### seven\n#nospace"
        XCTAssertEqual(texts(.headingMark(level: 1), in: text), ["# "])
        XCTAssertEqual(texts(.heading(level: 1), in: text), ["One"])
        XCTAssertEqual(texts(.headingMark(level: 2), in: text), ["## "])
        XCTAssertEqual(texts(.heading(level: 2), in: text), ["Two"])
        XCTAssertEqual(texts(.heading(level: 6), in: text), ["Six"])
        XCTAssertFalse(pieces(text).contains { $0.1.contains("seven") }, "Seven # is not a heading")
        XCTAssertEqual(texts(.tag, in: text), ["nospace"], "A # with no space is a tag")
    }

    func testBoldAndItalicWithBothMarks() {
        let text = "**strong** and __also__, *soft* and _gentle_ but snake_case_name and a lone ** stay"
        XCTAssertEqual(texts(.bold, in: text), ["strong", "also"])
        XCTAssertEqual(texts(.boldMark, in: text), ["**", "**", "__", "__"])
        XCTAssertEqual(texts(.italic, in: text), ["soft", "gentle"])
        XCTAssertEqual(texts(.italicMark, in: text), ["*", "*", "_", "_"])
        XCTAssertEqual(texts(.italic, in: "***both***"), ["both"])
        XCTAssertEqual(texts(.bold, in: "***both***"), ["*both*"])
        XCTAssertTrue(texts(.bold, in: "** spaced **").isEmpty, "Bold does not open on a space")
    }

    func testInlineCodeHidesWhatIsInside() {
        let text = "run `make **all**` then ``a ` b``"
        XCTAssertEqual(texts(.code, in: text), ["make **all**", "a ` b"])
        XCTAssertEqual(texts(.codeMark, in: text), ["`", "`", "``", "``"])
        XCTAssertTrue(texts(.bold, in: text).isEmpty)
    }

    func testFencedBlocksSpanLinesAndAreNotRead() {
        let text = "before\n```swift\nlet a = **b**\n# not a heading\n```\nafter **bold**"
        XCTAssertEqual(texts(.fenceMark, in: text), ["```swift", "```"])
        XCTAssertEqual(texts(.codeBlock, in: text), ["let a = **b**", "# not a heading"])
        XCTAssertEqual(texts(.bold, in: text), ["bold"])
        XCTAssertTrue(pieces(text).allSatisfy { if case .heading = $0.0 { false } else { true } })
        XCTAssertEqual(texts(.codeBlock, in: "~~~\nopen to the end"), ["open to the end"], "An unclosed fence runs to the end")
    }

    func testQuotesListsAndTasks() {
        let text = "> quoted words\n- one\n* two\n+ three\n12. twelve\n3) three\n- [ ] open\n- [x] done\n-dash"
        XCTAssertEqual(texts(.quoteMark, in: text), ["> "])
        XCTAssertEqual(texts(.quote, in: text), ["quoted words"])
        XCTAssertEqual(texts(.listMark, in: text), ["- ", "* ", "+ ", "12. ", "3) ", "- ", "- "])
        XCTAssertEqual(texts(.taskMark(done: false), in: text), ["[ ]"])
        XCTAssertEqual(texts(.taskMark(done: true), in: text), ["[x]"])
    }

    func testTaskMarksAreMarksLikeListMarks() {
        XCTAssertTrue(Kind.taskMark(done: false).isMark)
        XCTAssertTrue(Kind.taskMark(done: true).isMark)
        XCTAssertEqual(texts(.taskMark(done: true), in: "* [X] printed"), ["[X]"])
    }

    func testTablePipesAndDividersAreMarks() {
        let text = "| Month | **Theme** |\n|:---|---:|\n| May | `a|b` [[Pick a name|name]] a\\|b |\n--- | ---\nno | pipes at the start\n---"
        XCTAssertTrue(Kind.tableMark.isMark)
        XCTAssertEqual(texts(.tableMark, in: text), ["|", "|", "|", "|:---|---:|", "|", "|", "|", "--- | ---"])
        XCTAssertEqual(texts(.bold, in: text), ["Theme"], "Cells keep their inline marks")
        XCTAssertEqual(texts(.wikiLink, in: text), ["Pick a name|name"])
        XCTAssertTrue(texts(.tableMark, in: "---\n- a | b").isEmpty, "A rule and a list line are no table")
        XCTAssertTrue(texts(.tableMark, in: "- | -").isEmpty, "A list line of short dashes keeps its colours")
        XCTAssertEqual(texts(.listMark, in: "- | -"), ["- "])
        XCTAssertEqual(texts(.tableMark, in: "| - | - |"), ["|", "|", "|"], "Short dashes after a pipe are cells, not a divider")
        XCTAssertEqual(texts(.tableMark, in: "|:-:|---|"), ["|:-:|---|"])
        XCTAssertEqual(texts(.tableMark, in: "| `a|b` | [[x|y]] | c \\| d |"), ["|", "|", "|", "|"])
    }

    func testLinksURLsWikiLinksAndTags() {
        let text = "see [the club](https://example.org/club), https://example.org/issues. and [[Pick a name|the name]] #brand #2024 #q4-plans"
        XCTAssertEqual(texts(.linkMark, in: text), ["[", "](", ")"])
        XCTAssertEqual(texts(.linkText, in: text), ["the club"])
        XCTAssertEqual(texts(.linkTarget, in: text), ["https://example.org/club"])
        XCTAssertEqual(texts(.url, in: text), ["https://example.org/issues"], "The full stop is not part of it")
        XCTAssertEqual(texts(.wikiMark, in: text), ["[[", "]]"])
        XCTAssertEqual(texts(.wikiLink, in: text), ["Pick a name|the name"])
        XCTAssertEqual(texts(.tagMark, in: text), ["#", "#"])
        XCTAssertEqual(texts(.tag, in: text), ["brand", "q4-plans"], "A tag of digits alone is not one")
        XCTAssertTrue(texts(.tag, in: "https://example.org/#top").isEmpty, "A fragment in an address is no tag")
        XCTAssertTrue(texts(.wikiLink, in: "[[]] and [[open").isEmpty)
    }

    func testReasonableNesting() {
        let heading = "## A **bold** idea with [[Q4 roadmap]]"
        XCTAssertEqual(texts(.heading(level: 2), in: heading), ["A **bold** idea with [[Q4 roadmap]]"])
        XCTAssertEqual(texts(.bold, in: heading), ["bold"])
        XCTAssertEqual(texts(.wikiLink, in: heading), ["Q4 roadmap"])
        let bullet = "- read [the issue](https://example.org) *today*"
        XCTAssertEqual(texts(.listMark, in: bullet), ["- "])
        XCTAssertEqual(texts(.linkText, in: bullet), ["the issue"])
        XCTAssertEqual(texts(.italic, in: bullet), ["today"])
        XCTAssertEqual(texts(.bold, in: "**see [[Pick a name]] now**"), ["see [[Pick a name]] now"])
        XCTAssertEqual(texts(.wikiLink, in: "**see [[Pick a name]] now**"), ["Pick a name"])
        XCTAssertEqual(texts(.bold, in: "[**big** news](https://example.org)"), ["big"])
        XCTAssertEqual(texts(.bold, in: "> a **quoted** tip"), ["quoted"])
    }

    func testLineBoundSpansStopAtTheLine() {
        let text = "# Head\nbody **open\nclose** *a\nb* [x\n](y) [[a\nb]] `c\nd`\r\n> q\r\nnext"
        let spans = MarkdownHighlighter.spans(in: text)
        let ns = text as NSString
        for span in spans {
            let piece = ns.substring(with: NSRange(location: span.range.lowerBound, length: span.range.count))
            XCTAssertFalse(piece.contains("\n") || piece.contains("\r"), "\(span.kind) crosses a line: \(piece.debugDescription)")
        }
        XCTAssertEqual(texts(.heading(level: 1), in: text), ["Head"])
        XCTAssertEqual(texts(.quote, in: text), ["q"])
        XCTAssertTrue(texts(.bold, in: text).isEmpty)
        XCTAssertTrue(texts(.italic, in: text).isEmpty)
    }

    func testOffsetsAreUTF16AndInDocumentOrder() {
        let text = "🌱 **brote** é [[Muda]]"
        let ns = text as NSString
        let spans = MarkdownHighlighter.spans(in: text)
        let bold = try? XCTUnwrap(spans.first { $0.kind == .bold })
        XCTAssertEqual(bold?.range, 5..<10, "The emoji counts as two units")
        XCTAssertEqual(texts(.wikiLink, in: text), ["Muda"])
        XCTAssertEqual(spans.map(\.range.lowerBound), spans.map(\.range.lowerBound).sorted())
        XCTAssertTrue(spans.allSatisfy { $0.range.upperBound <= ns.length })
        XCTAssertTrue(MarkdownHighlighter.spans(in: "").isEmpty)
        XCTAssertTrue(MarkdownHighlighter.spans(in: "plain words only\n\n").isEmpty)
    }

    func testMarksAreMarks() {
        XCTAssertTrue(Kind.headingMark(level: 1).isMark)
        XCTAssertTrue(Kind.linkTarget.isMark)
        XCTAssertFalse(Kind.heading(level: 1).isMark)
        XCTAssertFalse(Kind.wikiLink.isMark)
    }

    /// A long body stays quick to scan: the editor runs this pass on every keystroke.
    func testALongBodyScansQuickly() {
        let lines = (0..<2_000).map { n -> String in
            switch n % 8 {
            case 0: return "## Issue \(n) of the **newsletter**"
            case 1: return "- [ ] Draft the story for [[Pick a name]] #brand"
            case 2: return "A paragraph with *soft* words, `code`, and [the club](https://example.org/\(n))."
            case 3: return "> A reader wrote in about https://example.org/letters/\(n)"
            case 4: return "1. Check the domain is free and __send__ it"
            case 5: return "```"
            case 6: return "let issue = \(n)"
            default: return "```"
            }
        }
        let body = lines.joined(separator: "\n")
        var spans: [MarkdownHighlighter.Span] = []
        let clock = ContinuousClock()
        let took = clock.measure { spans = MarkdownHighlighter.spans(in: body) }
        print("Highlighting \(lines.count) lines (\((body as NSString).length) UTF-16 units) took \(took)")
        XCTAssertGreaterThan(spans.count, 5_000)
        XCTAssertLessThan(took, .seconds(1), "The pass must stay linear")
    }
}
