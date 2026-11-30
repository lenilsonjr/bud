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
        XCTAssertEqual(views.view(at: "Newsletter"), .list)
        views.set(.gallery, at: "Newsletter")
        XCTAssertEqual(views.view(at: "Newsletter"), .gallery)
        XCTAssertEqual(views.view(at: "Newsletter/Issues"), .list)
        views.set(.list, at: "Newsletter")
        XCTAssertEqual(views.view(at: "Newsletter"), .list)
    }

    func testAViewItDoesNotKnowShowsAsAList() throws {
        let defaults = try freshDefaults()
        defaults.set("board", forKey: ListingViews.prefix + "Newsletter")
        defaults.set(3, forKey: ListingViews.prefix + "Newsletter/Issues")
        let views = ListingViews(defaults: defaults)
        XCTAssertEqual(views.view(at: "Newsletter"), .list)
        XCTAssertEqual(views.view(at: "Newsletter/Issues"), .list)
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

    func testADocumentCardShowsItsFirstLines() {
        let long = Bud(text: "Style guide", parent: area.id, order: 0, body: "\n\n# Style\n\nOne\nTwo\nThree\nFour\nFive")
        let cards = AreaListing(folder: area.id, tree: Tree(buds: [area, long]), listing: ListingRecord())
            .cards(tree: Tree(buds: [area, long]), now: day(30), calendar: utc)
        XCTAssertEqual(cards.first?.preview, .lines(["# Style", "", "One", "Two", "Three", "Four"]))
    }

    func testTheSystemNamesAFilesKindWhenItCan() {
        let listing = AreaListing(folder: area.id, tree: tree(), listing: record, describe: { $0 == "png" ? "PNG image" : nil })
        XCTAssertEqual(listing.rows.last { $0.name == "Cover.png" }?.kindText, "PNG image")
        XCTAssertEqual(AreaListing.kind(ofExtension: "pen"), "PEN file")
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
        XCTAssertEqual(AreaListing.action(for: row("Launch week")), .openPage(launch.id))
        XCTAssertEqual(AreaListing.action(for: row("Voice and tone")), .openPage(voice.id))
        XCTAssertEqual(AreaListing.action(for: row("Masthead.pdf")), .openFile("Newsletter/Masthead.pdf"))
        XCTAssertEqual(AreaListing.action(for: row("site")), .reveal("Newsletter/site"))
        XCTAssertEqual(AreaListing.preview(for: row("Masthead.pdf")), "Newsletter/Masthead.pdf", "Space previews a file")
        XCTAssertNil(AreaListing.preview(for: row("Issues")))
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
