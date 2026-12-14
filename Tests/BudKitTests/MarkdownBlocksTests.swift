import XCTest
@testable import BudKit

final class MarkdownBlocksTests: XCTestCase {
    typealias Item = MarkdownBlocks.Item

    func testHeadingsBulletsAndParagraphsComeApart() {
        let source = "# First issue\n\nOne story, **one tip**, one date.\nSecond line of the same paragraph.\n\n- a link to [the club](https://example.org)\n- another\n\n2. numbered\n\n## Later"
        XCTAssertEqual(MarkdownBlocks.parse(source), [
            .heading(level: 1, text: "First issue"),
            .paragraph("One story, **one tip**, one date.\nSecond line of the same paragraph."),
            .list(items: [Item(text: "a link to [the club](https://example.org)", line: 5), Item(text: "another", line: 6)], ordered: false),
            .list(items: [Item(text: "numbered", line: 8, number: 2)], ordered: true),
            .heading(level: 2, text: "Later"),
        ])
    }

    func testOddLinesAreParagraphsNotNothing() {
        XCTAssertEqual(MarkdownBlocks.parse("#nospace\n####### seven\n-dash"), [.paragraph("#nospace\n####### seven\n-dash")])
        XCTAssertEqual(MarkdownBlocks.parse("-\n- "), [.paragraph("-\n-")])
        XCTAssertEqual(MarkdownBlocks.parse(""), [])
        XCTAssertEqual(MarkdownBlocks.parse("\n\n  \n"), [])
    }

    func testBrokenInlineMarkdownFallsBackToThePlainText() {
        let broken = "a broken [link](https://example.org"
        XCTAssertEqual(String(MarkdownBlocks.inline(broken).characters), broken)
        XCTAssertFalse(MarkdownBlocks.inline("**bold**").characters.isEmpty)
    }

    func testLineBreaksStayInsideAParagraph() {
        XCTAssertEqual(MarkdownBlocks.parse("First line\nsecond line\r\nthird\n\nNext"), [
            .paragraph("First line\nsecond line\nthird"),
            .paragraph("Next"),
        ])
    }

    func testTaskItemsOpenAndDone() {
        XCTAssertEqual(MarkdownBlocks.parse("- [ ] Save\n- [x] Send\n* [X] Print\n- [ ]\n- [y] not a task"), [
            .list(items: [
                Item(text: "Save", task: .open, line: 0),
                Item(text: "Send", task: .done, line: 1),
                Item(text: "Print", task: .done, line: 2),
                Item(text: "", task: .open, line: 3),
                Item(text: "[y] not a task", line: 4),
            ], ordered: false),
        ])
    }

    func testDepthComesFromSpacesOrTabs() {
        let two = MarkdownBlocks.parse("- top\n  - two\n    - three\n- back")
        XCTAssertEqual(two, [
            .list(items: [
                Item(text: "top", line: 0, children: [
                    Item(text: "two", depth: 1, line: 1, children: [Item(text: "three", depth: 2, line: 2)]),
                ]),
                Item(text: "back", line: 3),
            ], ordered: false),
        ])
        let tab = MarkdownBlocks.parse("- top\n\t- one\n\t\t- two")
        let four = MarkdownBlocks.parse("- top\n    - one\n        - two")
        let shape: [MarkdownBlocks.Block] = [
            .list(items: [
                Item(text: "top", line: 0, children: [
                    Item(text: "one", depth: 1, line: 1, children: [Item(text: "two", depth: 2, line: 2)]),
                ]),
            ], ordered: false),
        ]
        XCTAssertEqual(tab, shape)
        XCTAssertEqual(four, shape)
    }

    func testOrderedListsKeepTheirNumbersAndEndAtAParagraph() {
        XCTAssertEqual(MarkdownBlocks.parse("1. one\n2. two\n   - [ ] inside\nafter"), [
            .list(items: [
                Item(text: "one", line: 0, number: 1),
                Item(text: "two", line: 1, number: 2, children: [Item(text: "inside", depth: 1, task: .open, line: 2)]),
            ], ordered: true),
            .paragraph("after"),
        ])
    }

    func testPipeTableWithAlignmentsAndMissingCells() {
        let source = "| Month | Theme | Pages | Done |\n|:---|:---:|---:|---|\n| May | **Seeds** | 4 | yes |\n| June | [[Pick a name\\|names]] |\n| July | a | b | c | extra |"
        XCTAssertEqual(MarkdownBlocks.parse(source), [
            .table(
                header: ["Month", "Theme", "Pages", "Done"],
                aligns: [.left, .center, .right, .left],
                rows: [
                    ["May", "**Seeds**", "4", "yes"],
                    ["June", "[[Pick a name|names]]", "", ""],
                    ["July", "a", "b", "c"],
                ]),
        ])
        XCTAssertEqual(MarkdownBlocks.parse("Name | Due\n--- | ---\nIssue one | `a|b`\n\nafter"), [
            .table(header: ["Name", "Due"], aligns: [.left, .left], rows: [["Issue one", "`a|b`"]]),
            .paragraph("after"),
        ])
    }

    func testADividerWithoutAHeaderIsAParagraph() {
        XCTAssertEqual(MarkdownBlocks.parse("|---|---|\n| a | b |"), [.paragraph("|---|---|\n| a | b |")])
        XCTAssertEqual(MarkdownBlocks.parse("# Head\n|---|---|"), [.heading(level: 1, text: "Head"), .paragraph("|---|---|")])
    }

    func testFencedCodeKeepsItsLinesVerbatim() {
        XCTAssertEqual(MarkdownBlocks.parse("```swift\nlet a = 1\n\n  # not a heading\n```\nafter"), [
            .code(language: "swift", lines: ["let a = 1", "", "  # not a heading"]),
            .paragraph("after"),
        ])
        XCTAssertEqual(MarkdownBlocks.parse("~~~\nopen\n```\n\nto the end"), [
            .code(language: nil, lines: ["open", "```", "", "to the end"]),
        ])
    }

    func testQuoteParsesItsInsideAgain() {
        XCTAssertEqual(MarkdownBlocks.parse("> A tip\n> - [ ] water\n>\n> more\nafter"), [
            .quote([
                .paragraph("A tip"),
                .list(items: [Item(text: "water", task: .open, line: 1)], ordered: false),
                .paragraph("more"),
            ]),
            .paragraph("after"),
        ])
    }

    func testRules() {
        XCTAssertEqual(MarkdownBlocks.parse("above\n\n---\n***\n___\n* * *\nbelow"), [
            .paragraph("above"), .rule, .rule, .rule, .rule, .paragraph("below"),
        ])
        XCTAssertEqual(MarkdownBlocks.parse("--"), [.paragraph("--")])
    }

    func testSetextUnderlinesMakeHeadingsUnderOneParagraphLine() {
        XCTAssertEqual(MarkdownBlocks.parse("Issue plan\n===\nSeeds first\n---\nbody"), [
            .heading(level: 1, text: "Issue plan"),
            .heading(level: 2, text: "Seeds first"),
            .paragraph("body"),
        ])
        XCTAssertEqual(MarkdownBlocks.parse("one\ntwo\n---"), [.paragraph("one\ntwo"), .rule], "Only a single line becomes a heading")
        XCTAssertEqual(MarkdownBlocks.parse("===\n\nalone\n-"), [.paragraph("==="), .paragraph("alone\n-")])
    }

    func testTrailingPipesInsideCodeOrLinksStayInTheCell() {
        XCTAssertEqual(MarkdownBlocks.parse("| a | b |\n|---|---|\n| a | [[x|\n| a | `x|`|\n| ``a`|`b`` | c |"), [
            .table(header: ["a", "b"], aligns: [.left, .left], rows: [
                ["a", "[[x"],
                ["a", "`x|`"],
                ["``a`|`b``", "c"],
            ]),
        ])
    }

    func testATabAfterTheTaskMark() {
        XCTAssertEqual(MarkdownBlocks.parse("- [ ]\tSave\n- [x]\tSent"), [
            .list(items: [Item(text: "Save", task: .open, line: 0), Item(text: "Sent", task: .done, line: 1)], ordered: false),
        ])
    }

    func testFlattenReadsItemsInOrder() {
        guard case .list(let items, _)? = MarkdownBlocks.parse("- a\n  - b\n    - c\n- d").first else { return XCTFail("No list") }
        XCTAssertEqual(MarkdownBlocks.flatten(items).map(\.text), ["a", "b", "c", "d"])
        XCTAssertEqual(MarkdownBlocks.flatten(items).map(\.depth), [0, 1, 2, 0])
    }

    func testTogglingATaskChangesOnlyItsMark() {
        let source = "# Plan\r\n\n- [ ] Save\n  - [x] Nested\n> - [X] Quoted\n- not a task\n"
        XCTAssertEqual(MarkdownBlocks.toggleTask(in: source, line: 2), "# Plan\r\n\n- [x] Save\n  - [x] Nested\n> - [X] Quoted\n- not a task\n")
        XCTAssertEqual(MarkdownBlocks.toggleTask(in: source, line: 3), "# Plan\r\n\n- [ ] Save\n  - [ ] Nested\n> - [X] Quoted\n- not a task\n")
        XCTAssertEqual(MarkdownBlocks.toggleTask(in: source, line: 4), "# Plan\r\n\n- [ ] Save\n  - [x] Nested\n> - [ ] Quoted\n- not a task\n")
        XCTAssertEqual(MarkdownBlocks.toggleTask(in: source, line: 5), source)
        XCTAssertEqual(MarkdownBlocks.toggleTask(in: source, line: 0), source)
        XCTAssertEqual(MarkdownBlocks.toggleTask(in: source, line: 40), source)
        // The line a parsed item names is the line the toggle flips.
        guard case .list(let items, _)? = MarkdownBlocks.parse(source).first(where: { if case .list = $0 { true } else { false } }) else {
            return XCTFail("No list")
        }
        XCTAssertEqual(items.first?.children.first?.line, 3)
    }
}
