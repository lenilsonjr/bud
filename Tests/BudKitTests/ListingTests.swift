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

    func testListsFoldersProjectsDocumentsRepositoriesAndFiles() {
        let listing = AreaListing(folder: area.id, tree: tree(), listing: record)
        XCTAssertEqual(listing.rows.map(\.name), ["Issues", "Launch week", "Voice and tone", "Archive drafts", "site", "Cover.png", "Masthead.pdf"])
        XCTAssertEqual(listing.rows.map(\.kind), [.folder, .project, .document, .document, .repository, .file, .file])
        XCTAssertEqual(listing.rows.map(\.kindText), ["Folder", "Project", "Document", "Document", "Repository · main", "Image", "PDF"])
        XCTAssertEqual(listing.rows[0].count, "2 to-dos")
        XCTAssertEqual(listing.rows[1].count, "1 of 2 done")
        XCTAssertNil(listing.rows[2].count)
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

    func testOnDiskABudWithNoFileIsAFolder() {
        let paths = [empty.id: "Newsletter/Archive drafts", voice.id: "Newsletter/Voice and tone.md"]
        let listing = AreaListing(folder: area.id, tree: tree(), listing: ListingRecord(), onDisk: true, path: { paths[$0] ?? "x.md" })
        XCTAssertEqual(listing.rows.first { $0.name == "Archive drafts" }?.kind, .folder)
        XCTAssertEqual(listing.rows.first { $0.name == "Voice and tone" }?.kind, .document)
        XCTAssertTrue(AreaListing.isFolder(area, in: tree(), path: "Newsletter.md", onDisk: true), "an area is always a folder")
        XCTAssertFalse(AreaListing.isFolder(voice, in: tree(), path: "Voice and tone", onDisk: true), "text of its own makes a document")
    }

    func testModifiedReadsTodayTheWeekdayOrTheDate() {
        let now = day(30)
        XCTAssertEqual(AreaListing.modified(day(30), now: now, calendar: utc), "today")
        XCTAssertEqual(AreaListing.modified(day(27), now: now, calendar: utc), "Fri")
        XCTAssertEqual(AreaListing.modified(day(12), now: now, calendar: utc), "12 Nov")
        let listing = AreaListing(folder: area.id, tree: tree(), listing: record, modified: { $0 == self.voice.id ? self.day(29) : nil })
        XCTAssertEqual(listing.rows.first { $0.name == "Voice and tone" }?.modified, day(29))
    }

    func testOpeningRoutesByKind() {
        let rows = AreaListing(folder: area.id, tree: tree(), listing: record).rows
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
        XCTAssertEqual(AreaListing.shownPath(issues.id, in: tree(), diskPath: "Newsletter/Issues"), "~/Bud/Newsletter/Issues")
        XCTAssertEqual(AreaListing.shownPath(area.id, in: tree(), diskPath: "Newsletter.md"), "~/Bud/Newsletter")
        XCTAssertEqual(AreaListing.shownPath(issues.id, in: tree(), diskPath: nil), "~/Bud/📮 Newsletter/Issues")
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
        let folder = try! XCTUnwrap(store.add(ListingNew.folder.name, todo: false, under: area.id))
        store.add("Draft the first issue", todo: true, under: folder.id)
        XCTAssertTrue(store.isFolder(area.id))
        XCTAssertTrue(store.isFolder(folder.id))
        XCTAssertFalse(store.isFolder(todo.id))
        let listing = store.areaListing(area.id, listing: await store.listing(of: area.id))
        XCTAssertEqual(listing.todos, [todo.id])
        XCTAssertEqual(listing.rows.map(\.kind), [.folder])
        XCTAssertNil(store.folderURL(of: area.id), "a vault with no folder takes no drops")
        store.openAsFile(folder.id)
        XCTAssertEqual(store.page, folder.id)
    }
}
#endif
