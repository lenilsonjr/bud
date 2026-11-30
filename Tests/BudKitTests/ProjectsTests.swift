import XCTest
@testable import BudKit

final class ProjectsTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private var now: Date { utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))! }
    private func day(_ offset: Int, hour: Int = 0) -> Date {
        utc.date(byAdding: DateComponents(day: offset, hour: hour - 9), to: now)!
    }
    private func made(_ n: Int) -> Date { utc.date(byAdding: .day, value: -60 + n, to: now)! }

    private let newsletter = Bud(text: "🚀 Launch the newsletter", order: 0)
    private let garden = Bud(text: "Garden club", order: 1)
    private lazy var issue = Bud(text: "Ship the first issue", state: .open, parent: newsletter.id, order: 0, due: day(5), created: made(1),
                                 emoji: "📮")
    private lazy var pick = Bud(text: "Pick a name", state: .done, parent: issue.id, order: 0, created: made(2))
    private lazy var sender = Bud(text: "Set up the sender", state: .open, parent: issue.id, order: 1, due: day(2), created: made(3))
    private lazy var survey = Bud(text: "Reader survey", state: .open, parent: garden.id, order: 0,
                                  body: "Ask the members.\n- [[Draft the questions]]\nSee [[Set up the sender]] first.", created: made(4))
    private lazy var questions = Bud(text: "Draft the questions", state: .open, parent: newsletter.id, order: 2, created: made(5))
    private lazy var money = Bud(text: "Money hour", state: .open, parent: garden.id, order: 1, when: day(0, hour: 14), created: made(6),
                                 length: 60)
    private lazy var invoices = Bud(text: "Find the invoices", state: .open, parent: money.id, order: 0, created: made(7))
    private lazy var review = Bud(text: "Weekly review", state: .open, parent: garden.id, order: 2, when: day(6), created: made(8),
                                  from: "tpl/Weekly review/2026-12-06T09:00Z")
    private lazy var inbox = Bud(text: "Sort the inbox", state: .open, parent: review.id, order: 0, created: made(9))
    private lazy var loose = Bud(text: "Loose ends", state: .open, parent: inboxID, order: 0, created: made(10))
    private lazy var end = Bud(text: "Return the books", state: .open, parent: loose.id, order: 0, created: made(11))

    private func tree() -> Tree {
        Tree(buds: [newsletter, garden, issue, pick, sender, survey, questions, money, invoices, review, inbox, loose, end])
    }

    func testTheViewListsEveryOpenTodoWithTodosInsideGroupedByArea() {
        let tree = tree()
        let lines = tree.projects(on: now, calendar: utc)
        XCTAssertEqual(
            lines.map(\.project.text),
            ["Money hour", "Ship the first issue", "Reader survey", "Loose ends", "Weekly review"],
            "the day's first, the repeating one last, by urgency between"
        )
        let surveyed = lines.first { $0.project.id == survey.id }
        XCTAssertEqual([surveyed?.done, surveyed?.total], [0, 1], "a linked to-do counts; a link in prose does not")
        XCTAssertEqual(surveyed?.next?.id, questions.id, "a linked to-do can be next")

        let sections = ProjectSection.sections(lines, in: tree, on: now, calendar: utc)
        XCTAssertEqual(sections.map(\.title), ["On the calendar today", "Launch the newsletter", "Garden club", "In no area", "Repeating"])
        XCTAssertEqual(sections[1].emoji, "🚀")
        XCTAssertEqual(sections.map { $0.lines.map(\.project.id) }, [
            [money.id], [issue.id], [survey.id], [loose.id], [review.id],
        ])
        XCTAssertEqual(ProjectSection.summary(lines), "4 open, 1 repeating")
    }

    func testARowCarriesProgressNextAndDeadline() throws {
        let lines = tree().projects(on: now, calendar: utc)
        let parts = { (id: UUID) in ProjectRowParts(lines.first { $0.project.id == id }!, now: self.now, calendar: self.utc) }
        let issue = parts(self.issue.id)
        XCTAssertEqual(issue.progress, "1 of 2")
        XCTAssertEqual(issue.fraction, 0.5)
        XCTAssertEqual(issue.next, "Next: Set up the sender")
        XCTAssertEqual(issue.trail?.hasPrefix("due "), true)
        XCTAssertEqual(issue.emoji, "📮")
        XCTAssertEqual(issue.title, "Ship the first issue")
        XCTAssertEqual(parts(money.id).trail, "today 14:00, 1h")
        let review = parts(self.review.id)
        XCTAssertTrue(review.repeats)
        XCTAssertEqual(review.next, "1 to-do inside. A fresh copy lands on the day.")
        XCTAssertEqual(review.trail?.hasPrefix("next "), true)
    }

    func testAddingATodoInsideATodoMakesItAProject() {
        var tree = tree()
        XCTAssertFalse(tree.projects(on: now, calendar: utc).contains { $0.project.id == sender.id })
        tree.add("Verify the address", todo: true, under: sender.id)
        let line = tree.projects(on: now, calendar: utc).first { $0.project.id == sender.id }
        XCTAssertEqual(line?.total, 1)
        XCTAssertEqual(line?.area?.id, newsletter.id)

        XCTAssertFalse(tree.projects(on: now, calendar: utc).contains { $0.project.id == questions.id })
        XCTAssertTrue(tree.linkTodo(questions.id, to: invoices.id))
        XCTAssertTrue(tree.projects(on: now, calendar: utc).contains { $0.project.id == questions.id }, "a link inside counts too")
    }

    func testTheSeedHasProjectsAcrossAreas() {
        let tree = Tree.seed(now: now)
        let lines = tree.projects(on: now, calendar: utc)
        XCTAssertFalse(lines.isEmpty)
        XCTAssertTrue(lines.allSatisfy { $0.total > 0 && $0.project.state == .open })
    }

    func testTheMemoryVaultAnswersAsTheTreeDoes() async throws {
        let tree = tree()
        let vault = MemoryVault(tree: tree, fileURL: nil)
        let records = try await vault.projects(now)
        XCTAssertEqual(records.map(\.row.bud.title), tree.projects(on: now).map(\.project.text))
        XCTAssertEqual(records.first { $0.row.bud.title == "Reader survey" }?.total, 1)
    }
}

#if canImport(SwiftUI)
@MainActor
final class ProjectsStoreTests: XCTestCase {
    func testAddingATodoInsideMakesTheOuterOneAppear() throws {
        let store = BudStore(fileURL: nil)
        let outer = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.state == .open && store.tree.todosInside($0.id).isEmpty })
        XCTAssertFalse(store.tree.projects(on: store.now).contains { $0.project.id == outer.id })
        XCTAssertNotNil(store.add("One more step", todo: true, under: outer.id))
        XCTAssertTrue(store.tree.projects(on: store.now).contains { $0.project.id == outer.id })
        XCTAssertTrue(store.isProject(outer.id))
    }
}
#endif
