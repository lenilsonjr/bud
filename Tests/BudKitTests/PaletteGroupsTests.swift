import XCTest
@testable import BudKit

/// Go anywhere with nothing typed: the groups and the ring of recent pages.
extension SearcherTests {
    private func world() -> (Tree, Bud, Bud, Bud) {
        let letter = Bud(text: "Newsletter", order: 0, emoji: "📰")
        let handbook = Bud(text: "Handbook", parent: letter.id, order: 0)
        let roles = Bud(text: "Who does what", parent: handbook.id, order: 0)
        let open = (0..<2).map { Bud(text: "Step \($0)", state: .open, parent: handbook.id, order: Double($0 + 1)) }
        let done = Bud(text: "Done step", state: .done, parent: handbook.id, order: 9)
        var tree = Tree(buds: [letter, handbook, roles, done] + open)
        for n in 1...5 { _ = tree.add("Capture \(n)", todo: false, under: inboxID) }
        for n in 1...4 {
            let gone = tree.add("Scrap \(n)", todo: false, under: letter.id)
            _ = tree.trash(gone.id)
        }
        return (tree, letter, handbook, roles)
    }

    func testAnEmptyQueryListsTheFourGroupsInOrderWithTheirCounts() {
        let (tree, letter, _, roles) = world()
        let waiting = SavedView(name: "Waiting on others", filters: [.open, .tag("waiting")], saved: Date(timeIntervalSince1970: 0))
        let github = SavedView(name: "From GitHub", filters: [.open, .linked(.github)], saved: Date(timeIntervalSince1970: 86_400))
        let sections = PaletteGroups.sections(tree: tree, views: [waiting, github], recent: [roles.id, letter.id])
        XCTAssertEqual(sections.map(\.title), ["Places", "Views", "Saved views", "Recent"])
        XCTAssertEqual(sections[0].entries.map(\.title), ["Inbox", "Everything", "Archive", "Trash"])
        XCTAssertEqual(sections[0].entries.map(\.detail), ["5 to file", nil, nil, "4"])
        XCTAssertEqual(sections[1].entries.map(\.title), ["Today", "To-dos", "Pinned"])
        XCTAssertEqual(sections[1].entries.map(\.detail), [nil, "2 open", nil])
        XCTAssertEqual(sections[2].entries.map(\.title), ["Waiting on others", "From GitHub"])
        XCTAssertEqual(sections[2].entries.map(\.detail), ["#waiting", "from github"])
        XCTAssertEqual(sections[2].entries.first?.target, .savedView(waiting.id))
        XCTAssertEqual(sections[3].entries.map(\.title), ["Who does what", "Newsletter"])
        XCTAssertEqual(sections[3].entries.map(\.detail), ["Newsletter › Handbook", nil])
    }

    func testAGroupWithNothingInItIsLeftOutAndAnEmptyPlaceHasNoCount() {
        let sections = PaletteGroups.sections(tree: Tree(), views: [], recent: [])
        XCTAssertEqual(sections.map(\.title), ["Places", "Views"])
        XCTAssertEqual(sections[0].entries.map(\.detail), [nil, nil, nil, nil])
    }

    func testRecentSkipsPagesThatAreGoneOrInTheInboxAndListsAFew() {
        let (tree, letter, handbook, roles) = world()
        let capture = tree.children(of: inboxID)[0]
        let sections = PaletteGroups.sections(tree: tree, views: [], recent: [UUID(), capture.id, roles.id, rootID, handbook.id])
        XCTAssertEqual(sections.last?.entries.map(\.title), ["Who does what", "Handbook"])
        var ring: [UUID] = []
        for id in [letter.id, handbook.id, letter.id] { ring = PaletteGroups.recording(id, in: ring) }
        XCTAssertEqual(ring, [letter.id, handbook.id], "a page opened again moves to the front, once")
        let many = (0..<20).reduce([UUID]()) { ring, _ in PaletteGroups.recording(UUID(), in: ring) }
        XCTAssertEqual(many.count, 12)
    }

    func testAViewThatAsksOnlyForOpenToDosSaysSo() {
        let view = SavedView(name: "All open", filters: [.open], saved: Date())
        XCTAssertEqual(view.summary, "open")
        XCTAssertEqual(SavedView(name: "Mixed", filters: [.pinned, .tag("home"), .open], saved: Date()).summary, "pinned · #home")
    }
}
