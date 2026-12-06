import XCTest
@testable import BudKit

/// The words of the place pages: the shared head of the Inbox, the Trash and the Archive, a
/// capture's line, a trashed branch's crumb, and the Archive row's menu.
final class PlacePageTests: XCTestCase {
    func testEveryPlaceDrawsTheSharedHeadWithItsEyebrowTitleAndLine() {
        let inbox = PlaceText.inbox(count: 5, compact: false)
        XCTAssertEqual(inbox.eyebrow, "PLACE")
        XCTAssertEqual(inbox.title, "Inbox")
        XCTAssertEqual(
            inbox.line,
            "Captures from ⌘N outside a list, the + on iPhone and the share sheet. Nothing here gets sorted for you.")

        let trash = PlaceText.trash(count: 4, compact: false)
        XCTAssertEqual(trash.eyebrow, "PLACE")
        XCTAssertEqual(trash.title, "Trash")
        XCTAssertEqual(trash.line, "Every branch trashed and not yet restored, newest first. Restore puts it back where it was.")

        let archive = PlaceText.archive(count: 6, compact: false)
        XCTAssertEqual(archive.eyebrow, "PLACE")
        XCTAssertEqual(archive.title, "Archive")
        XCTAssertEqual(archive.line, "6 finished chapters. Closing a thread files it here; reopening it takes it back to its area.")
    }

    func testTheIPhoneHeadCountsWhatWaits() {
        XCTAssertEqual(PlaceText.inbox(count: 5, compact: true).line, "5 captures to file")
        XCTAssertEqual(PlaceText.inbox(count: 1, compact: true).line, "1 capture to file")
        XCTAssertEqual(PlaceText.inbox(count: 0, compact: true).line, "Nothing to file")
        XCTAssertEqual(PlaceText.archive(count: 6, compact: true).line, "6 finished chapters")
        XCTAssertEqual(PlaceText.archive(count: 1, compact: false).line.prefix(19), "1 finished chapter.")
        XCTAssertEqual(PlaceText.trash(count: 1, compact: true).line, "1 trashed branch")
    }

    func testACaptureSaysWhereItCameFromAndWhen() {
        XCTAssertEqual(PlaceText.captureCaption(source: "iphone", time: "09:14"), "from iPhone · 09:14")
        XCTAssertEqual(PlaceText.captureCaption(source: "mac", time: "08:10"), "from Mac · 08:10")
        XCTAssertEqual(PlaceText.captureCaption(source: "tv", time: "08:10"), "from TV · 08:10")
        XCTAssertEqual(CaptureSource.deviceName("share"), "share", "An unknown word reads as recorded")
        XCTAssertEqual(PlaceText.captureCaption(source: "ipad", time: "08:10"), "from iPad · 08:10")
        XCTAssertEqual(PlaceText.captureCaption(source: nil, time: "21:05"), "21:05")
        XCTAssertEqual(PlaceText.captureTag(raw: true), "raw")
        XCTAssertEqual(PlaceText.captureTag(raw: false), "enriched")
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
}
