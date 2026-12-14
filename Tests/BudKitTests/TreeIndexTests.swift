import XCTest
@testable import BudKit

/// The tree's lookups read an index built once per tree; each answer must be the one a plain
/// walk over `buds` gives, on a large vault, before and after every change.
final class TreeIndexTests: XCTestCase {
    // MARK: The plain answers

    /// Numbered first in their numbers, then by name folded for case and diacritics and read
    /// as the Finder does, then by id.
    private func plainSiblingOrder(_ a: Bud, _ b: Bud) -> Bool {
        if (a.order ?? .infinity) != (b.order ?? .infinity) { return (a.order ?? .infinity) < (b.order ?? .infinity) }
        let fold = { (bud: Bud) in bud.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let names = fold(a).localizedStandardCompare(fold(b))
        return names == .orderedSame ? a.id.uuidString < b.id.uuidString : names == .orderedAscending
    }

    private func plainChildren(_ tree: Tree, _ id: UUID) -> [Bud] {
        tree.buds.filter { $0.parent == id }.sorted(by: plainSiblingOrder)
    }

    private func plainBud(_ tree: Tree, _ id: UUID) -> Bud? {
        tree.buds.first { $0.id == id }
    }

    private func plainAncestors(_ tree: Tree, _ id: UUID) -> [UUID] {
        var out: [UUID] = []
        var cursor = id
        while ![rootID, inboxID, warehouseID].contains(cursor) {
            let up = plainBud(tree, cursor)?.parent ?? rootID
            guard !out.contains(up), up != id else { break }
            out.append(up)
            cursor = up
        }
        return out
    }

    /// Reading order, each bud before its children, from a grouping read for this walk alone.
    private func plainWalk(_ tree: Tree, _ id: UUID) -> [Bud] {
        let grouped = Dictionary(grouping: tree.buds, by: \.parent)
            .mapValues { $0.sorted(by: plainSiblingOrder) }
        var out: [Bud] = []
        func visit(_ parent: UUID) {
            for child in grouped[parent] ?? [] {
                out.append(child)
                visit(child.id)
            }
        }
        visit(id)
        return out
    }

    private func plainOutline(_ tree: Tree, expanded: Set<UUID>) -> [Tree.OutlineRow] {
        var rows: [Tree.OutlineRow] = []
        func visit(_ id: UUID, depth: Int) {
            for child in plainChildren(tree, id) {
                rows.append(Tree.OutlineRow(id: child.id, depth: depth))
                if expanded.contains(child.id) { visit(child.id, depth: depth + 1) }
            }
        }
        visit(rootID, depth: 0)
        return rows
    }

    /// Every lookup on a sample of the tree's buds, the roots and an id it does not hold.
    private func assertMatches(_ tree: Tree, _ step: String, file: StaticString = #filePath, line: UInt = #line) {
        let sample = [rootID, inboxID, warehouseID, UUID()] + stride(from: 0, to: tree.buds.count, by: 41).map { tree.buds[$0].id }
        let areas = plainChildren(tree, rootID).map(\.id)
        for id in sample {
            XCTAssertEqual(tree.bud(id), plainBud(tree, id), "bud, \(step)", file: file, line: line)
            XCTAssertEqual(tree.children(of: id), plainChildren(tree, id), "children, \(step)", file: file, line: line)
            XCTAssertEqual(tree.hasChildren(id), !plainChildren(tree, id).isEmpty, "hasChildren, \(step)", file: file, line: line)
            XCTAssertEqual(tree.ancestors(of: id), plainAncestors(tree, id), "ancestors, \(step)", file: file, line: line)
            XCTAssertEqual(tree.title(of: id), [rootID, inboxID, warehouseID].contains(id) ? tree.title(of: id) : plainBud(tree, id)?.text ?? "")
        }
        for id in areas.prefix(4) + sample.prefix(8) {
            let walked = plainWalk(tree, id)
            XCTAssertEqual(tree.walk(under: id), walked, "walk, \(step)", file: file, line: line)
            XCTAssertEqual(Set(tree.descendants(of: id)), Set(walked.map(\.id)), "descendants, \(step)", file: file, line: line)
            XCTAssertEqual(tree.descendants(of: id).count, walked.count, "descendants once each, \(step)", file: file, line: line)
            XCTAssertEqual(tree.openCount(under: id), walked.filter { $0.state == .open }.count, "openCount, \(step)", file: file, line: line)
        }
        let expanded = Set(areas.prefix(3) + sample.suffix(5))
        XCTAssertEqual(tree.outline(expanded: expanded), plainOutline(tree, expanded: expanded), "outline, \(step)", file: file, line: line)
    }

    func testEveryLookupMatchesAPlainWalkBeforeAndAfterEachChange() throws {
        var tree = LargeVault.tree()
        XCTAssertGreaterThan(tree.buds.count, 1_900)
        assertMatches(tree, "as made")
        let areas = tree.children(of: rootID)
        let issues = try XCTUnwrap(tree.children(of: areas[0].id).first { $0.text == "Issue notes" })
        let note = tree.children(of: issues.id)[30]

        XCTAssertTrue(tree.move(note.id, under: areas[3].id))
        assertMatches(tree, "after a move")
        tree.update(note.id, text: "Issue notes, moved", todo: true)
        assertMatches(tree, "after a rename")
        let branch = tree.trash(areas[2].id)
        XCTAssertFalse(branch.isEmpty)
        assertMatches(tree, "after a trash")
        tree.restore(areas[2].id)
        assertMatches(tree, "after a restore")
        tree.add("A new letter", todo: true, under: issues.id)
        assertMatches(tree, "after an add")
        tree.reorder(tree.children(of: areas[1].id).map(\.id).reversed(), under: areas[1].id)
        assertMatches(tree, "after a reorder")
        tree.close(areas[4].id, cascade: true)
        assertMatches(tree, "after a close")
        tree.remove(areas[5].id)
        assertMatches(tree, "after a remove")
        tree.buds[7].parent = areas[6].id
        assertMatches(tree, "after a bud changed in place")
    }

    func testACopyKeepsItsOwnLookupsWhenTheOtherChanges() {
        let tree = LargeVault.tree()
        let area = tree.children(of: rootID)[0]
        var copy = tree
        copy.add("Only in the copy", todo: false, under: area.id)
        XCTAssertFalse(tree.children(of: area.id).contains { $0.text == "Only in the copy" })
        XCTAssertTrue(copy.children(of: area.id).contains { $0.text == "Only in the copy" })
    }

    func testTheLookupsStayOutOfEqualityAndTheFile() throws {
        let tree = LargeVault.tree()
        let fresh = Tree(buds: tree.buds, trashed: tree.trashed)
        _ = tree.children(of: rootID)
        XCTAssertEqual(tree, fresh)
        let data = try JSONEncoder().encode(tree)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["buds", "trashed"])
        XCTAssertEqual(try JSONDecoder().decode(Tree.self, from: data), tree)
    }
}
