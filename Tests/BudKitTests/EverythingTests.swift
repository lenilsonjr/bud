import XCTest
@testable import BudKit

final class EverythingTests: XCTestCase {
    /// An area with folders, a project and documents, a second area, and a closed one.
    private func world() -> (Tree, [String: UUID], Set<UUID>) {
        let letter = Bud(text: "Newsletter", order: 0, emoji: "📰")
        let home = Bud(text: "Home", order: 1, emoji: "🏡")
        let closed = Bud(text: "Old zine", state: .done, order: 2)
        let desk = Bud(text: "Editorial desk", parent: letter.id, order: 1)
        let style = Bud(text: "Style guide", parent: letter.id, order: 0, body: "Short sentences.")
        let review = Bud(text: "Architecture review", parent: desk.id, order: 0, body: "Notes")
        let ship = Bud(text: "Ship issue 12", state: .open, parent: desk.id, order: 1)
        let steps = (0..<6).map { Bud(text: "Step \($0)", state: .open, parent: ship.id, order: Double($0)) }
        let finished = Bud(text: "Proofread", state: .done, parent: ship.id, order: 9)
        let rota = Bud(text: "On-call rota", parent: desk.id, order: 2, body: "Mondays")
        let loose = Bud(text: "Buy stamps", state: .open, parent: desk.id, order: 3)
        let empty = Bud(text: "Hiring", parent: letter.id, order: 2)
        let kitchen = Bud(text: "Kitchen", parent: home.id, order: 0)
        let buds = [letter, home, closed, desk, style, review, ship, finished, rota, loose, empty, kitchen] + steps
        let ids = Dictionary(uniqueKeysWithValues: buds.map { ($0.text, $0.id) })
        return (Tree(buds: buds), ids, [desk.id, empty.id, kitchen.id])
    }

    private func rows(_ tree: Tree, folders: Set<UUID>, open: Set<UUID>) -> [EverythingRow] {
        EverythingTree.rows(
            tree: tree, isFolder: { id in tree.bud(id)?.parent == rootID || folders.contains(id) },
            isProject: { id in tree.bud(id)?.isTodo == true && !tree.todosInside(id).isEmpty }, open: open)
    }

    func testClosedItListsEveryAreaWithWhatItHolds() {
        let (tree, _, folders) = world()
        let shown = rows(tree, folders: folders, open: [])
        XCTAssertEqual(shown.map(\.name), ["Newsletter", "Home"], "a closed area is in the Archive")
        XCTAssertEqual(shown.map(\.emoji), ["📰", "🏡"])
        XCTAssertEqual(shown.map(\.count), ["13", "1"], "every bud not closed below it")
        XCTAssertEqual(shown.map(\.opens), [true, true])
        XCTAssertEqual(shown.map(\.kind), [.area, .area])
    }

    func testAnOpenAreaListsFoldersFirstThenItsPagesAndAProjectCountsItsOpenToDos() {
        let (tree, ids, folders) = world()
        let shown = rows(tree, folders: folders, open: [ids["Newsletter"]!, ids["Editorial desk"]!])
        XCTAssertEqual(shown.map(\.name), [
            "Newsletter", "Editorial desk", "Architecture review", "Ship issue 12", "On-call rota", "Hiring", "Style guide", "Home",
        ])
        XCTAssertEqual(shown.map(\.depth), [0, 1, 2, 2, 2, 1, 1, 0])
        XCTAssertEqual(shown.map(\.kind), [.area, .folder, .document, .project, .document, .folder, .document, .area])
        XCTAssertEqual(shown[1].count, "10")
        XCTAssertEqual(shown[3].count, "6 to-dos")
        XCTAssertNil(shown[2].count)
        XCTAssertFalse(shown.contains { $0.name == "Buy stamps" }, "a plain to-do is no page")
        XCTAssertFalse(shown[5].opens, "an empty folder has nothing to open")
        XCTAssertNil(shown[5].count)
        XCTAssertFalse(shown[3].opens, "a project with only to-dos inside has no rows to open")
    }

    func testAPageUnderADocumentOrAProjectIsReachable() {
        let (tree, ids, folders) = world()
        var more = tree
        let review = ids["Architecture review"]!, ship = ids["Ship issue 12"]!
        let appendix = more.add("Appendix", todo: false, under: review)
        let brief = more.add("Printer brief", todo: false, under: ship)
        let closed = rows(more, folders: folders, open: [ids["Newsletter"]!, ids["Editorial desk"]!])
        XCTAssertEqual(closed.first { $0.id == review }?.opens, true)
        XCTAssertEqual(closed.first { $0.id == ship }?.opens, true)
        let opened = rows(more, folders: folders, open: [ids["Newsletter"]!, ids["Editorial desk"]!, review, ship])
        let names = opened.map(\.name)
        XCTAssertEqual(names.firstIndex(of: "Appendix"), names.firstIndex(of: "Architecture review")! + 1)
        XCTAssertEqual(names.firstIndex(of: "Printer brief"), names.firstIndex(of: "Ship issue 12")! + 1)
        XCTAssertEqual(opened.first { $0.id == appendix.id }?.depth, 3)
        XCTAssertEqual(opened.first { $0.id == brief.id }?.kind, .document)
    }

    func testAFolderAskedOpenUnderAClosedOneStaysHidden() {
        let (tree, ids, folders) = world()
        let shown = rows(tree, folders: folders, open: [ids["Editorial desk"]!])
        XCTAssertEqual(shown.map(\.name), ["Newsletter", "Home"])
        XCTAssertEqual(shown.map(\.isOpen), [false, false])
    }

    /// On a large vault with every row open, each count is the plain one: everything not closed
    /// below an area or a folder, and the open to-dos inside a project, linked ones included.
    func testTheCountsOnALargeVaultMatchAPlainCount() throws {
        let tree = LargeVault.tree()
        let folders = Set(tree.buds.filter { !$0.isTodo && !tree.children(of: $0.id).isEmpty }.map(\.id))
        let shown = rows(tree, folders: folders, open: Set(tree.buds.map(\.id)))
        XCTAssertGreaterThan(shown.count, 1_300)
        func plainHeld(_ id: UUID) -> Int {
            tree.buds.filter { $0.parent == id && !$0.isDone }.reduce(0) { $0 + 1 + plainHeld($1.id) }
        }
        func plainOpenInside(_ id: UUID) -> Int {
            let titles = TitleIndex(buds: tree.buds)
            let children = tree.buds.filter { $0.parent == id && $0.isTodo }
            let linked = tree.linkedTodos(of: id, index: titles).filter { bud in !children.contains { $0.id == bud.id } }
            return (children + linked).filter { $0.state == .open }.count
        }
        var checked = 0
        for row in shown {
            switch row.kind {
            case .area, .folder:
                let n = plainHeld(row.id)
                XCTAssertEqual(row.count, n == 0 ? nil : "\(n)", row.name)
            case .project:
                let n = plainOpenInside(row.id)
                XCTAssertEqual(row.count, n == 0 ? nil : (n == 1 ? "1 to-do" : "\(n) to-dos"), row.name)
            case .document:
                XCTAssertNil(row.count)
            }
            checked += row.kind == .document ? 0 : 1
        }
        XCTAssertGreaterThan(checked, 20)
        let plan = try XCTUnwrap(shown.first { $0.name == "Plan launch the newsletter" })
        XCTAssertEqual(plan.count, "5 to-dos", "three steps open and two issue to-dos linked")
    }
}
