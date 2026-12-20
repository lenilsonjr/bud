import XCTest
@testable import BudKit

final class InlineAddTests: XCTestCase {
    private let a = UUID()
    private let b = UUID()

    func testPlantingEmptiesTheBarAndStaysOnTheLevel() {
        var bar = InlineAdd(under: rootID, todo: false)
        bar.text = "  A new thread  "
        XCTAssertEqual(bar.line, "A new thread")
        bar.planted(a)
        XCTAssertEqual(bar.text, "")
        XCTAssertNil(bar.line)
        XCTAssertEqual(bar.parent, rootID)
        XCTAssertTrue(bar.canNest)
        XCTAssertFalse(bar.canRise)
    }

    func testTabGoesDownUnderTheLastBudAndShiftTabComesBack() {
        var bar = InlineAdd(under: rootID, todo: false)
        XCTAssertFalse(bar.nest(todo: true), "Nothing planted yet, nothing to go down into")
        bar.planted(a)
        XCTAssertTrue(bar.nest(todo: true))
        XCTAssertEqual(bar.parent, a)
        XCTAssertTrue(bar.todo)
        XCTAssertFalse(bar.canNest)
        bar.planted(b)
        XCTAssertTrue(bar.rise(todo: false))
        XCTAssertEqual(bar.parent, rootID)
        XCTAssertFalse(bar.todo)
        XCTAssertTrue(bar.canNest, "Back up, Tab goes down into the same bud again")
        XCTAssertTrue(bar.nest(todo: true))
        XCTAssertEqual(bar.parent, a)
        XCTAssertTrue(bar.rise(todo: false))
        XCTAssertFalse(bar.rise(todo: false), "Already at the level it started on")
    }

    func testTheBarSitsUnderTheNearestCardTheCanvasShows() {
        var t = Tree.seedAsMade()
        let thread = t.children(of: rootID)[0]
        let deep = t.add("Deep", todo: false, under: t.add("Middle", todo: false, under: t.children(of: thread.id)[0].id).id)
        let layout = LayoutEngine.layout(of: t, center: rootID)
        XCTAssertEqual(InlineAdd(under: rootID, todo: false).anchor(in: layout, tree: t), rootID)
        XCTAssertEqual(InlineAdd(under: thread.id, todo: false).anchor(in: layout, tree: t), thread.id)
        let nearest = ([deep.id] + t.ancestors(of: deep.id)).first { layout.cards[$0] != nil }
        XCTAssertNotNil(nearest)
        XCTAssertEqual(InlineAdd(under: deep.id, todo: false).anchor(in: layout, tree: t), nearest, "The nearest card above it the canvas shows")
    }

    func testThePlaceholderNamesWhereTheLineLands() {
        let t = Tree.seedAsMade()
        let thread = t.children(of: rootID)[0]
        XCTAssertEqual(InlineAdd(under: rootID, todo: false).placeholder(in: t), "Add a thread")
        XCTAssertEqual(InlineAdd(under: thread.id, todo: false).placeholder(in: t), "Add under \(thread.text)")
    }
}

final class InlineAddLinkTests: XCTestCase {
    func testALinearLinkPlantsTitledFromItsSlugWithTheLinkSet() {
        var bar = InlineAdd(under: rootID, todo: true)
        bar.text = "  https://linear.app/fieldnotes/issue/ABC-123/fix-the-welcome-email "
        let typed = bar.take()
        XCTAssertEqual(typed?.title, "Fix the welcome email")
        XCTAssertEqual(typed?.link, URL(string: "https://linear.app/fieldnotes/issue/ABC-123/fix-the-welcome-email"))
    }

    func testALinkWithNoTitleWaitsForOneAndGoesOnTheNextLine() {
        var bar = InlineAdd(under: rootID, todo: true)
        bar.text = "https://github.com/fieldnotes/press/pull/482"
        XCTAssertNil(bar.take(), "no title yet: nothing is planted")
        XCTAssertEqual(bar.text, "", "the field empties for the title")
        XCTAssertEqual(bar.link, URL(string: "https://github.com/fieldnotes/press/pull/482"))
        bar.text = "Review the archive pull request"
        let typed = bar.take()
        XCTAssertEqual(typed?.title, "Review the archive pull request")
        XCTAssertEqual(typed?.link, URL(string: "https://github.com/fieldnotes/press/pull/482"))
        bar.planted(UUID())
        XCTAssertNil(bar.link, "the next line starts with no link")
    }

    func testOtherLinesAndNotesStayPlain() {
        XCTAssertEqual(InlineAdd.read("https://example.org/drafts/7", link: nil), .plant(title: "https://example.org/drafts/7", link: nil))
        XCTAssertEqual(InlineAdd.read("Write the welcome email", link: nil), .plant(title: "Write the welcome email", link: nil))
        XCTAssertNil(InlineAdd.read("   ", link: nil))
        XCTAssertEqual(
            InlineAdd.read("app.clickup.com/t/86b1xq7rd", link: nil),
            .waitForTitle(link: URL(string: "https://app.clickup.com/t/86b1xq7rd")!, item: LinkedItem(service: .clickup, kind: .task, id: "86b1xq7rd")),
            "typed without its scheme")
        XCTAssertEqual(
            InlineAdd.read("https://github.com/fieldnotes/press/pulls", link: nil),
            .plant(title: "https://github.com/fieldnotes/press/pulls", link: nil),
            "a list is not an item: it plants as before")
        var note = InlineAdd(under: rootID, todo: false)
        note.text = "https://github.com/fieldnotes/press/pull/482"
        XCTAssertEqual(note.take()?.title, "https://github.com/fieldnotes/press/pull/482", "a note keeps the link as its text")
        XCTAssertNil(note.link)
    }

    func testDroppingAWaitingLinkLeavesAPlainTitle() {
        var bar = InlineAdd(under: rootID, todo: true)
        bar.text = "https://app.clickup.com/t/86b1xq7rd"
        _ = bar.take()
        bar.dropLink()
        bar.text = "Quote the sponsor slot"
        XCTAssertNil(bar.take()?.link)
    }

    func testAWaitingLinkKeepsTheBarOpenAndANoteLetsItGo() {
        var bar = InlineAdd(under: rootID, todo: true)
        XCTAssertTrue(bar.isEmpty)
        bar.text = "https://github.com/fieldnotes/press/issues/17"
        _ = bar.take()
        XCTAssertFalse(bar.isEmpty, "a link waiting for its title is not an empty bar")
        XCTAssertEqual(bar.waiting?.item.shown, "#17", "the item is read once and kept")
        bar.todo = false
        XCTAssertNil(bar.link, "a note holds no waiting link")
        XCTAssertTrue(bar.isEmpty)
        bar.text = "A thought about the archive"
        XCTAssertEqual(bar.take()?.link, nil)
    }
}

/// The line both add lines type through: a pasted known link becomes a linked item.
final class LinkLineTests: XCTestCase {
    func testALinkWithASlugPlantsAtOnceWithTheSlugAsTitle() throws {
        var line = LinkLine()
        line.text = " https://linear.app/fieldnotes/issue/ABC-123/fix-the-welcome-email "
        let typed = try XCTUnwrap(line.take())
        XCTAssertEqual(typed.title, "Fix the welcome email")
        XCTAssertEqual(typed.link?.absoluteString, "https://linear.app/fieldnotes/issue/ABC-123/fix-the-welcome-email")
        line.planted()
        XCTAssertEqual(line, LinkLine())
    }

    func testALinkWithNoTitleWaitsAndTheNextLineTakesIt() throws {
        var line = LinkLine()
        line.text = "https://github.com/fieldnotes/press/pull/42"
        XCTAssertNil(line.take(), "The link waits for its title")
        XCTAssertEqual(line.text, "")
        XCTAssertEqual(line.link?.absoluteString, "https://github.com/fieldnotes/press/pull/42")
        XCTAssertNotNil(line.waiting?.item)
        line.text = "Review the masthead pull request"
        let typed = try XCTUnwrap(line.take())
        XCTAssertEqual(typed.title, "Review the masthead pull request")
        XCTAssertEqual(typed.link?.absoluteString, "https://github.com/fieldnotes/press/pull/42")
    }

    func testAPlainLinePlantsAsItIsAndAnEmptyOneNothing() {
        var line = LinkLine()
        XCTAssertNil(line.take())
        line.text = "Order paper"
        XCTAssertEqual(line.take()?.title, "Order paper")
        XCTAssertNil(line.take()?.link)
        line.text = "https://github.com/fieldnotes/press/pull/42"
        _ = line.take()
        line.dropLink()
        XCTAssertNil(line.link)
    }
}

#if canImport(SwiftUI)
@MainActor
final class InlineAddStoreTests: XCTestCase {
    func testAddingALinkedItemSavesTheLinkOnTheTodo() async throws {
        let store = BudStore(vault: MemoryVault(tree: Tree.seedAsMade()))
        await store.reload()
        let link = try XCTUnwrap(URL(string: "https://linear.app/fieldnotes/issue/ABC-123/fix-the-welcome-email"))
        let bud = try XCTUnwrap(store.addToday("Fix the welcome email", link: link))
        XCTAssertEqual(bud.text, "Fix the welcome email")
        XCTAssertEqual(TodoText.firstURL(in: bud.body), link)
        let row = TodoRowParts(bud, in: TodoLookup(store.tree), mixesAreas: false, now: store.now)
        XCTAssertEqual(row.linked?.shown, "ABC-123")
        await store.settle()
    }

    func testAKnownLinkPastedOnTheDayPageSavesALinkedTodoOnTheShownDay() async throws {
        let store = BudStore(vault: MemoryVault(tree: Tree.seedAsMade()))
        await store.reload()
        store.stepDay(by: 1)
        var line = LinkLine()
        line.text = "https://linear.app/fieldnotes/issue/ABC-123/fix-the-welcome-email"
        let typed = try XCTUnwrap(line.take())
        let bud = try XCTUnwrap(store.addOnShownDay(typed.title, link: typed.link))
        XCTAssertEqual(bud.text, "Fix the welcome email")
        XCTAssertEqual(bud.when, store.shownDay)
        XCTAssertEqual(TodoText.firstURL(in: bud.body), typed.link)
        await store.settle()
        XCTAssertEqual(TodoText.firstURL(in: store.tree.bud(bud.id)?.body ?? ""), typed.link, "The vault keeps the link")
    }
}
#endif
