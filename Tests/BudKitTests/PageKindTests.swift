import XCTest
@testable import BudKit

/// The page a bud opens as, which the name field asked for by `rename(page:)` opens on.
final class PageKindTests: XCTestCase {
    private let tree = Tree.seed()

    private func bud(_ text: String) throws -> Bud {
        try XCTUnwrap(tree.buds.first { $0.text == text })
    }

    private func kind(_ text: String, folders: Set<String> = []) throws -> PageKind? {
        let tree = tree
        let folderIDs = Set(tree.buds.filter { folders.contains($0.text) }.map(\.id))
        return PageKind.of(
            try bud(text).id, in: tree,
            isFolder: { id in folderIDs.contains(id) || tree.bud(id)?.parent == rootID },
            isProject: { id in tree.bud(id)?.isTodo == true && !tree.todosInside(id).isEmpty })
    }

    func testAnOpenNoteUnderTheRootHoldingSomethingIsAnAreaAndAToDoThereAProject() throws {
        XCTAssertEqual(try kind("Launch the newsletter"), .project, "a to-do at the top is a project, not an area")
        XCTAssertEqual(try kind("Learn a language"), .project)
        XCTAssertEqual(try kind("Routines"), .document, "a note at the top with nothing inside is a loose note")
        let area = try XCTUnwrap(Tree.sidebarSeed().buds.first { $0.text == "Routines" }).id
        let laid = Tree.sidebarSeed()
        XCTAssertEqual(PageKind.of(area, in: laid, isFolder: { _ in true }, isProject: { _ in false }), .area)
    }

    func testAToDoWithToDosInsideIsAProject() throws {
        XCTAssertEqual(try kind("Pick a name"), .project)
    }

    func testAFolderOpensItsListing() throws {
        XCTAssertEqual(try kind("Design notes", folders: ["Design notes"]), .folder)
        XCTAssertEqual(try kind("Pick a name", folders: ["Pick a name"]), .folder, "a folder lists what it holds, to-dos or not")
    }

    func testAnythingElseIsADocument() throws {
        XCTAssertEqual(try kind("First issue outline"), .document)
        XCTAssertEqual(try kind("Verify the address"), .document, "a to-do with nothing inside")
    }

    func testTheRootAndAnUnknownBudHaveNoPage() {
        XCTAssertNil(PageKind.of(rootID, in: tree, isFolder: { _ in true }, isProject: { _ in false }))
        XCTAssertNil(PageKind.of(UUID(), in: tree, isFolder: { _ in true }, isProject: { _ in false }))
    }

    func testAClosedAreaIsNoLongerAnArea() throws {
        var tree = tree
        let routines = try bud("Routines")
        tree.update(routines.id, text: routines.text, todo: true)
        tree.toggle(routines.id)
        XCTAssertTrue(tree.bud(routines.id)?.isDone == true)
        XCTAssertEqual(
            PageKind.of(routines.id, in: tree, isFolder: { tree.bud($0)?.parent == rootID }, isProject: { _ in false }), .folder)
    }
}
