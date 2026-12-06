import XCTest
@testable import BudKit

final class LinkPickerTests: XCTestCase {
    func testTheLinkBeingTypedIsTheLastOpenOne() {
        XCTAssertEqual(LinkPicker(typing: "Keep it under [[bud")?.query, "bud")
        XCTAssertEqual(LinkPicker(typing: "[[")?.query, "")
        XCTAssertEqual(LinkPicker(typing: "done [[A]] and [[Bu")?.query, "Bu")
        XCTAssertNil(LinkPicker(typing: "done [[A]]"))
        XCTAssertNil(LinkPicker(typing: "[[A|lab"), "a label is being written")
        XCTAssertNil(LinkPicker(typing: "[[A\nnext line"))
        XCTAssertNil(LinkPicker(typing: "![[embed"))
        XCTAssertNil(LinkPicker(typing: "one [ bracket"))
    }

    func testCandidatesHoldTheQueryThoseItStartsFirst() {
        let me = Bud(text: "Apartment hunt")
        let tree = Tree(buds: [me, Bud(text: "Bud logo options"), Bud(text: "Budget 2026"), Bud(text: "Rosebud"), Bud(text: "Other")])
        let picker = LinkPicker(typing: "[[bud")!
        XCTAssertEqual(picker.candidates(in: tree, excluding: me.id).map(\.text), ["Bud logo options", "Budget 2026", "Rosebud"])
        XCTAssertFalse(LinkPicker(typing: "[[")!.candidates(in: tree, excluding: me.id).contains { $0.id == me.id })
    }

    func testPickingWritesTheLinkWithOrWithoutALabel() {
        let picker = LinkPicker(typing: "Keep it under [[bud")!
        XCTAssertEqual(picker.complete("Keep it under [[bud", with: "Budget 2026"), "Keep it under [[Budget 2026]]")
        XCTAssertEqual(picker.complete("Keep it under [[bud", with: "Budget 2026", labelled: true), "Keep it under [[Budget 2026|bud]]")
        let empty = LinkPicker(typing: "See [[")!
        XCTAssertEqual(empty.complete("See [[", with: "X", labelled: true), "See [[X]]")
    }

    func testThePickerStaysOutOfCodeAndEarlierLines() {
        XCTAssertNil(LinkPicker(typing: "`[[x`"), "inside a code span")
        XCTAssertEqual(LinkPicker(typing: "`[[x")?.query, "x", "a lone backtick is plain text")
        XCTAssertNil(LinkPicker(typing: "```\n[[x"))
        XCTAssertEqual(LinkPicker(typing: "`code` then [[x")?.query, "x")
        XCTAssertNil(LinkPicker(typing: "See [[\nlater line"))
    }

    func testAnEditCountsOnlyAtTheOpenLink() {
        let picker = LinkPicker(typing: "Intro\nSee [[b")!
        XCTAssertTrue(picker.edited(from: "Intro\nSee [[", to: "Intro\nSee [[b"))
        XCTAssertTrue(picker.edited(from: "Intro\nSee [[bu", to: "Intro\nSee [[b"))
        XCTAssertFalse(picker.edited(from: "Intr\nSee [[b", to: "Intro\nSee [[b"), "typed earlier in the body")
        XCTAssertFalse(picker.edited(from: "Intro\nSee [[b", to: "Intro\nSee [[b"))
    }

    func testASharedTitleLinksByPathAndCutTitlesAreLeftOut() {
        let a = Bud(text: "Home")
        let b = Bud(text: "Work")
        let notesA = Bud(text: "Notes", parent: a.id)
        let notesB = Bud(text: "Notes", parent: b.id)
        let sharp = Bud(text: "C# notes")
        let tree = Tree(buds: [a, b, notesA, notesB, sharp])
        XCTAssertEqual(LinkPicker.target(for: notesA, in: tree), "Home/Notes")
        XCTAssertEqual(tree.resolve("Home/Notes"), notesA.id)
        XCTAssertEqual(LinkPicker.target(for: a, in: tree), "Home")
        XCTAssertFalse(LinkPicker(typing: "[[notes")!.candidates(in: tree, excluding: a.id).contains { $0.id == sharp.id })
    }
}

final class LinkPickerPlantTests: XCTestCase {
    /// What a bud opens as, with no folders on disk: a to-do with to-dos is a project.
    private func kind(in tree: Tree) -> (UUID) -> PageKind? {
        { id in
            PageKind.of(id, in: tree, isFolder: { _ in false }, isProject: { id in
                tree.bud(id)?.isTodo == true && tree.children(of: id).contains { $0.isTodo }
            })
        }
    }

    func testThePlantRowPlantsBesideThePageAndLinksIt() throws {
        var tree = Tree.seed()
        let outline = try XCTUnwrap(tree.buds.first { $0.text == "First issue outline" })
        let newsletter = try XCTUnwrap(tree.buds.first { $0.text == "Launch the newsletter" })
        let body = "Use the brief in [[contr"
        let picker = try XCTUnwrap(LinkPicker(typing: body))
        let folder = LinkPicker.folder(beside: outline.id, in: tree, kind: kind(in: tree))
        XCTAssertEqual(folder, newsletter.id, "beside the page, in its area")
        let planted = tree.add(picker.query, todo: false, under: folder)
        XCTAssertEqual(tree.parent(of: planted.id), newsletter.id)
        XCTAssertEqual(planted.text, "contr")
        let linked = picker.complete(body, with: LinkPicker.target(for: planted, in: tree))
        XCTAssertEqual(linked, "Use the brief in [[contr]]")
        XCTAssertEqual(tree.resolve("contr"), planted.id)
    }

    func testATopLevelPageOrOneInAProjectPlantsUnderItself() throws {
        let tree = Tree.seed()
        let newsletter = try XCTUnwrap(tree.buds.first { $0.text == "Launch the newsletter" })
        let short = try XCTUnwrap(tree.buds.first { $0.text == "Short names read better in the inbox" })
        XCTAssertEqual(LinkPicker.folder(beside: newsletter.id, in: tree, kind: kind(in: tree)), newsletter.id, "never at the top as an area")
        XCTAssertEqual(LinkPicker.folder(beside: short.id, in: tree, kind: kind(in: tree)), short.id, "a project is no folder")
    }
}

#if canImport(SwiftUI)
@MainActor
final class LinkPickerStoreTests: XCTestCase {
    func testThePlantRowsStorePathCreatesTheDocumentInTheOpenFolder() async throws {
        let tree = Tree.seed()
        let vault = MemoryVault(tree: tree)
        let store = BudStore(vault: vault, tree: tree, defaults: try freshDefaults())
        let outline = try XCTUnwrap(store.tree.buds.first { $0.text == "First issue outline" })
        let picker = try XCTUnwrap(LinkPicker(typing: "Use the brief in [[Contract template"))
        let folder = LinkPicker.folder(beside: outline.id, in: store.tree) { store.pageKind($0) }
        let planted = try XCTUnwrap(store.add(picker.query, todo: false, under: folder))
        await store.settle()
        XCTAssertEqual(store.tree.parent(of: planted.id), outline.parent)
        XCTAssertFalse(planted.isTodo)
        let snapshot = try await vault.snapshot()
        XCTAssertTrue(snapshot.contains { $0.title == "Contract template" })
        let body = picker.complete("Use the brief in [[Contract template", with: LinkPicker.target(for: planted, in: store.tree))
        XCTAssertEqual(body, "Use the brief in [[Contract template]]")
    }
}
#endif
