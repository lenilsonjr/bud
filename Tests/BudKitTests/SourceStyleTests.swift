import XCTest
@testable import BudKit

final class SourceStyleTests: XCTestCase {
    /// The look of the first unit of `piece` in `text`, drawn whole.
    private func look(of piece: String, in text: String, tree: Tree? = nil) throws -> SourceLook {
        let ns = text as NSString
        var pass = SourcePass()
        let all = pass.reset(ns)
        let runs = pass.runs(all, in: ns, links: tree.map(SourceLinks.init))
        let at = ns.range(of: piece).location
        XCTAssertNotEqual(at, NSNotFound, "\(piece) is not in the text")
        return try XCTUnwrap(runs.first { $0.range.contains(at) }).look
    }

    /// `pass` after typing `inserted` at `at` in `text`: the new text and the lines drawn.
    private func type(_ inserted: String, at: Int, in text: NSString, _ pass: inout SourcePass) -> (NSString, [Int]) {
        let after = text.replacingCharacters(in: NSRange(location: at, length: 0), with: inserted) as NSString
        let length = (inserted as NSString).length
        return (after, pass.edit(after, edited: NSRange(location: at, length: length), delta: length))
    }

    private func delete(_ range: NSRange, in text: NSString, _ pass: inout SourcePass) -> (NSString, [Int]) {
        let after = text.replacingCharacters(in: range, with: "") as NSString
        return (after, pass.edit(after, edited: NSRange(location: range.location, length: 0), delta: -range.length))
    }

    /// What reading the text afresh gives, to hold an edited pass against.
    private func fresh(_ text: NSString) -> [MarkdownHighlighter.Line] {
        var pass = SourcePass()
        _ = pass.reset(text)
        return pass.lines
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
        let tree = Tree.seedAsMade()
        let text = "Settle [[Pick a name]] and [[No such page]]"
        XCTAssertEqual(try look(of: "Pick a name", in: text, tree: tree).ink, .leaf)
        XCTAssertEqual(try look(of: "No such page", in: text, tree: tree).ink, .text3)
        XCTAssertEqual(try look(of: "[[Pick", in: text, tree: tree).ink, .text3)
        XCTAssertEqual(try look(of: "Pick a name", in: "[[Pick a name|the name]]", tree: tree).ink, .leaf)
    }

    func testTheReadModeAndTheEditorShareHeadingSizes() {
        XCTAssertEqual(SourceLook.headingRole(level: 1), .title)
        XCTAssertEqual(SourceLook.headingRole(level: 2), .heading)
        XCTAssertEqual(SourceLook.headingRole(level: 6), .heading)
    }

    func testRunsCoverEveryLineWithNoGap() {
        let text = "# One\nsome **bold** and [[Q4 roadmap]]\n" as NSString
        var pass = SourcePass()
        let all = pass.reset(text)
        let runs = pass.runs(all, in: text, links: SourceLinks(Tree.seedAsMade()))
        XCTAssertEqual(pass.lines.count, 3, "The newline at the end leaves an empty last line")
        XCTAssertEqual(runs.first?.range.lowerBound, 0)
        XCTAssertEqual(runs.last?.range.upperBound, text.length)
        for (a, b) in zip(runs, runs.dropFirst()) {
            XCTAssertEqual(a.range.upperBound, b.range.lowerBound)
        }
    }

    func testAnEditDrawsItsLineAndOnlyLinesWhoseLookChanged() {
        var pass = SourcePass()
        var text = "first line\nsecond **line**\nthird" as NSString
        _ = pass.reset(text)
        var drawn: [Int]
        (text, drawn) = type(" x", at: 26, in: text, &pass)
        XCTAssertEqual(drawn, [1], "Only the edited line")
        XCTAssertEqual(pass.lines, fresh(text))

        (text, drawn) = type("```\n", at: 11, in: text, &pass)
        XCTAssertEqual(drawn, [1, 2, 3], "A new fence draws the lines it swallows")
        XCTAssertEqual(pass.lines, fresh(text))
        XCTAssertFalse(pass.runs(drawn, in: text, links: nil).contains { $0.look.bold }, "Inside the fence nothing is bold")

        (text, drawn) = type("plain\n", at: text.length, in: text, &pass)
        XCTAssertEqual(pass.lines, fresh(text))

        (text, drawn) = delete(NSRange(location: 11, length: 1), in: text, &pass)
        XCTAssertEqual(drawn.first, 1)
        XCTAssertTrue(drawn.count > 1, "A fence gone draws what it held again")
        XCTAssertEqual(pass.lines, fresh(text))
        XCTAssertTrue(pass.runs(drawn, in: text, links: nil).contains { $0.look.bold })

        (text, drawn) = delete(NSRange(location: 10, length: 1), in: text, &pass)
        XCTAssertEqual(drawn, [0], "Joining two lines draws the joined one")
        XCTAssertEqual(pass.lines, fresh(text))

        (text, drawn) = type("\n", at: text.length, in: text, &pass)
        XCTAssertEqual(pass.lines, fresh(text))
        XCTAssertEqual(pass.lines.last?.length, 0)
    }

    func testAFenceDrawsOnlyTheLinesWhoseLookChanged() {
        var pass = SourcePass()
        var text = "a\n\n```\ncode\n```\nb" as NSString
        _ = pass.reset(text)
        var drawn: [Int]
        // Typing in the blank line above the fence changes nothing below it.
        (text, drawn) = type("x", at: 2, in: text, &pass)
        XCTAssertEqual(drawn, [1])
        XCTAssertEqual(pass.lines, fresh(text))
    }

    /// Many edits of every size, each held against reading the text afresh.
    func testEditedLinesAlwaysMatchAFreshRead() {
        let pieces = ["```", "\n", "# ", "**", "x", "~~~\n", "> ", "- [ ] ", "[[a]]", "\r\n", "", "🌱"]
        var seed: UInt64 = 7
        func next(_ bound: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(max(1, bound)))
        }
        var text = "start\n```\ncode **x**\n```\nend" as NSString
        var pass = SourcePass()
        _ = pass.reset(text)
        for _ in 0..<500 {
            let at = next(text.length + 1)
            let cut = min(next(4), text.length - at)
            var range = NSRange(location: at, length: cut)
            range = text.rangeOfComposedCharacterSequences(for: range)
            let inserted = pieces[next(pieces.count)]
            let after = text.replacingCharacters(in: range, with: inserted) as NSString
            let length = (inserted as NSString).length
            _ = pass.edit(after, edited: NSRange(location: range.location, length: length), delta: length - range.length)
            text = after
            XCTAssertEqual(pass.lines, fresh(text), "After an edit at \(range) the lines drift from \(text.debugDescription)")
            if pass.lines != fresh(text) { return }
        }
    }

    func testLinesCoveringARange() {
        var pass = SourcePass()
        let text = "one\ntwo\nthree" as NSString
        _ = pass.reset(text)
        XCTAssertEqual(pass.lines(covering: NSRange(location: 5, length: 0)), [1])
        XCTAssertEqual(pass.lines(covering: NSRange(location: 2, length: 4)), [0, 1])
        XCTAssertEqual(pass.lines(covering: NSRange(location: 99, length: 3)), [2])
    }

    func testTheLinkKeyMovesWithTitlesNotBodies() throws {
        var tree = Tree.seedAsMade()
        let key = SourceLinks.key(tree)
        let i = try XCTUnwrap(tree.buds.indices.first)
        tree.buds[i].body = "changed"
        XCTAssertEqual(SourceLinks.key(tree), key)
        tree.buds[i].text = "Renamed"
        XCTAssertNotEqual(SourceLinks.key(tree), key)
    }

    /// Typing on a long page reads and draws one line, not the page.
    func testTypingOnALongBodyDrawsOneLineQuickly() {
        let body = (0..<2_000).map { n in
            n % 4 == 0 ? "## Issue \(n) with **bold** news" : "- [ ] Ask [[Pick a name]] about https://example.org/\(n) #brand"
        }.joined(separator: "\n") as NSString
        let links = SourceLinks(Tree.seedAsMade())
        var pass = SourcePass()
        let clock = ContinuousClock()
        let opened = clock.measure {
            let all = pass.reset(body)
            _ = pass.runs(all, in: body, links: links)
        }
        let at = body.length / 2
        let typed = body.replacingCharacters(in: NSRange(location: at, length: 0), with: "x") as NSString
        var runs: [SourcePass.Run] = []
        let took = clock.measure {
            let drawn = pass.edit(typed, edited: NSRange(location: at, length: 1), delta: 1)
            runs = pass.runs(drawn, in: typed, links: links)
        }
        let units = runs.reduce(0) { $0 + $1.range.count }
        print("Opening 2000 lines (\(body.length) UTF-16 units) took \(opened); a keystroke restyled \(units) units in \(took)")
        XCTAssertLessThan(units, 200)
        XCTAssertLessThan(took, .milliseconds(50))
    }
}
