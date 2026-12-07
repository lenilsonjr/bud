import XCTest
@testable import BudKit

/// A bud's mark: its emoji when it has one, else the symbol of what it opens as. Every row and
/// head asks `BudMark`.
final class BudMarkTests: XCTestCase {
    func testAnAreaWithAnEmojiWearsItAndOneWithoutWearsTheAreaSymbol() throws {
        var tree = Tree()
        let marked = tree.add("Garden club", todo: false, under: rootID)
        tree.setEmoji(marked.id, "🌱")
        let plain = tree.add("Reading", todo: false, under: rootID)
        let rows = SidebarItem.areas(in: tree)
        XCTAssertEqual(rows.map(\.mark), [.emoji("🌱"), .symbol(PageKind.area.symbol)])
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(marked.id)), kind: .area), .emoji("🌱"))
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(plain.id)), kind: .area), .symbol(PageKind.area.symbol))
    }

    func testAnAreaIsNotMarkedAsAFolder() {
        XCTAssertNotEqual(PageKind.area.symbol, PageKind.folder.symbol)
    }

    func testAnEmojiTheTitleStartsWithIsTheMark() throws {
        var tree = Tree()
        let area = tree.add("📮 Newsletter", todo: false, under: rootID)
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(area.id)), kind: .area), .emoji("📮"))
    }

    func testEachKindFallsBackToItsSymbol() throws {
        var tree = Tree()
        let area = tree.add("Newsletter", todo: false, under: rootID)
        let project = tree.add("Launch", todo: true, under: area.id)
        let todo = tree.add("Pick a name", todo: true, under: area.id)
        let note = tree.add("Style guide", todo: false, under: area.id)
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(project.id)), kind: .project), .symbol(PageKind.project.symbol))
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(note.id)), kind: .folder), .symbol(PageKind.folder.symbol))
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(note.id)), kind: .document), .symbol(PageKind.document.symbol))
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(todo.id)), kind: .document), .symbol(PageKind.todoSymbol))
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(note.id)), kind: nil), .symbol(PageKind.document.symbol))
        tree.setEmoji(project.id, "🚀")
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(project.id)), kind: .project), .emoji("🚀"))
    }

    func testAListingRowIsMarkedByItsKindAndAFileByItsExtension() {
        func row(_ kind: ListingRow.Kind, _ path: String, emoji: String? = nil) -> ListingRow {
            ListingRow(target: .path(path), kind: kind, name: path, emoji: emoji, kindText: "", count: nil, modified: nil)
        }
        XCTAssertEqual(BudMark.of(row(.folder, "Hiring")), .symbol(PageKind.folder.symbol))
        XCTAssertEqual(BudMark.of(row(.project, "Launch", emoji: "🚀")), .emoji("🚀"))
        XCTAssertEqual(BudMark.of(row(.document, "Who does what.md")), .symbol(PageKind.document.symbol))
        XCTAssertEqual(BudMark.of(row(.repository, "handbook")), .symbol(PageKind.repositorySymbol))
        XCTAssertEqual(BudMark.of(row(.file, "Cap table.pdf")), .symbol("doc"))
        XCTAssertEqual(BudMark.of(row(.file, "Cover.PNG")), .symbol("photo"))
        XCTAssertEqual(BudMark.of(row(.file, "Brand.pen")), .symbol("pencil.tip"))
        XCTAssertEqual(BudMark.of(row(.file, "notes")), .symbol("doc"))
    }

    func testADesignFileIsNamedSo() {
        XCTAssertEqual(AreaListing.kind(ofExtension: "pen"), "Design file")
        XCTAssertEqual(AreaListing.kind(ofExtension: "fig"), "Design file")
    }

    func testEverythingAndProjectsGroupsWearTheSameMark() throws {
        var tree = Tree()
        let area = tree.add("Newsletter", todo: false, under: rootID)
        let rows = EverythingTree.rows(tree: tree, isFolder: { tree.bud($0)?.parent == rootID }, isProject: { _ in false }, open: [])
        XCTAssertEqual(rows.first?.mark, AreaRow(try XCTUnwrap(tree.bud(area.id))).mark)
        tree.setEmoji(area.id, "📮")
        let marked = EverythingTree.rows(tree: tree, isFolder: { tree.bud($0)?.parent == rootID }, isProject: { _ in false }, open: [])
        XCTAssertEqual(marked.first?.mark, .emoji("📮"))
        let section = ProjectSection(kind: .area(area.id), emoji: "📮", title: "Newsletter", lines: [])
        XCTAssertEqual(section.mark, .emoji("📮"))
        XCTAssertNil(ProjectSection(kind: .repeating, title: "Repeating", lines: []).mark)
    }

    func testADoneToDoWearsTheTickedBoxAndAToDoKeepsItsBoxOverItsEmoji() throws {
        var tree = Tree()
        let area = tree.add("Newsletter", todo: false, under: rootID)
        let todo = tree.add("🖨️ Book the printer", todo: true, under: area.id)
        let open = try XCTUnwrap(tree.bud(todo.id))
        XCTAssertEqual(BudMark.of(open, kind: .document), .symbol(PageKind.todoSymbol))
        XCTAssertEqual(BudMark.of(open, kind: nil), .symbol(PageKind.todoSymbol))
        XCTAssertEqual(BudMark.title(of: open, beside: BudMark.of(open, kind: .document)), "🖨️ Book the printer")
        tree.toggle(todo.id)
        let done = try XCTUnwrap(tree.bud(todo.id))
        XCTAssertTrue(done.isDone)
        XCTAssertEqual(BudMark.of(done, kind: .document), .done)
        XCTAssertNil(BudMark.done.emoji)
        XCTAssertNil(BudMark.done.symbol)
        let project = tree.add("Launch", todo: true, under: area.id)
        tree.setEmoji(project.id, "🚀")
        let named = try XCTUnwrap(tree.bud(project.id))
        XCTAssertEqual(BudMark.title(of: named, beside: BudMark.of(named, kind: .project)), "Launch")
        tree.toggle(project.id)
        XCTAssertEqual(BudMark.of(try XCTUnwrap(tree.bud(project.id)), kind: .project), .done)
    }
}
