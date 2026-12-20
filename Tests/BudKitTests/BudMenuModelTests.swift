import XCTest
@testable import BudKit

/// The bud menu's items, for each kind of bud and where it stands, and the file menu's.
final class BudMenuModelTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private var today: Date { utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))! }
    private var morning: Date { utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10, minute: 30))! }
    private var tomorrow: Date { utc.date(from: DateComponents(year: 2026, month: 12, day: 1))! }

    private let newsletter = Bud(text: "Newsletter", order: 0)
    private lazy var issues = Bud(text: "Issues", parent: newsletter.id, order: 0, emoji: "📚")
    private lazy var draft = Bud(text: "Draft the welcome issue", state: .open, parent: issues.id, order: 0)
    private lazy var launch = Bud(text: "Launch week", state: .open, parent: newsletter.id, order: 1)
    private lazy var sender = Bud(text: "Set up the sender", state: .open, parent: launch.id, order: 0)
    private lazy var interview = Bud(text: "Interview a reader", state: .open, parent: issues.id, order: 1, when: morning)
    private lazy var planned = Bud(text: "Pick the masthead font", state: .open, parent: issues.id, order: 2, when: tomorrow)
    private lazy var voice = Bud(text: "Voice and tone", parent: newsletter.id, order: 2, body: "Warm, brief, plain.")
    private lazy var midnight = Bud(
        text: "Send the issue", state: .open, parent: issues.id, order: 3, when: utc.startOfDay(for: today), length: 30)
    private let finished = Bud(text: "Spring issue", state: .done, order: 1)
    private let captured = Bud(text: "Idea for a reader survey", state: .open, parent: inboxID, order: 0)

    private func tree() -> Tree {
        Tree(buds: [newsletter, issues, draft, launch, sender, interview, planned, midnight, voice, finished, captured])
    }

    private let day = BudMenuPlace(dayFace: true, template: false)

    private func items(_ bud: Bud, kind: PageKind?, at place: BudMenuPlace? = nil) -> [BudMenuItem] {
        BudMenuModel.items(for: bud.id, in: tree(), kind: kind, at: place ?? day, today: today, calendar: utc)
    }

    func testAPlainToDoOnTheDayFace() {
        XCTAssertEqual(
            items(draft, kind: .document),
            [.open, .rename, .close, .today, .addInside, .moveTo, .tag, .archive, .trash],
            "a plain to-do wears no emoji, and Archive sits above Trash")
    }

    func testATimedToDoOffersUnscheduleAndNotToday() {
        XCTAssertEqual(
            items(interview, kind: .document),
            [.open, .rename, .close, .unschedule, .addInside, .moveTo, .tag, .archive, .trash])
        XCTAssertFalse(items(planned, kind: .document).contains(.unschedule), "a day with no time has no time to take off")
        XCTAssertTrue(items(planned, kind: .document).contains(.today))
    }

    func testABlockAtMidnightWithALengthIsOnTheHours() {
        XCTAssertEqual(
            items(midnight, kind: .document),
            [.open, .rename, .close, .unschedule, .addInside, .moveTo, .tag, .archive, .trash],
            "a length puts it on the hours, so Unschedule takes it off and Today has nothing to do")
        XCTAssertEqual(BudDrag.action(for: midnight.id, on: .today, in: tree(), today: today, calendar: utc), .unschedule)
    }

    func testABlockOnTheHoursOffersMoveToTomorrowBetweenUnscheduleAndMoveTo() {
        let block = BudMenuPlace(dayFace: true, template: false, block: true)
        XCTAssertEqual(
            items(interview, kind: .document, at: block),
            [.open, .rename, .close, .unschedule, .moveToTomorrow, .addInside, .moveTo, .tag, .archive, .trash])
        XCTAssertFalse(items(interview, kind: .document).contains(.moveToTomorrow), "a row in a list is no block")
        XCTAssertFalse(items(issues, kind: .folder, at: block).contains(.moveToTomorrow), "a note has no day to move")
    }

    func testTheMenuShowsTheListsKeysForOpenAndTrashOnTheDayFace() {
        XCTAssertEqual(BudMenuModel.command(for: .open, dayFace: true), .choose)
        XCTAssertEqual(BudMenuModel.command(for: .trash, dayFace: true), .trash)
        XCTAssertEqual(Command.of(.choose).key.label, "↩")
        XCTAssertEqual(Command.of(.trash).key.label, "⌘⌫")
        for item in [BudMenuItem.rename, .chooseEmoji, .today, .unschedule, .moveTo, .tag, .archive] {
            XCTAssertNil(BudMenuModel.command(for: item, dayFace: true), "\(item)")
        }
        XCTAssertNil(BudMenuModel.command(for: .trash, dayFace: false), "the classic face's lists have no such key")
    }

    func testARowOfAListWithTheRingsKeysHasALineForEachKey() {
        let ring = BudMenuPlace(dayFace: true, renamesInPlace: true, template: false, ringKeys: true)
        XCTAssertEqual(
            items(draft, kind: .document, at: ring),
            [.open, .rename, .close, .today, .when, .deadline, .addAfter, .addTodoInside, .moveTo, .tag, .archive, .trash],
            "When, Deadline, a to-do after and one inside, in place of Add inside…")
        XCTAssertFalse(items(issues, kind: .folder, at: ring).contains(.when), "a note has no When")
        XCTAssertTrue(items(issues, kind: .folder, at: ring).contains(.addInside), "a note keeps Add inside…")
        let keyed: [BudMenuItem: Command.ID] = [
            .open: .choose, .rename: .renameLine, .close: .check, .reopen: .check, .today: .planToday, .when: .pickWhen,
            .deadline: .pickDeadline, .addAfter: .newTodo, .addTodoInside: .addTodoInside, .moveEarlier: .moveUp,
            .moveLater: .moveDown, .moveTo: .moveTo, .trash: .trash,
        ]
        for (item, id) in keyed {
            XCTAssertEqual(BudMenuModel.command(for: item, dayFace: true, ringKeys: true), id, "\(item)")
        }
        XCTAssertNil(BudMenuModel.command(for: .tag, dayFace: true, ringKeys: true))
        XCTAssertNil(BudMenuModel.command(for: .today, dayFace: true), "only a list with the ring's keys shows them")
        XCTAssertEqual(BudMenuItem.addTodoInside.label.title, "Add a to-do inside")
    }

    func testMoveEarlierAndLaterInARingedListFollowTheKeysNotTheTreesSiblings() {
        let only = BudMenuPlace(dayFace: true, reorder: true, template: false, ringKeys: true, ringMoves: .init(earlier: false, later: true))
        let shown = items(sender, kind: .document, at: only)
        XCTAssertFalse(shown.contains(.moveEarlier), "No line to trade with above it on its level")
        XCTAssertTrue(shown.contains(.moveLater))
        let none = BudMenuPlace(dayFace: true, reorder: true, template: false, ringKeys: true, ringMoves: .init(earlier: false, later: false))
        XCTAssertFalse(items(voice, kind: .document, at: none).contains(.moveLater), "A note beside it in the tree is no line to trade with")
    }

    func testSwipingARowOffersArchiveInADayListAndTodayInAnArea() {
        func swipe(_ bud: Bud, dayList: Bool) -> [BudMenuItem] {
            RowSwipe.actions(for: bud.id, in: tree(), dayList: dayList, today: today, calendar: utc)
        }
        XCTAssertEqual(swipe(draft, dayList: true), [.archive, .trash])
        XCTAssertEqual(swipe(draft, dayList: false), [.today, .trash])
        XCTAssertEqual(swipe(interview, dayList: false), [.trash], "a to-do already on today's hours has no Today to take")
        XCTAssertEqual(swipe(finished, dayList: true), [.trash], "a finished chapter is archived already")
        XCTAssertEqual(RowSwipe.actions(for: rootID, in: tree(), dayList: true, today: today, calendar: utc), [])
    }

    func testAFolderWithAnEmoji() {
        XCTAssertEqual(
            items(issues, kind: .folder),
            [.open, .rename, .chooseEmoji, .removeEmoji, .makeTodo, .addInside, .moveTo, .tag, .trash],
            "a note is never archived")
    }

    func testADocumentWithoutAnEmoji() {
        XCTAssertEqual(
            items(voice, kind: .document),
            [.open, .rename, .chooseEmoji, .makeTodo, .addInside, .moveTo, .tag, .trash])
    }

    func testAProject() {
        XCTAssertEqual(
            items(launch, kind: .project),
            [.open, .rename, .chooseEmoji, .close, .addInside, .moveTo, .tag, .archive, .trash],
            "a project is not planned for today by the menu, as a drop on Today turns it down")
    }

    func testAnAreaOnTheSidebar() {
        XCTAssertEqual(
            items(newsletter, kind: .area, at: BudMenuPlace(dayFace: true)),
            [.open, .rename, .chooseEmoji, .makeTodo, .addInside, .newProject, .moveTo, .tag, .keepAsTemplate, .archive, .trash])
    }

    func testAnArchivedThreadReopensButIsNotArchivedAgain() {
        XCTAssertEqual(
            items(finished, kind: .document, at: BudMenuPlace(dayFace: true)),
            [.open, .rename, .reopen, .addInside, .moveTo, .tag, .keepAsTemplate, .trash])
    }

    func testTheClassicFaceKeepsOpenAsFileAndRenamesOnlyInPlace() {
        let canvas = BudMenuPlace(dayFace: false, inFiles: false, reorder: true)
        XCTAssertEqual(
            items(interview, kind: .document, at: canvas),
            [.open, .openAsFile, .close, .unschedule, .addInside, .moveEarlier, .moveLater, .moveTo, .tag,
             .keepAsTemplate, .archive, .trash])
        let files = BudMenuPlace(dayFace: false, inFiles: true, renamesInPlace: true, tags: false)
        XCTAssertEqual(
            items(draft, kind: .document, at: files),
            [.open, .rename, .close, .today, .addInside, .moveTo, .keepAsTemplate, .archive, .trash],
            "no Open as file in Files, no Tag without the picker, no emoji off the day face")
        XCTAssertFalse(items(draft, kind: .document, at: BudMenuPlace(dayFace: false)).contains(.rename))
    }

    func testMoveEarlierAndLaterOnlyWhereASiblingIs() {
        let canvas = BudMenuPlace(dayFace: false, reorder: true)
        XCTAssertFalse(items(draft, kind: .document, at: canvas).contains(.moveEarlier))
        XCTAssertTrue(items(draft, kind: .document, at: canvas).contains(.moveLater))
        XCTAssertFalse(items(sender, kind: .document, at: canvas).contains(.moveLater))
    }

    func testKeepAsTemplateStaysOutOfTheInbox() {
        XCTAssertFalse(items(captured, kind: .document, at: BudMenuPlace(dayFace: true)).contains(.keepAsTemplate))
        XCTAssertFalse(items(draft, kind: .document).contains(.keepAsTemplate), "the day face's rows did not offer it")
    }

    func testEveryBudGetsItsItemsInTheOneOrder() {
        let order: [BudMenuItem] = [
            .open, .openAsFile, .rename, .chooseEmoji, .removeEmoji, .close, .reopen, .today, .when, .deadline, .unschedule,
            .moveToTomorrow, .makeTodo, .addAfter, .addInside, .addTodoInside, .moveEarlier, .moveLater, .moveTo, .tag, .keepAsTemplate, .archive, .trash,
        ]
        let places = [
            day, BudMenuPlace(dayFace: false, inFiles: false, renamesInPlace: true, reorder: true),
            BudMenuPlace(dayFace: true, template: false, block: true),
            BudMenuPlace(dayFace: true, renamesInPlace: true, reorder: true, template: false, ringKeys: true),
        ]
        for bud in tree().buds {
            for kind in [PageKind.area, .folder, .project, .document] {
                for place in places {
                    let shown = items(bud, kind: kind, at: place)
                    XCTAssertEqual(shown.first, .open, bud.text)
                    XCTAssertEqual(shown.last, .trash, bud.text)
                    let positions = shown.compactMap { order.firstIndex(of: $0) }
                    XCTAssertEqual(positions, positions.sorted(), "\(bud.text): \(shown)")
                    XCTAssertEqual(Set(shown).count, shown.count, bud.text)
                }
            }
        }
    }

    func testTheHubAndAnUnknownBudHaveNoMenu() {
        XCTAssertEqual(BudMenuModel.items(for: rootID, in: tree(), kind: nil, at: day, today: today, calendar: utc), [])
        XCTAssertEqual(BudMenuModel.items(for: UUID(), in: tree(), kind: nil, at: day, today: today, calendar: utc), [])
    }

    // MARK: files

    private func row(_ kind: ListingRow.Kind, _ path: String) -> ListingRow {
        ListingRow(target: .path(path), kind: kind, name: (path as NSString).lastPathComponent, kindText: "", count: nil, modified: nil)
    }

    func testAFileHasItsOwnMenu() {
        let file = row(.file, "Newsletter/Masthead.pdf")
        XCTAssertEqual(FileMenuModel.items(for: file, mac: true), [.open, .preview, .reveal, .rename, .moveTo, .trash])
        XCTAssertEqual(FileMenuModel.items(for: file, mac: false), [.open, .preview, .rename, .moveTo, .trash], "no Finder away from the Mac")
        XCTAssertEqual(FileMenuModel.items(for: file, mac: false, away: true), [], "a file this device does not hold has none")
    }

    func testARepositoryIsRevealedOrItsPathCopied() {
        let repository = row(.repository, "Newsletter/site")
        XCTAssertEqual(FileMenuModel.items(for: repository, mac: true), [.reveal, .copyPath])
        XCTAssertEqual(FileMenuModel.items(for: repository, mac: false), [.copyPath])
    }

    func testABudRowHasNoFileMenu() {
        let folder = ListingRow(target: .bud(UUID()), kind: .folder, name: "Issues", kindText: "Folder", count: nil, modified: nil)
        XCTAssertEqual(FileMenuModel.items(for: folder, mac: true), [])
    }

    func testTheTwoMenusShareTheirWords() {
        XCTAssertEqual(FileMenuItem.open.label, BudMenuItem.open.label)
        XCTAssertEqual(FileMenuItem.rename.label, BudMenuItem.rename.label)
        XCTAssertEqual(FileMenuItem.moveTo.label, BudMenuItem.moveTo.label)
        XCTAssertEqual(FileMenuItem.trash.label, BudMenuItem.trash.label)
        XCTAssertEqual(BudMenuItem.rename.label.title, "Rename…")
        XCTAssertTrue(BudMenuItem.trash.destructive)
        XCTAssertFalse(BudMenuItem.archive.destructive)
    }

    func testOneLineBeforeTheGroupSetApart() {
        let bud = MenuLayout.rows([BudMenuItem.open, .moveTo, .archive, .trash])
        XCTAssertEqual(bud.map(\.dividerBefore), [false, false, true, false])
        let file = MenuLayout.rows([FileMenuItem.open, .rename, .trash])
        XCTAssertEqual(file.map(\.dividerBefore), [false, false, true])
        XCTAssertEqual(MenuLayout.rows([FileMenuItem.trash]).map(\.dividerBefore), [false], "no line at the top")
    }
}
