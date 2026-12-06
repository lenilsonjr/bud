import XCTest
@testable import BudKit

final class ViewFilterTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_000_000)
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.locale = Locale(identifier: "en_GB")
        return c
    }

    /// Two areas and a closed one: open, done, tagged, pinned, due, linked and nested to-dos.
    private func world() -> (Tree, [String: UUID]) {
        let letter = Bud(text: "Newsletter", order: 0, emoji: "📰")
        let home = Bud(text: "Home", order: 1, emoji: "🏡")
        let closed = Bud(text: "Old zine", state: .done, order: 2)
        let issue = Bud(text: "Issue 12", parent: letter.id, order: 0)
        let draft = Bud(text: "Draft the intro", state: .open, parent: issue.id, order: 0, tags: ["waiting"])
        let send = Bud(text: "Send the proofs", state: .open, parent: issue.id, order: 1, due: now, pinned: true)
        let sent = Bud(text: "Book the printer", state: .done, parent: issue.id, order: 2, body: "#waiting")
        let launch = Bud(text: "Launch the archive", state: .open, parent: letter.id, order: 1)
        let step = Bud(text: "Pick a name", state: .open, parent: launch.id, order: 0, tags: ["waiting/print"])
        let review = Bud(
            text: "Review the pull request", state: .open, parent: letter.id, order: 2,
            body: "https://github.com/masthead/site/pull/482")
        let boiler = Bud(text: "Call about the boiler", state: .open, parent: home.id, order: 0, due: now.addingTimeInterval(86_400 * 3))
        let leftover = Bud(text: "Return the keys", state: .open, parent: closed.id, order: 0)
        let buds = [letter, home, closed, issue, draft, send, sent, launch, step, review, boiler, leftover]
        let ids = Dictionary(uniqueKeysWithValues: buds.map { ($0.text, $0.id) })
        return (Tree(buds: buds), ids)
    }

    private func titles(_ query: ViewQuery, _ tree: Tree) -> [String] {
        query.todos(in: tree, now: now, calendar: calendar).map(\.text)
    }

    func testOpenToDosAloneFindsEveryOpenToDo() {
        let (tree, _) = world()
        XCTAssertEqual(titles(ViewQuery([.open]), tree), [
            "Draft the intro", "Send the proofs", "Launch the archive", "Pick a name", "Review the pull request",
            "Call about the boiler", "Return the keys",
        ])
    }

    func testATagChipNarrowsToTheTagAndTheTagsUnderIt() {
        let (tree, _) = world()
        XCTAssertEqual(titles(ViewQuery([.open, .tag("waiting")]), tree), ["Draft the intro", "Pick a name"])
        XCTAssertEqual(titles(ViewQuery([.open, .tag("WAITING")]), tree), ["Draft the intro", "Pick a name"], "in any case")
        XCTAssertEqual(titles(ViewQuery([.done, .tag("waiting")]), tree), ["Book the printer"], "a body tag counts")
        XCTAssertEqual(titles(ViewQuery([.tag("waiting")]), tree), ["Draft the intro", "Book the printer", "Pick a name"])
    }

    func testOpenAndDoneTogetherAskForEither() {
        let (tree, _) = world()
        XCTAssertEqual(titles(ViewQuery([.open, .done, .tag("waiting")]), tree), titles(ViewQuery([.tag("waiting")]), tree))
    }

    func testDueTodayPinnedAndFromGitHubNarrow() {
        let (tree, _) = world()
        XCTAssertEqual(titles(ViewQuery([.open, .dueToday]), tree), ["Send the proofs"])
        XCTAssertEqual(titles(ViewQuery([.open, .pinned]), tree), ["Send the proofs"])
        XCTAssertEqual(titles(ViewQuery([.open, .linked(.github)]), tree), ["Review the pull request"])
        XCTAssertEqual(titles(ViewQuery([.open, .linked(.linear)]), tree), [])
        XCTAssertEqual(titles(ViewQuery([.open, .other("someday")]), tree), [], "a chip from a newer build matches nothing")
    }

    func testAnAreaThatIsAToDoIsNoneOfTheViewsToDos() {
        let area = Bud(text: "Launch the newsletter", state: .open, order: 0)
        let step = Bud(text: "Pick a name", state: .open, parent: area.id, order: 0)
        let tree = Tree(buds: [area, step])
        XCTAssertEqual(titles(ViewQuery([.open]), tree), ["Pick a name"])
        XCTAssertEqual(ViewQuery([.open]).groups(in: tree, now: now, calendar: calendar).first?.todos, [step.id])
    }

    func testGroupsFollowTheAreasAndLeaveANestedMatchToItsRow() {
        let (tree, ids) = world()
        let groups = ViewQuery([.open]).groups(in: tree, now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.title), ["📰 Newsletter", "🏡 Home", "In no area"])
        XCTAssertEqual(groups[0].todos, [ids["Draft the intro"]!, ids["Send the proofs"]!, ids["Launch the archive"]!, ids["Review the pull request"]!])
        XCTAssertEqual(groups[2].todos, [ids["Return the keys"]!], "a closed area is no group of its own")
        let tagged = ViewQuery([.open, .tag("waiting")]).groups(in: tree, now: now, calendar: calendar)
        XCTAssertEqual(tagged.first?.todos, [ids["Draft the intro"]!, ids["Pick a name"]!], "its holder did not match, so it shows")
    }

    func testTheHeadCountsAndNeverRestatesTheChips() {
        XCTAssertEqual(ViewText.todos(count: 14, filters: [.open]), ViewHeadText(eyebrow: "VIEW", title: "To-dos", line: "14 open to-dos"))
        XCTAssertEqual(ViewText.todos(count: 1, filters: [.open, .tag("waiting")]).line, "1 open to-do")
        XCTAssertEqual(ViewText.todos(count: 3, filters: [.done]).line, "3 done")
        XCTAssertEqual(ViewText.todos(count: 5, filters: [.pinned]).line, "5 to-dos")
        XCTAssertNil(ViewText.todos(count: 0, filters: [.open]).line)
        XCTAssertNil(ViewText.everything.line)
        XCTAssertEqual(ViewText.everything.eyebrow, "PLACE")
    }

    func testTheChipsOfferedAreTheFixedOnesAndEachTagAToDoCarries() {
        let (tree, _) = world()
        XCTAssertEqual(ViewFilter.offered(in: tree).map(\.label), [
            "Open to-dos", "Due today", "Pinned", "#waiting", "#waiting/print", "From GitHub", "Done",
        ])
        XCTAssertTrue(ViewFilter.offered(in: tree, on: [.tag("gone")]).contains(.tag("gone")), "a chip on stays offered")
        XCTAssertEqual(ViewFilter.toggling(.open, in: [.open, .pinned]), [.pinned])
        XCTAssertEqual(ViewFilter.toggling(.open, in: [.tag("waiting")]), [.open, .tag("waiting")])
    }

    func testAChipRoundTripsThroughItsKey() {
        let chips: [ViewFilter] = [.open, .dueToday, .pinned, .tag("waiting"), .linked(.github), .done, .other("later")]
        for chip in chips { XCTAssertEqual(ViewFilter(key: chip.key), chip) }
        XCTAssertEqual(ViewFilter(key: "#Waiting"), .tag("waiting"))
        XCTAssertEqual(ViewFilter(key: "from:gitlab"), .other("from:gitlab"))
    }

    func testASavedViewRoundTripsItsNameChipsAndDayThroughTheVault() async throws {
        let vault = MemoryVault(tree: Tree())
        let day = SavedView.savedDay(of: now, calendar: calendar)
        let view = SavedView(name: "Waiting on others", filters: [.tag("waiting"), .open], saved: day)
        try await vault.setShared(.views, view.id.uuidString, try XCTUnwrap(view.text))
        let stored = try await vault.shared(.views)
        let read = SavedView.read(stored)
        XCTAssertEqual(read, [view])
        XCTAssertEqual(read.first?.filters, [.open, .tag("waiting")])
        XCTAssertEqual(read.first?.summary, "#waiting")
        XCTAssertEqual(ViewText.saved(view, calendar: calendar).line, "Saved \(ViewText.savedDay(day, calendar: calendar))")
        let lenses = try await vault.shared(.lenses)
        XCTAssertTrue(lenses.isEmpty, "a view is not a lens")
    }

    func testTheVaultTextIsSortedAndAnUnreadableEntryIsSkipped() throws {
        var c = DateComponents()
        (c.year, c.month, c.day) = (2026, 11, 12)
        let day = SavedView.savedDay(of: calendar.date(from: c)!, calendar: calendar)
        let view = SavedView(id: UUID(uuidString: "6F1E1D2A-0000-4000-8000-000000000001")!, name: "From GitHub", filters: [.open, .linked(.github)], saved: day)
        XCTAssertEqual(view.text, #"{"filters":["open","from:github"],"name":"From GitHub","saved":"2026-11-12"}"#)
        XCTAssertEqual(ViewText.savedDay(day, calendar: calendar), "12 Nov")
        XCTAssertEqual(view.summary, "from github")
        let read = SavedView.read([view.id.uuidString: view.text!, "not-an-id": view.text!, UUID().uuidString: "nonsense"])
        XCTAssertEqual(read, [view])
    }

    func testAViewSavedOnABuddhistOrJapaneseCalendarKeepsTheGregorianDay() throws {
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour) = (2026, 11, 12, 10)
        let moment = try XCTUnwrap(calendar.date(from: c))
        for id in [Calendar.Identifier.buddhist, .japanese] {
            var device = Calendar(identifier: id)
            device.timeZone = TimeZone(identifier: "Asia/Tokyo")!
            let view = SavedView(name: "Waiting", filters: [.open], saved: SavedView.savedDay(of: moment, calendar: device))
            XCTAssertEqual(view.text, #"{"filters":["open"],"name":"Waiting","saved":"2026-11-12"}"#, "\(id)")
        }
    }

    func testAViewSavedLateInTheEveningKeepsThatEveningsDay() {
        var east = Calendar(identifier: .gregorian)
        east.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        east.locale = Locale(identifier: "en_GB")
        var c = DateComponents()
        (c.year, c.month, c.day, c.hour) = (2026, 11, 12, 23)
        let late = east.date(from: c)!
        XCTAssertEqual(ViewText.savedDay(SavedView.savedDay(of: late, calendar: east), calendar: east), "12 Nov")
    }
}
