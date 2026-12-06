import XCTest
@testable import BudKit

/// A finished chapter's close survives every way out of the Archive and back.
final class ChapterClosesTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_793_500_000)
    private let today = Date(timeIntervalSince1970: 1_793_700_000)

    /// Home, an open area, and a chapter that left it on `day`.
    private func world() -> (tree: Tree, home: UUID, chapter: UUID) {
        var t = Tree()
        let home = t.add("Home", todo: false, under: rootID)
        let chapter = t.add("Move the press to the new studio", todo: true, under: rootID)
        _ = t.close(chapter.id, cascade: false)
        t.setClosed(chapter.id, day, from: home.id)
        return (t, home.id, chapter.id)
    }

    private func close(of id: UUID, in tree: Tree) -> ChapterCloses.Close? {
        tree.bud(id).map { ChapterCloses.Close(closed: $0.closed, area: $0.closedFrom) }
    }

    func testAMoveOffTheTopLevelAndItsUndoKeepTheDayAndTheArea() {
        var (tree, home, chapter) = world()
        var closes = ChapterCloses()
        _ = tree.move(chapter, under: home)
        XCTAssertTrue(closes.lift(chapter, in: &tree))
        XCTAssertEqual(close(of: chapter, in: tree), ChapterCloses.Close(closed: nil, area: nil))
        // Undo: back at the top level, still done.
        _ = tree.move(chapter, under: rootID)
        XCTAssertTrue(closes.land(chapter, in: &tree, fresh: .init(closed: today, area: nil)))
        XCTAssertEqual(close(of: chapter, in: tree), ChapterCloses.Close(closed: day, area: home))
    }

    func testClosingAgainRestoresTheCloseAReopenTookOff() {
        var (tree, home, chapter) = world()
        var closes = ChapterCloses()
        tree.reopen([chapter])
        closes.lift(chapter, in: &tree)
        _ = tree.close(chapter, cascade: false)
        closes.land(chapter, in: &tree, fresh: .init(closed: today, area: nil))
        XCTAssertEqual(close(of: chapter, in: tree), ChapterCloses.Close(closed: day, area: home))
    }

    func testAChapterThatStillCarriesItsCloseKeepsIt() {
        var (tree, home, chapter) = world()
        var closes = ChapterCloses()
        XCTAssertFalse(closes.land(chapter, in: &tree, fresh: .init(closed: today, area: nil)), "Nothing to write")
        XCTAssertEqual(close(of: chapter, in: tree), ChapterCloses.Close(closed: day, area: home))
    }

    func testANewChapterGetsTodayAndFilingRenewsTheClose() {
        var (tree, home, chapter) = world()
        var closes = ChapterCloses()
        let fresh = tree.add("Paint the shop sign", todo: true, under: rootID)
        _ = tree.close(fresh.id, cascade: false)
        XCTAssertTrue(closes.land(fresh.id, in: &tree, fresh: .init(closed: today, area: nil)))
        XCTAssertEqual(close(of: fresh.id, in: tree), ChapterCloses.Close(closed: today, area: nil))

        tree.reopen([chapter])
        closes.lift(chapter, in: &tree)
        _ = tree.close(chapter, cascade: false)
        closes.land(chapter, in: &tree, fresh: .init(closed: today, area: home), renew: true)
        XCTAssertEqual(close(of: chapter, in: tree), ChapterCloses.Close(closed: today, area: home))
        // What was lifted is gone: closing once more keeps the renewed close.
        closes.land(chapter, in: &tree, fresh: .init(closed: nil, area: nil))
        XCTAssertEqual(close(of: chapter, in: tree), ChapterCloses.Close(closed: today, area: home))
    }

    func testNothingToLiftChangesNothing() {
        var tree = Tree()
        let area = tree.add("Home", todo: false, under: rootID)
        var closes = ChapterCloses()
        XCTAssertFalse(closes.lift(area.id, in: &tree))
    }
}
