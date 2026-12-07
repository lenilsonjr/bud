import XCTest
@testable import BudKit

final class ListingTests: XCTestCase {
    private let area = Bud(text: "📮 Newsletter", order: 0)
    private lazy var issues = Bud(text: "Issues", parent: area.id, order: 0)
    private lazy var draft = Bud(text: "Draft the first issue", state: .open, parent: issues.id, order: 0)
    private lazy var proof = Bud(text: "Proofread the welcome email", state: .open, parent: issues.id, order: 1)
    private lazy var launch = Bud(text: "Launch week", state: .open, parent: area.id, order: 1)
    private lazy var pick = Bud(text: "Pick a name", state: .done, parent: launch.id, order: 0)
    private lazy var sender = Bud(text: "Set up the sender", state: .open, parent: launch.id, order: 1)
    private lazy var voice = Bud(text: "Voice and tone", parent: area.id, order: 2, body: "Warm, not corporate.")
    private lazy var samples = Bud(text: "Order paper samples", state: .open, parent: area.id, order: 3)
    private lazy var sent = Bud(text: "Send the teaser", state: .done, parent: area.id, order: 4)
    private lazy var empty = Bud(text: "Archive drafts", parent: area.id, order: 5)

    private func tree() -> Tree {
        Tree(buds: [area, issues, draft, proof, launch, pick, sender, voice, samples, sent, empty])
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func day(_ d: Int, _ m: Int = 11) -> Date { utc.date(from: DateComponents(year: 2026, month: m, day: d, hour: 9))! }

    private var record: ListingRecord {
        ListingRecord(
            files: [
                FileRecord(path: "Newsletter/Masthead.pdf", name: "Masthead.pdf", fileExtension: "pdf", size: 10, modified: day(3, 9)),
                FileRecord(path: "Newsletter/Cover.png", name: "Cover.png", fileExtension: "png", size: 10, modified: day(27)),
            ],
            repositories: [RepositoryRecord(path: "Newsletter/site", name: "site", branch: "main", modified: day(28))])
    }

    /// The area and Issues are folders, as the store says.
    private func folders(_ bud: Bud) -> Bool { bud.id == area.id || bud.id == issues.id }

    func testListsFoldersProjectsDocumentsRepositoriesAndFiles() {
        let listing = AreaListing(folder: area.id, tree: tree(), listing: record, isFolder: folders)
        XCTAssertEqual(listing.rows.map(\.name), ["Issues", "Launch week", "Voice and tone", "Archive drafts", "site", "Cover.png", "Masthead.pdf"])
        XCTAssertEqual(listing.rows.map(\.kind), [.folder, .project, .document, .document, .repository, .file, .file])
        XCTAssertEqual(listing.rows.map(\.kindText), ["Folder", "Project", "Document", "Document", "Repository · main", "Image", "PDF"])
        XCTAssertEqual(listing.rows[0].count, "2 to-dos")
        XCTAssertEqual(listing.rows[1].count, "1 of 2 done")
        XCTAssertNil(listing.rows[2].count)
    }

    func testEachFolderRemembersItsView() throws {
        let views = ListingViews(defaults: try freshDefaults())
        XCTAssertEqual(views.view(of: area.id), .list)
        views.set(.gallery, of: area.id)
        XCTAssertEqual(views.view(of: area.id), .gallery)
        XCTAssertEqual(views.view(of: issues.id), .list)
        views.set(.list, of: area.id)
        XCTAssertEqual(views.view(of: area.id), .list)
    }

    func testAViewItDoesNotKnowShowsAsAList() throws {
        let defaults = try freshDefaults()
        defaults.set("board", forKey: ListingViews.prefix + area.id.uuidString)
        defaults.set(3, forKey: ListingViews.prefix + issues.id.uuidString)
        let views = ListingViews(defaults: defaults)
        XCTAssertEqual(views.view(of: area.id), .list)
        XCTAssertEqual(views.view(of: issues.id), .list)
    }

    func testTheChoicesOfGoneFoldersAreForgotten() throws {
        let defaults = try freshDefaults()
        let views = ListingViews(defaults: defaults)
        views.set(.gallery, of: area.id)
        views.set(.gallery, of: issues.id)
        defaults.set("gallery", forKey: ListingViews.prefix + "not an id")
        views.forget { $0 == area.id }
        XCTAssertEqual(views.view(of: area.id), .gallery)
        XCTAssertNil(defaults.object(forKey: ListingViews.prefix + issues.id.uuidString))
        XCTAssertNil(defaults.object(forKey: ListingViews.prefix + "not an id"))
    }

    func testTheGalleryPreviewsEachKind() {
        let listing = AreaListing(folder: area.id, tree: tree(), listing: record, isFolder: folders)
        let cards = listing.cards(tree: tree(), now: day(30), calendar: utc)
        XCTAssertEqual(cards.map(\.id), listing.rows.map(\.id))
        XCTAssertEqual(cards[0].preview, .folder(items: 2))
        XCTAssertEqual(cards[0].caption, "2 to-dos")
        XCTAssertEqual(cards[1].preview, .todos([GalleryTodo(text: "Pick a name", done: true), GalleryTodo(text: "Set up the sender", done: false)]))
        XCTAssertEqual(cards[1].caption, "Project · 1 of 2")
        XCTAssertEqual(cards[2].preview, .lines(["Warm, not corporate."]))
        XCTAssertEqual(cards[3].preview, .icon, "a document with no text shows its icon")
        XCTAssertEqual(cards[4].preview, .icon)
        XCTAssertEqual(cards[4].caption, "Repository · main")
        XCTAssertEqual(cards[5].preview, .thumbnail("Newsletter/Cover.png"))
        XCTAssertEqual(cards[6].caption, "PDF · 3 Sep")
        XCTAssertEqual(GalleryCard.items(1), "1 item")
        XCTAssertEqual(GalleryCard.items(0), "Empty")
    }

    func testAFolderCardCountsWhatItHoldsOnDisk() {
        let listing = AreaListing(folder: area.id, tree: tree(), listing: record, isFolder: folders)
        XCTAssertEqual(listing.cards(tree: tree(), items: [issues.id: 5], now: day(30), calendar: utc)[0].preview, .folder(items: 5))
        XCTAssertEqual(record.items, 3)
    }

    func testAProjectCardShowsItsLinkedToDos() {
        let linked = Bud(text: "Book the printer", state: .open, parent: area.id, order: 6)
        var launch = launch
        launch.body = "- [[Book the printer]]\n"
        let tree = Tree(buds: [area, launch, pick, sender, linked])
        let card = AreaListing(folder: area.id, tree: tree, listing: ListingRecord()).cards(tree: tree, now: day(30), calendar: utc)
            .first { $0.row.name == "Launch week" }
        guard case .todos(let todos)? = card?.preview else { return XCTFail("no to-dos") }
        XCTAssertEqual(todos.map(\.text), ["Pick a name", "Set up the sender", "Book the printer"])
        XCTAssertEqual(card?.caption, "Project · 1 of 3")
    }

    func testADocumentCardShowsItsFirstLinesAsRead() {
        let body = "\n\n# Style\n\n- One [[Voice and tone]]\n* [x] **Two**\n1. [[voice|Three]]\n> Four\nFive\nSix\nSeven"
        let long = Bud(text: "Style guide", parent: area.id, order: 0, body: body)
        let tree = Tree(buds: [area, long])
        let cards = AreaListing(folder: area.id, tree: tree, listing: ListingRecord()).cards(tree: tree, now: day(30), calendar: utc)
        XCTAssertEqual(cards.first?.preview, .lines(["Style", "One Voice and tone", "Two", "Three", "Four", "Five"]))
    }

    func testTheSystemNamesAFilesKindWhenItCan() {
        let listing = AreaListing(folder: area.id, tree: tree(), listing: record, describe: { $0 == "png" ? "PNG image" : nil })
        XCTAssertEqual(listing.rows.last { $0.name == "Cover.png" }?.kindText, "PNG image")
        XCTAssertEqual(AreaListing.kind(ofExtension: "pen"), "Design file")
        XCTAssertEqual(AreaListing.kind(ofExtension: "xyz"), "XYZ file")
        XCTAssertEqual(AreaListing.kind(ofExtension: ""), "File")
    }

    func testOpenToDosInTheFolderShowAboveTheListing() {
        let listing = AreaListing(folder: area.id, tree: tree(), listing: ListingRecord())
        XCTAssertEqual(listing.todos, [samples.id], "open, holding none; the done one is left out")
        XCTAssertFalse(listing.rows.contains { $0.target == .bud(samples.id) })
        XCTAssertFalse(listing.rows.contains { $0.target == .bud(sent.id) })
    }

    func testAFolderListsItsOwn() {
        let listing = AreaListing(folder: issues.id, tree: tree(), listing: ListingRecord())
        XCTAssertEqual(listing.todos, [draft.id, proof.id])
        XCTAssertEqual(listing.rows, [])
    }

    func testAFolderIsAnAreaOneMadeAsAFolderOrABudWithNoFile() {
        XCTAssertTrue(AreaListing.isFolder(area, made: false, path: "Newsletter.md"), "an area is always a folder")
        XCTAssertTrue(AreaListing.isFolder(empty, made: true, path: nil), "made as a folder, with no folder on disk")
        XCTAssertTrue(AreaListing.isFolder(empty, made: false, path: "Newsletter/Archive drafts"), "on disk, no file of its own")
        XCTAssertFalse(AreaListing.isFolder(issues, made: false, path: "Newsletter/Issues.md"), "a note with a file stays a document, children or not")
        XCTAssertFalse(AreaListing.isFolder(empty, made: false, path: nil), "a path not known yet is no folder")
        XCTAssertFalse(AreaListing.isFolder(voice, made: false, path: "Newsletter/Voice and tone"), "text of its own makes a document")
    }

    func testModifiedReadsTodayTheWeekdayOrTheDate() {
        let now = day(30)
        XCTAssertEqual(AreaListing.modified(day(30), now: now, calendar: utc), "today")
        XCTAssertEqual(AreaListing.modified(day(27), now: now, calendar: utc), "Fri")
        XCTAssertEqual(AreaListing.modified(day(12), now: now, calendar: utc), "12 Nov")
        let listing = AreaListing(folder: area.id, tree: tree(), listing: record, isFolder: folders, modified: { $0 == self.voice.id ? self.day(29) : nil })
        XCTAssertEqual(listing.rows.first { $0.name == "Voice and tone" }?.modified, day(29))
    }

    func testOpeningRoutesByKind() {
        let rows = AreaListing(folder: area.id, tree: tree(), listing: record, isFolder: folders).rows
        func row(_ name: String) -> ListingRow { rows.first { $0.name == name }! }
        XCTAssertEqual(AreaListing.action(for: row("Issues")), .goInside(issues.id))
        XCTAssertEqual(AreaListing.action(for: row("Launch week")), .openProject(launch.id), "a project opens its page, not its document")
        XCTAssertEqual(AreaListing.action(for: row("Voice and tone")), .openPage(voice.id))
        XCTAssertEqual(AreaListing.action(for: row("Masthead.pdf")), .openFile("Newsletter/Masthead.pdf"))
        XCTAssertEqual(AreaListing.action(for: row("site")), .reveal("Newsletter/site"))
        XCTAssertEqual(AreaListing.preview(for: row("Masthead.pdf")), "Newsletter/Masthead.pdf", "Space previews a file")
        XCTAssertNil(AreaListing.preview(for: row("Issues")))
    }

    func testAFileThisDeviceDoesNotHoldSaysSoAndDoesNotOpen() {
        let rows = AreaListing(folder: area.id, tree: tree(), listing: record, isFolder: folders).rows
        func row(_ name: String) -> ListingRow { rows.first { $0.name == name }! }
        let present: (String) -> Bool = { $0 == "Newsletter/Cover.png" }
        XCTAssertTrue(AreaListing.isAway(row("Masthead.pdf"), present: present))
        XCTAssertNil(AreaListing.action(for: row("Masthead.pdf"), present: present), "A file that is away does not open")
        XCTAssertTrue(AreaListing.isAway(row("site"), present: present))
        XCTAssertFalse(AreaListing.isAway(row("Cover.png"), present: present))
        XCTAssertEqual(AreaListing.action(for: row("Cover.png"), present: present), .openFile("Newsletter/Cover.png"))
        XCTAssertFalse(AreaListing.isAway(row("Issues"), present: { _ in false }), "Buds travel, whatever the disk holds")
        XCTAssertEqual(AreaListing.action(for: row("Voice and tone"), present: { _ in false }), .openPage(voice.id))
        XCTAssertEqual(AreaListing.awayText, "Not on this device")
    }

    func testTheListDropsColumnsAsThePageNarrows() {
        XCTAssertEqual(AreaListing.columns(width: nil), 4)
        XCTAssertEqual(AreaListing.columns(width: 1100), 4)
        XCTAssertEqual(AreaListing.columns(width: 780), 3)
        XCTAssertEqual(AreaListing.columns(width: 600), 2)
        XCTAssertEqual(AreaListing.columns(width: 393), 1)
    }

    func testTheBreadcrumbAndThePath() {
        XCTAssertEqual(AreaListing.crumbs(issues.id, in: tree()), [area.id, issues.id])
        let disk = URL(fileURLWithPath: "/home/reader/Documents/Bud/Newsletter/Issues")
        XCTAssertEqual(AreaListing.shownPath(issues.id, in: tree(), disk: disk, home: "/home/reader"), "~/Documents/Bud/Newsletter/Issues")
        XCTAssertEqual(AreaListing.shownPath(issues.id, in: tree(), disk: disk, home: "/elsewhere"), disk.path)
        XCTAssertEqual(AreaListing.shownPath(issues.id, in: tree(), disk: nil), "📮 Newsletter/Issues")
    }

    func testADropMovesIntoTheOpenFolderUnderAFreeName() {
        let folder = URL(fileURLWithPath: "/vault/Newsletter")
        let taken: Set<String> = ["/vault/Newsletter/Masthead.pdf", "/vault/Newsletter/Masthead 2.pdf"]
        let exists: (URL) -> Bool = { taken.contains($0.path) }
        XCTAssertEqual(
            AreaListing.destination(for: URL(fileURLWithPath: "/elsewhere/Masthead.pdf"), into: folder, exists: exists)?.path,
            "/vault/Newsletter/Masthead 3.pdf")
        XCTAssertEqual(
            AreaListing.destination(for: URL(fileURLWithPath: "/elsewhere/Photos"), into: folder, exists: exists)?.path,
            "/vault/Newsletter/Photos")
        XCTAssertNil(AreaListing.destination(for: URL(fileURLWithPath: "/vault/Newsletter/Cover.png"), into: folder, exists: exists), "already there")
        XCTAssertNil(AreaListing.destination(for: URL(fileURLWithPath: "/vault"), into: folder, exists: exists), "a folder into itself")
        let beside: Set<String> = ["/vault/Newsletter/Issues.md", "/vault/Newsletter/Drafts"]
        XCTAssertEqual(
            AreaListing.destination(for: URL(fileURLWithPath: "/elsewhere/Issues"), into: folder, exists: { beside.contains($0.path) })?.path,
            "/vault/Newsletter/Issues 2", "a folder beside a bud's file would join its children")
        XCTAssertEqual(
            AreaListing.destination(for: URL(fileURLWithPath: "/elsewhere/Drafts.md"), into: folder, exists: { beside.contains($0.path) })?.path,
            "/vault/Newsletter/Drafts 2.md")
    }

    func testNewMakesAFolderAToDoOrADocument() {
        XCTAssertEqual(ListingNew.allCases.map(\.label), ["Folder", "To-do", "Document"])
        XCTAssertEqual(AreaListing.freeName("New folder", taken: ["new folder", "New folder 2"]), "New folder 3")
        XCTAssertEqual(AreaListing.freeName("Untitled", taken: []), "Untitled")
    }
}

#if canImport(SwiftUI)
@MainActor
final class ListingStoreTests: XCTestCase {
    func testNewAndOpeningActOnTheStore() async {
        let store = BudStore(fileURL: nil)
        let area = try! XCTUnwrap(store.add("Newsletter", todo: false, under: rootID))
        store.show(.area(area.id))
        let todo = try! XCTUnwrap(store.add(ListingNew.todo.name, todo: true, under: area.id))
        store.addFolder(ListingNew.folder.name, under: area.id)
        let folder = try! XCTUnwrap(store.tree.children(of: area.id).first { $0.text == ListingNew.folder.name })
        let document = try! XCTUnwrap(store.add(ListingNew.document.name, todo: false, under: area.id))
        XCTAssertTrue(store.isFolder(area.id))
        XCTAssertTrue(store.isFolder(folder.id), "a folder with nothing in it yet")
        XCTAssertFalse(store.isFolder(document.id), "a new document opens its editor")
        XCTAssertFalse(store.isFolder(todo.id))
        let listing = store.areaListing(area.id, contents: await store.contents(of: area.id))
        XCTAssertEqual(listing.todos, [todo.id])
        XCTAssertEqual(listing.rows.map(\.kind), [.folder, .document])
        XCTAssertNil(store.folderURL(of: area.id), "a vault with no folder takes no drops")
        store.openAsFile(folder.id)
        XCTAssertEqual(store.page, folder.id)
    }
}
#endif
