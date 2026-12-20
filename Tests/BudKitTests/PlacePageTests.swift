import XCTest
@testable import BudKit

/// The words of the place pages: the shared head of the Inbox, the Trash and the Archive, a
/// capture's line, a trashed branch's crumb, and the Archive row's menu.
final class PlacePageTests: XCTestCase {
    func testEveryPlaceDrawsTheSharedHeadWithItsEyebrowTitleAndCount() {
        let inbox = PlaceText.inbox(count: 5)
        XCTAssertEqual(inbox.eyebrow, "PLACE")
        XCTAssertEqual(inbox.title, "Inbox")
        XCTAssertEqual(inbox.line, "5 captures")

        let trash = PlaceText.trash(count: 4)
        XCTAssertEqual(trash.eyebrow, "PLACE")
        XCTAssertEqual(trash.title, "Trash")
        XCTAssertEqual(trash.line, "4 buds")

        let archive = PlaceText.archive(chapters: 6)
        XCTAssertEqual(archive.eyebrow, "PLACE")
        XCTAssertEqual(archive.title, "Archive")
        XCTAssertEqual(archive.line, "6 finished chapters")
    }

    func testOneIsSingularAndAnEmptyPlaceHasNoCountButOneShortSentence() {
        XCTAssertEqual(PlaceText.inbox(count: 1).line, "1 capture")
        XCTAssertEqual(PlaceText.archive(chapters: 1).line, "1 finished chapter")
        XCTAssertEqual(PlaceText.trash(count: 1).line, "1 bud")
        XCTAssertNil(PlaceText.inbox(count: 0).line)
        XCTAssertNil(PlaceText.trash(count: 0).line)
        XCTAssertNil(PlaceText.archive(chapters: 0).line)
        XCTAssertEqual(PlaceText.inboxEmpty, "Nothing in the Inbox.")
        XCTAssertEqual(PlaceText.trashEmpty, "The Trash is empty.")
        XCTAssertEqual(PlaceText.archiveEmpty, "No finished chapters yet.")
    }

    func testACaptureSaysWhereItCameFromAndWhen() {
        XCTAssertEqual(PlaceText.captureCaption(source: "iphone", time: "09:14"), "from iPhone · 09:14")
        XCTAssertEqual(PlaceText.captureCaption(source: "mac", time: "08:10"), "from Mac · 08:10")
        XCTAssertEqual(PlaceText.captureCaption(source: "tv", time: "08:10"), "from TV · 08:10")
        XCTAssertEqual(PlaceText.captureCaption(source: "watch", time: "08:10"), "from Apple Watch · 08:10")
        XCTAssertEqual(CaptureSource.deviceName("share"), "share", "An unknown word reads as recorded")
        XCTAssertEqual(PlaceText.captureCaption(source: "ipad", time: "08:10"), "from iPad · 08:10")
        XCTAssertEqual(PlaceText.captureCaption(source: nil, time: "21:05"), "21:05")
    }

    func testACaptureIsMarkedByItsKind() {
        XCTAssertEqual(PlaceText.mark(of: Bud(text: "Ask the printer", state: .open, parent: inboxID)), .todo)
        XCTAssertEqual(PlaceText.mark(of: Bud(text: "https://example.com/issue/1", parent: inboxID)), .link)
        XCTAssertEqual(PlaceText.mark(of: Bud(text: "Reader letter", parent: inboxID, from: "mail:M12")), .mail)
        XCTAssertEqual(PlaceText.mark(of: Bud(text: "A recipe to try", parent: inboxID)), .note)
    }

    func testATrashedBranchShowsWhereItHung() throws {
        var t = Tree()
        let newsletter = t.add("Launch the newsletter", todo: false, under: rootID)
        let issues = t.add("Issues", todo: false, under: newsletter.id)
        let draft = t.add("Draft the welcome issue", todo: true, under: issues.id)
        t.trash(draft.id)
        t.trash(newsletter.id)
        let draftBranch = try XCTUnwrap(t.trashed.first { $0.id == draft.id })
        let threadBranch = try XCTUnwrap(t.trashed.first { $0.id == newsletter.id })
        XCTAssertNil(PlaceText.trashCrumb(threadBranch, in: t), "A thread hung from Everything")
        XCTAssertNil(PlaceText.trashCrumb(draftBranch, in: t), "Its place went to the Trash too")
        t.restore(newsletter.id)
        XCTAssertEqual(PlaceText.trashCrumb(draftBranch, in: t), "Launch the newsletter › Issues")
    }

    func testTheArchiveRowMenuOffersOpenReopenCopyLinkAndMoveToTrashInThatOrder() {
        let items = ArchiveMenuModel.items(area: "Home")
        XCTAssertEqual(items, [.open, .reopen(area: "Home"), .copyLink, .trash])
        XCTAssertEqual(items.map(\.label.title), ["Open", "Reopen in Home", "Copy link", "Move to Trash"])
        XCTAssertEqual(items.map { $0.command.map { Keys.key(for: $0).label } }, ["↩", "⇧⌘R", "⌘L", "⌘⌫"])
        XCTAssertEqual(ArchiveMenuModel.rows(items).map(\.dividerBefore), [false, false, false, true], "A line before Move to Trash")
        XCTAssertEqual(items.map(\.destructive), [false, false, false, true])
        XCTAssertEqual(ArchiveMenuModel.items(area: nil)[1].label.title, "Reopen", "No area recorded, none named")
    }

    func testTheArchiveRowMenuKeepsTheBudMenusOtherItemsBetweenItsOwnAndTrash() {
        let thread = Bud(text: "Spring issue", state: .done, order: 0)
        let tree = Tree(buds: [thread])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let budItems = BudMenuModel.items(
            for: thread.id, in: tree, kind: .area, at: BudMenuPlace(dayFace: true), today: Tree.stillNow, calendar: calendar)
        let items = ArchiveMenuModel.items(area: nil, budItems: budItems)
        XCTAssertEqual(Array(items.prefix(3)), [.open, .reopen(area: nil), .copyLink])
        XCTAssertEqual(items.last, .trash)
        let middle = items.dropFirst(3).dropLast()
        XCTAssertEqual(Array(middle), budItems.filter { ![.open, .openAsFile, .close, .reopen, .trash].contains($0) }.map(ArchiveMenuItem.bud))
        XCTAssertTrue(middle.contains(.bud(.rename)))
        XCTAssertTrue(middle.contains(.bud(.moveTo)))
        XCTAssertTrue(middle.contains(.bud(.tag)))
        XCTAssertEqual(items.filter { $0 == .trash }.count, 1, "Trash once, last")
        let rows = ArchiveMenuModel.rows(items)
        XCTAssertEqual(rows.indices.filter { rows[$0].dividerBefore }, [3, items.count - 1], "A line before the bud menu's group and before Trash")
        XCTAssertEqual(ArchiveMenuItem.bud(.moveTo).command, .moveTo)
        XCTAssertNil(ArchiveMenuItem.bud(.rename).command)
    }

    func testAFinishedChapterLineNamesWhatTheTreeRecords() {
        XCTAssertEqual(PlaceText.archiveCaption(area: "Home", closed: "2 Nov", inside: 2, compact: false), "Home · closed 2 Nov")
        XCTAssertEqual(PlaceText.archiveCaption(area: "Home", closed: "2 Nov", inside: 23, compact: true), "Home · 2 Nov · 23 inside")
        XCTAssertEqual(PlaceText.archiveCaption(area: nil, closed: nil, inside: 4, compact: true), "4 inside")
        XCTAssertEqual(PlaceText.archiveCaption(area: nil, closed: nil, inside: 4, compact: false), "")
    }

    func testCopyLinkCopiesTheLinkABodyWritesForTheBud() throws {
        var t = Tree()
        let spring = t.add("Spring issue", todo: true, under: rootID)
        XCTAssertEqual(PlaceText.link(to: try XCTUnwrap(t.bud(spring.id)), in: t), "[[Spring issue]]")
    }

    // MARK: a finished chapter's page

    private var british: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Home, an open area, and a finished chapter that left it on 2 Nov.
    private func chapterWorld() -> (tree: Tree, home: Bud, chapter: Bud) {
        var t = Tree()
        let home = t.add("Home", todo: false, under: rootID)
        let chapter = t.add("Move the press to the new studio", todo: true, under: rootID)
        let inside = t.add("Book the van", todo: true, under: chapter.id)
        _ = inside
        _ = t.close(chapter.id, cascade: true)
        let day = british.date(from: DateComponents(year: 2026, month: 11, day: 2))!
        t.setClosed(chapter.id, day, from: home.id)
        return (t, home, t.bud(chapter.id)!)
    }

    func testAFinishedChapterSaysTheDayItClosedAndOffersItsArea() throws {
        let world = chapterWorld()
        let page = try XCTUnwrap(ClosedChapter(id: world.chapter.id, in: world.tree, calendar: british))
        XCTAssertEqual(page.line, "Closed on 2 Nov.")
        XCTAssertEqual(page.button, "Reopen in Home")
        XCTAssertEqual(page.barNote, "Closed 2 Nov")
        XCTAssertEqual(page.area, world.home.id)
        let facts = PlaceText.archiveFacts(of: world.chapter, in: world.tree, calendar: british)
        XCTAssertEqual(facts.area, "Home")
        XCTAssertEqual(facts.closed, "2 Nov")
    }

    func testOnlyAFinishedChapterInTheArchiveHasTheBanner() throws {
        var world = chapterWorld()
        let inside = try XCTUnwrap(world.tree.children(of: world.chapter.id).first)
        XCTAssertNil(ClosedChapter(id: inside.id, in: world.tree, calendar: british), "A page inside the chapter")
        XCTAssertNil(ClosedChapter(id: world.home.id, in: world.tree, calendar: british), "An open area")
        let todo = world.tree.add("Order paper", todo: true, under: world.home.id)
        _ = world.tree.close(todo.id, cascade: false)
        XCTAssertNil(ClosedChapter(id: todo.id, in: world.tree, calendar: british), "A done to-do inside an area")
        world.tree.reopen([world.chapter.id])
        XCTAssertNil(ClosedChapter(id: world.chapter.id, in: world.tree, calendar: british), "Reopened, it is an area")
    }

    func testAChapterWithNoDayOrNoLiveAreaSaysLess() throws {
        var world = chapterWorld()
        world.home = world.tree.add("Home", todo: true, under: rootID)
        _ = world.tree.close(world.home.id, cascade: false)
        world.tree.setClosed(world.chapter.id, world.chapter.closed, from: world.home.id)
        let gone = try XCTUnwrap(ClosedChapter(id: world.chapter.id, in: world.tree, calendar: british))
        XCTAssertEqual(gone.button, "Reopen", "Its area is closed too")
        XCTAssertNil(gone.area)
        XCTAssertNil(PlaceText.archiveFacts(of: world.chapter, in: world.tree, calendar: british).area)
        world.tree.setClosed(world.chapter.id, nil, from: nil)
        let undated = try XCTUnwrap(ClosedChapter(id: world.chapter.id, in: world.tree, calendar: british))
        XCTAssertEqual(undated.line, "Closed.")
        XCTAssertEqual(undated.barNote, "Closed")
    }

    func testTheCloseTravelsThroughTheRecordsAndTheMemoryVault() async throws {
        let world = chapterWorld()
        let back = Tree(records: world.tree.records())
        XCTAssertEqual(back.bud(world.chapter.id)?.closed, world.chapter.closed)
        XCTAssertEqual(back.bud(world.chapter.id)?.closedFrom, world.home.id)

        let vault = MemoryVault(tree: world.tree)
        try await vault.setClosed(world.chapter.path, nil, from: nil)
        let cleared = await vault.tree.bud(world.chapter.id)
        XCTAssertNil(cleared?.closed)
        XCTAssertNil(cleared?.closedFrom)
        try await vault.setClosed(world.chapter.path, world.chapter.closed, from: world.home.path)
        let text = try await vault.text(world.chapter.path)
        XCTAssertTrue(text.contains("closed: 2026-11-02"), text)
        let filed = await vault.tree.bud(world.chapter.id)
        XCTAssertEqual(filed?.closedFrom, world.home.id)
    }
}

#if canImport(SwiftUI)
@MainActor
final class ClosedChapterStoreTests: XCTestCase {
    func testArchivingKeepsTheDayAndTheAreaAndReopeningTakesItBack() async throws {
        let store = BudStore(vault: MemoryVault(tree: Tree.seedAsMade()))
        await store.reload()
        let area = try XCTUnwrap(store.tree.children(of: rootID).first { !$0.isDone })
        let todo = try XCTUnwrap(store.add("Book the van", todo: true, under: area.id))
        await store.settle()

        store.archive(todo.id, cascade: false)
        await store.settle()
        let filed = try XCTUnwrap(store.tree.bud(todo.id))
        XCTAssertEqual(filed.parent, rootID)
        XCTAssertTrue(filed.isDone)
        XCTAssertEqual(filed.closed, store.today)
        XCTAssertEqual(filed.closedFrom, area.id)
        XCTAssertEqual(ClosedChapter(id: todo.id, in: store.tree, calendar: store.calendar)?.area, area.id)

        store.reopenFromArchive(todo.id)
        await store.settle()
        let back = try XCTUnwrap(store.tree.bud(todo.id))
        XCTAssertEqual(back.parent, area.id)
        XCTAssertFalse(back.isDone)
        XCTAssertNil(back.closed)
        XCTAssertNil(back.closedFrom)
    }

    func testATickReopensAChapterInItsAreaAndUndoingAMoveKeepsItsClose() async throws {
        let store = BudStore(vault: MemoryVault(tree: Tree.seedAsMade()))
        await store.reload()
        let area = try XCTUnwrap(store.tree.children(of: rootID).first { !$0.isDone })
        let todo = try XCTUnwrap(store.add("Book the van", todo: true, under: area.id))
        store.archive(todo.id, cascade: false)
        await store.settle()
        let day = store.tree.bud(todo.id)?.closed

        store.move(todo.id, under: area.id)
        XCTAssertNil(store.tree.bud(todo.id)?.closed)
        store.move(todo.id, under: rootID)
        await store.settle()
        XCTAssertEqual(store.tree.bud(todo.id)?.closed, day)
        XCTAssertEqual(store.tree.bud(todo.id)?.closedFrom, area.id)

        store.tick(todo.id)
        await store.settle()
        XCTAssertEqual(store.tree.bud(todo.id)?.parent, area.id, "Reopened in its area")
        XCTAssertEqual(store.tree.bud(todo.id)?.isDone, false)
    }
}
#endif
