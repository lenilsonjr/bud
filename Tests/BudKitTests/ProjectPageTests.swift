import XCTest
@testable import BudKit

final class ProjectPageTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private var now: Date { utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))! }

    private let newsletter = Bud(text: "🚀 Launch the newsletter", order: 0)
    private let garden = Bud(text: "Garden club", order: 1)
    private lazy var issue = Bud(
        text: "Ship the first issue", state: .open, parent: newsletter.id, order: 0,
        body: "One story, one tip, one date.\n- [[Book the printer]]\n", due: utc.date(byAdding: .day, value: 5, to: now), emoji: "📮"
    )
    private lazy var pick = Bud(text: "Pick a name", state: .done, parent: issue.id, order: 0)
    private lazy var sender = Bud(text: "Set up the sender", state: .open, parent: issue.id, order: 1)
    private lazy var verify = Bud(text: "Verify the address", state: .open, parent: sender.id, order: 0)
    private lazy var printer = Bud(text: "Book the printer", state: .done, parent: garden.id, order: 0)

    private func lookup() -> TodoLookup {
        TodoLookup(Tree(buds: [newsletter, garden, issue, pick, sender, verify, printer]))
    }

    func testThePageShowsWhereItLivesItsProgressTheTodosInsideAndItsNote() throws {
        let page = try XCTUnwrap(ProjectPageParts(issue.id, in: lookup(), now: now, calendar: utc))
        XCTAssertEqual(page.emoji, "📮")
        XCTAssertEqual(page.title, "Ship the first issue")
        XCTAssertEqual(page.path, ["🚀 Launch the newsletter", "Ship the first issue.md"])
        XCTAssertEqual(page.progress, "2 of 3 done", "a linked to-do counts inside")
        XCTAssertEqual(page.fraction, 2.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(page.due?.hasPrefix("due "), true)
        XCTAssertEqual(page.inside, [pick.id, sender.id, printer.id], "children, then the linked to-dos")
        XCTAssertEqual(page.note, "One story, one tip, one date.", "the link lines are rows, not note")
        XCTAssertNil(ProjectPageParts(UUID(), in: lookup(), now: now))
    }

    func testTheListUnfoldsOneLevel() {
        let lookup = lookup()
        let lines = TodoLine.lines([pick.id, sender.id, printer.id], under: issue.id, in: lookup,
                                   unfolded: [TodoLine.id(sender.id, under: issue.id)])
        XCTAssertEqual(lines.map(\.bud.id), [pick.id, sender.id, verify.id, printer.id])
    }

    func testTheBoardIsOpenThenDone() {
        let columns = ProjectPageParts.columns(issue.id, in: lookup())
        XCTAssertEqual(columns.map(\.title), ["Open", "Done"])
        XCTAssertEqual(columns.map { $0.todos.map(\.id) }, [[sender.id], [pick.id, printer.id]])
        XCTAssertEqual(ProjectView.allCases.map(\.rawValue), ["Page", "Board"])
    }
}

#if canImport(SwiftUI)
@MainActor
final class ProjectPageStoreTests: XCTestCase {
    func testOpeningAProjectShowsItsPageUntilAnotherRowOpens() throws {
        let store = BudStore(fileURL: nil)
        store.dayFace = true
        store.show(.inbox)
        let project = try XCTUnwrap(store.tree.projects(on: store.now).first { $0.project.parent != rootID }?.project)
        XCTAssertTrue(store.isProject(project.id))
        store.openProject(project.id)
        XCTAssertEqual(store.project, project.id)
        XCTAssertEqual(store.opened, .inbox, "the row it was opened from stays lit")
        store.show(.today)
        XCTAssertNil(store.project)

        let note = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.state == nil })
        store.openProject(note.id)
        XCTAssertNil(store.project, "a note is no project")
        XCTAssertFalse(store.isProject(note.id))
    }
}
#endif

#if canImport(SwiftUI)
@MainActor
final class ProjectPageNavigationTests: XCTestCase {
    private func opened() throws -> (BudStore, UUID) {
        let store = BudStore(fileURL: nil)
        store.dayFace = true
        store.show(.inbox)
        let project = try XCTUnwrap(store.tree.projects(on: store.now).first { $0.project.parent != rootID }?.project.id)
        store.openProject(project)
        XCTAssertEqual(store.project, project)
        return (store, project)
    }

    func testEveryOtherPageClosesTheProject() throws {
        let leaves: [(BudStore) -> Void] = [
            { $0.open(Lens.todos) }, { $0.openInbox() }, { $0.openTrash() }, { $0.openWarehouse() },
            { $0.go(to: .everything, inFiles: true) }, { $0.show(.calendar) },
        ]
        for leave in leaves {
            let (store, _) = try opened()
            leave(store)
            XCTAssertNil(store.project)
        }
    }

    func testEditShowsTheDocumentWhereverTheProjectLives() throws {
        let store = BudStore(fileURL: nil)
        store.dayFace = true
        store.show(.inbox)
        let outer = store.add("Sort the loose ends", todo: true, under: inboxID)
        let holder = try XCTUnwrap(outer)
        XCTAssertNotNil(store.add("Return the books", todo: true, under: holder.id))
        store.openProject(holder.id)
        XCTAssertEqual(store.project, holder.id)
        store.editProject()
        XCTAssertTrue(store.editingProject)
        XCTAssertEqual(store.project, holder.id, "an Inbox project stays open, as its document")
        XCTAssertEqual(store.opened, .inbox)
        store.show(.today)
        XCTAssertNil(store.project)
        XCTAssertFalse(store.editingProject)
    }

    func testAProjectThatIsGoneClosesItsPage() throws {
        let (store, project) = try opened()
        store.trash(project)
        XCTAssertNil(store.project)
    }

    func testATodoWithNothingInsideOpensAsItsDocument() throws {
        let store = BudStore(fileURL: nil)
        store.dayFace = true
        let plain = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.state == .open && store.tree.todosInside($0.id).isEmpty })
        store.openProject(plain.id)
        XCTAssertNil(store.project)
        XCTAssertEqual(store.page, plain.id)
    }
}
#endif
