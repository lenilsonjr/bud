import XCTest
@testable import BudKit

final class EditBarTests: XCTestCase {
    /// The text once `action` is made with the caret, or the selection, at `selection`.
    private func apply(_ action: EditAction, _ text: String, _ selection: Range<Int>) -> (String, Range<Int>) {
        let edit = action.edit(text, selection: selection)
        var units = Array(text.utf16)
        units.replaceSubrange(edit.range, with: Array(edit.text.utf16))
        return (String(decoding: units, as: UTF16.self), edit.selection)
    }

    func testHeadingTogglesTheMarkOnTheCaretsLine() {
        let text = "Intro\nMoney\nEnd"
        XCTAssertEqual(apply(.heading, text, 8..<8).0, "Intro\n## Money\nEnd")
        XCTAssertEqual(apply(.heading, text, 8..<8).1, 11..<11)
        XCTAssertEqual(apply(.heading, "Intro\n## Money", 10..<10).0, "Intro\nMoney")
        XCTAssertEqual(apply(.heading, "# Money", 3..<3).0, "## Money")
    }

    func testBoldWrapsTheSelection() {
        XCTAssertEqual(apply(.bold, "the owner decides", 4..<17).0, "the **owner decides**")
        XCTAssertEqual(apply(.bold, "the owner decides", 4..<17).1, 6..<19)
        XCTAssertEqual(apply(.bold, "ab", 1..<1).0, "a****b")
        XCTAssertEqual(apply(.bold, "ab", 1..<1).1, 3..<3)
    }

    func testListTogglesTheItemMark() {
        XCTAssertEqual(apply(.list, "Invoices go out", 3..<3).0, "- Invoices go out")
        XCTAssertEqual(apply(.list, "- Invoices go out", 5..<5).0, "Invoices go out")
        XCTAssertEqual(apply(.list, "- [x] Payroll", 8..<8).0, "- Payroll")
        XCTAssertEqual(apply(.list, "  indented", 4..<4).0, "  - indented")
    }

    func testTaskStartsATaskAndASecondTapChecksIt() {
        let (once, caret) = apply(.task, "Write the policy", 16..<16)
        XCTAssertEqual(once, "- [ ] Write the policy")
        XCTAssertEqual(caret, 22..<22)
        let (twice, _) = apply(.task, once, caret)
        XCTAssertEqual(twice, "- [x] Write the policy")
        XCTAssertEqual(apply(.task, twice, 10..<10).0, "- [ ] Write the policy")
        XCTAssertEqual(apply(.task, "- Payroll", 4..<4).0, "- [ ] Payroll")
        XCTAssertEqual(apply(.task, "a\nb", 0..<0).0, "- [ ] a\nb", "only the caret's line")
    }

    func testLinkTypesTheOpenBracketsAtTheCaret() {
        let (text, caret) = apply(.link, "See ", 4..<4)
        XCTAssertEqual(text, "See [[")
        XCTAssertEqual(caret, 6..<6)
        XCTAssertEqual(LinkPicker(typing: text)?.query, "", "the picker opens on it")
        XCTAssertEqual(apply(.link, "See Payroll", 4..<11).0, "See [[Payroll")
    }

    func testACaretAtTheLineStartGoesPastTheMark() {
        XCTAssertEqual(apply(.heading, "a\nBuy milk", 2..<2).0, "a\n## Buy milk")
        XCTAssertEqual(apply(.heading, "a\nBuy milk", 2..<2).1, 5..<5)
        XCTAssertEqual(apply(.list, "Buy milk", 0..<0).1, 2..<2)
        XCTAssertEqual(apply(.task, "Buy milk", 0..<0).1, 6..<6)
        XCTAssertEqual(apply(.list, "- Buy milk", 0..<0).1, 0..<0, "taking a mark off keeps the caret at the start")
    }

    func testOffsetsCountUTF16() {
        XCTAssertEqual(apply(.heading, "🌱 Garden", 3..<3).0, "## 🌱 Garden")
        XCTAssertEqual(apply(.bold, "🌱 x", 3..<4).0, "🌱 **x**")
    }
}
