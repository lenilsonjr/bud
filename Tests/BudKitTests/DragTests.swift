import XCTest
@testable import BudKit

/// What each place of the day face does with a bud dropped on it, as `BudDrag` tells it from the
/// tree: Today plans, an area or a folder moves, the Archive closes and files, a project's board
/// closes and reopens, and anything that would change nothing is turned down.
final class DragTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// 30 November 2026, a Monday, at 14:32.
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14, minute: 32))!
    }

    private var today: Date { calendar.startOfDay(for: now) }

    private func action(_ id: UUID, on target: BudDropTarget, in tree: Tree) -> BudDropAction? {
        BudDrag.action(for: id, on: target, in: tree, today: today, calendar: calendar)
    }

    private func tree() -> Tree {
        var tree = Tree.seedAsMade(now: now)
        for bud in tree.buds { tree.setWhen(bud.id, nil) }
        return tree
    }

    private func bud(_ text: String, in tree: Tree) throws -> Bud {
        try XCTUnwrap(tree.buds.first { $0.text == text })
    }

    // MARK: Today

    func testTodayPlansAnOpenToDo() throws {
        let tree = tree()
        let shortlist = try bud("Shortlist three candidates", in: tree)
        XCTAssertEqual(action(shortlist.id, on: .today, in: tree), .planToday)
        XCTAssertTrue(BudDrag.offersToday(shortlist.id, in: tree, today: today, calendar: calendar))
    }

    func testTodayPlansAToDoLeftFromAnEarlierDay() throws {
        var tree = tree()
        let shortlist = try bud("Shortlist three candidates", in: tree)
        tree.setWhen(shortlist.id, calendar.date(byAdding: .day, value: -2, to: today))
        XCTAssertEqual(action(shortlist.id, on: .today, in: tree), .planToday)
    }

    func testTodayTurnsDownWhatIsOnTheListAlready() throws {
        var tree = tree()
        let shortlist = try bud("Shortlist three candidates", in: tree)
        tree.setWhen(shortlist.id, today)
        XCTAssertNil(action(shortlist.id, on: .today, in: tree))
        XCTAssertFalse(BudDrag.offersToday(shortlist.id, in: tree, today: today, calendar: calendar))
    }

    func testABlockFromTodaysCalendarComesBackWithoutItsTimeByADragOnly() throws {
        var tree = tree()
        let walk = try bud("A walk before the first meeting", in: tree)
        tree.setWhen(walk.id, calendar.date(bySettingHour: 9, minute: 0, second: 0, of: today))
        XCTAssertEqual(action(walk.id, on: .today, in: tree), .unschedule)
        XCTAssertFalse(BudDrag.offersToday(walk.id, in: tree, today: today, calendar: calendar))
    }

    func testTodayTurnsDownAreasProjectsNotesDoneToDosAndUnknownIds() throws {
        var tree = tree()
        let roadmap = try bud("Q4 roadmap", in: tree)
        let name = try bud("Pick a name", in: tree)
        let design = try bud("Design notes", in: tree)
        let shortlist = try bud("Shortlist three candidates", in: tree)
        tree.close(shortlist.id, cascade: false)
        XCTAssertNil(action(roadmap.id, on: .today, in: tree), "an area")
        XCTAssertNil(action(name.id, on: .today, in: tree), "a project")
        XCTAssertNil(action(design.id, on: .today, in: tree), "a note")
        XCTAssertNil(action(shortlist.id, on: .today, in: tree), "done")
        XCTAssertNil(action(UUID(), on: .today, in: tree))
        for id in [roadmap.id, name.id, design.id, shortlist.id] {
            XCTAssertFalse(BudDrag.offersToday(id, in: tree, today: today, calendar: calendar))
        }
    }

    // MARK: areas and folders

    func testAnAreaOrAFolderMovesTheBudUnderIt() throws {
        let tree = tree()
        let roadmap = try bud("Q4 roadmap", in: tree)
        let design = try bud("Design notes", in: tree)
        let name = try bud("Pick a name", in: tree)
        XCTAssertEqual(action(name.id, on: .into(roadmap.id), in: tree), .move(under: roadmap.id))
        XCTAssertEqual(action(name.id, on: .into(design.id), in: tree), .move(under: design.id))
    }

    func testAFolderTurnsDownItsOwnChildItselfAndItsAncestors() throws {
        let tree = tree()
        let newsletter = try bud("Launch the newsletter", in: tree)
        let name = try bud("Pick a name", in: tree)
        let shortlist = try bud("Shortlist three candidates", in: tree)
        XCTAssertNil(action(name.id, on: .into(newsletter.id), in: tree), "already there")
        XCTAssertNil(action(name.id, on: .into(name.id), in: tree), "itself")
        XCTAssertNil(action(newsletter.id, on: .into(shortlist.id), in: tree), "under its own branch")
        XCTAssertNil(action(name.id, on: .into(UUID()), in: tree), "a place that is gone")
    }

    // MARK: the Archive

    func testTheArchiveClosesAndFilesAToDo() throws {
        var tree = tree()
        let name = try bud("Pick a name", in: tree)
        let roadmap = try bud("Q4 roadmap", in: tree)
        XCTAssertEqual(action(name.id, on: .archive, in: tree), .archive)
        XCTAssertEqual(action(roadmap.id, on: .archive, in: tree), .archive)
        tree.close(roadmap.id, cascade: true)
        XCTAssertNil(action(roadmap.id, on: .archive, in: tree), "a finished chapter already")
    }

    func testTheArchiveTurnsDownANote() throws {
        let tree = tree()
        let design = try bud("Design notes", in: tree)
        XCTAssertNil(action(design.id, on: .archive, in: tree))
    }

    // MARK: a project's board

    func testDoneClosesAndOpenReopensAToDoOfTheProject() throws {
        var tree = tree()
        let newsletter = try bud("Launch the newsletter", in: tree)
        let sender = try bud("Set up the sender", in: tree)
        XCTAssertEqual(action(sender.id, on: .board(project: newsletter.id, done: true), in: tree), .close)
        XCTAssertNil(action(sender.id, on: .board(project: newsletter.id, done: false), in: tree), "open already")
        tree.close(sender.id, cascade: true)
        XCTAssertEqual(action(sender.id, on: .board(project: newsletter.id, done: false), in: tree), .reopen)
        XCTAssertNil(action(sender.id, on: .board(project: newsletter.id, done: true), in: tree), "done already")
    }

    func testABoardTurnsDownAToDoFromElsewhere() throws {
        let tree = tree()
        let newsletter = try bud("Launch the newsletter", in: tree)
        let review = try bud("Review the onboarding flow", in: tree)
        XCTAssertNil(action(review.id, on: .board(project: newsletter.id, done: true), in: tree))
    }

    // MARK: an area's page takes buds and files through one drop

    func testAnAreaPageReadsABudIdAndAFileAddress() throws {
        let id = UUID()
        XCTAssertEqual(PageDropItem(id.uuidString), .bud(id))
        XCTAssertEqual(PageDropItem("file:///tmp/Flyer.pdf"), .file(URL(fileURLWithPath: "/tmp/Flyer.pdf")))
        XCTAssertNil(PageDropItem("https://example.com/flyer"))
        XCTAssertNil(PageDropItem("Pick a name"))
    }

    func testBudsAndFilesDroppedTogetherBothLand() throws {
        let one = UUID(), two = UUID()
        let file = URL(fileURLWithPath: "/tmp/Flyer.pdf")
        let split = PageDropItem.split([.bud(one), .file(file), .bud(two)])
        XCTAssertEqual(split.buds, [one, two])
        XCTAssertEqual(split.files, [file])
    }
}
