import XCTest
@testable import BudKit

final class SourceStyleTests: XCTestCase {
    /// The look of the first unit of `piece` in `text`, drawn whole.
    private func look(of piece: String, in text: String, tree: Tree? = nil) throws -> SourceLook {
        let ns = text as NSString
        var pass = SourcePass()
        let drawn = pass.restyleAll(ns, tree: tree)
        let at = ns.range(of: piece).location
        XCTAssertNotEqual(at, NSNotFound, "\(piece) is not in the text")
        return try XCTUnwrap(drawn.runs.first { $0.range.contains(at) }).look
    }

    func testMarksGoQuietAndContentIsDrawnAsWhatItIs() throws {
        let text = "# Launch\n## Plan **now**\nplain *soft* `code` [the club](https://example.org) https://example.org/x #brand\n> quoted\n- [x] done"
        let mark = try look(of: "# ", in: text)
        XCTAssertEqual(mark.ink, .text3)
        XCTAssertEqual(mark.role, .title)
        let title = try look(of: "Launch", in: text)
        XCTAssertEqual(title.role, .title)
        XCTAssertEqual(title.ink, .text)
        let bold = try look(of: "now", in: text)
        XCTAssertEqual(bold.role, .heading, "Bold in a heading keeps the heading's size")
        XCTAssertTrue(bold.bold)
        XCTAssertEqual(try look(of: "**now", in: text).ink, .text3)
        XCTAssertEqual(try look(of: "plain", in: text), SourceLook())
        XCTAssertTrue(try look(of: "soft", in: text).italic)
        let code = try look(of: "code", in: text)
        XCTAssertEqual(code.role, .mono)
        XCTAssertTrue(code.codeFill)
        XCTAssertEqual(try look(of: "the club", in: text).ink, .amethyst)
        XCTAssertEqual(try look(of: "https://example.org)", in: text).ink, .text3, "A link's address is a mark")
        XCTAssertEqual(try look(of: "https://example.org/x", in: text).ink, .amethyst)
        XCTAssertEqual(try look(of: "brand", in: text).ink, .text2)
        XCTAssertEqual(try look(of: "quoted", in: text).ink, .text2)
        XCTAssertEqual(try look(of: "> ", in: text).ink, .text3)
        XCTAssertEqual(try look(of: "[x]", in: text).ink, .text3)
        XCTAssertEqual(try look(of: "- [x]", in: text).ink, .text3)
    }

    func testWikiLinksReadLeafToABudAndGreyToNone() throws {
        let tree = Tree.seed()
        let text = "Settle [[Pick a name]] and [[No such page]]"
        XCTAssertEqual(try look(of: "Pick a name", in: text, tree: tree).ink, .leaf)
        XCTAssertEqual(try look(of: "No such page", in: text, tree: tree).ink, .text3)
        XCTAssertEqual(try look(of: "[[Pick", in: text, tree: tree).ink, .text3)
        XCTAssertEqual(try look(of: "Pick a name", in: "[[Pick a name|the name]]", tree: tree).ink, .leaf)
    }

    func testRunsCoverTheRangeWithNoGap() {
        let text = "# One\nsome **bold** and [[Q4 roadmap]]\n" as NSString
        var pass = SourcePass()
        let drawn = pass.restyleAll(text, tree: Tree.seed())
        XCTAssertEqual(drawn.range, 0..<text.length)
        XCTAssertEqual(drawn.runs.first?.range.lowerBound, 0)
        XCTAssertEqual(drawn.runs.last?.range.upperBound, text.length)
        for (a, b) in zip(drawn.runs, drawn.runs.dropFirst()) {
            XCTAssertEqual(a.range.upperBound, b.range.lowerBound)
            XCTAssertNotEqual(a.look, b.look, "Neighbours with one look are one run")
        }
    }

    func testAnEditDrawsItsLineAgainAndAFenceDrawsEverything() {
        var pass = SourcePass()
        let before = "first line\nsecond **line**\nthird" as NSString
        _ = pass.restyleAll(before, tree: nil)
        let typed = "first line\nsecond **line** x\nthird" as NSString
        let line = pass.restyle(typed, edited: NSRange(location: 26, length: 2), tree: nil)
        XCTAssertEqual(line.range, 11..<29, "Only the edited line, newline included")
        XCTAssertTrue(line.runs.contains { $0.look.bold })

        let fenced = "first line\n```\nsecond **line** x\nthird" as NSString
        let all = pass.restyle(fenced, edited: NSRange(location: 11, length: 4), tree: nil)
        XCTAssertEqual(all.range, 0..<fenced.length, "A new fence redraws the lines after it")
        XCTAssertFalse(all.runs.contains { $0.look.bold }, "Inside the fence nothing is bold")

        let unfenced = "first line\n``\nsecond **line** x\nthird" as NSString
        let again = pass.restyle(unfenced, edited: NSRange(location: 13, length: 0), tree: nil)
        XCTAssertEqual(again.range, 0..<unfenced.length, "A fence gone redraws everything too")
        XCTAssertTrue(again.runs.contains { $0.look.bold })

        let end = pass.restyle(unfenced, edited: NSRange(location: unfenced.length, length: 0), tree: nil)
        XCTAssertEqual(end.range, 32..<unfenced.length, "An edit at the end draws the last line")
    }

    /// Typing on a long page draws one line, not the page.
    func testTypingOnALongBodyDrawsOneLineQuickly() {
        let body = (0..<2_000).map { n in
            n % 4 == 0 ? "## Issue \(n) with **bold** news" : "- [ ] Ask [[Pick a name]] about https://example.org/\(n) #brand"
        }.joined(separator: "\n") as NSString
        let tree = Tree.seed()
        var pass = SourcePass()
        _ = pass.restyleAll(body, tree: tree)
        let at = body.length / 2
        let clock = ContinuousClock()
        var drawn: (range: Range<Int>, runs: [SourcePass.Run]) = (0..<0, [])
        let took = clock.measure { drawn = pass.restyle(body, edited: NSRange(location: at, length: 1), tree: tree) }
        print("A keystroke on 2000 lines restyled \(drawn.range.count) units in \(took)")
        XCTAssertLessThan(drawn.range.count, 200)
        XCTAssertLessThan(took, .seconds(1))
    }
}
