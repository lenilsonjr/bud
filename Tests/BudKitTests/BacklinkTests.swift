import XCTest
@testable import BudKit

final class BacklinkTests: XCTestCase {
    /// The newsletter world with three pages and two journal lines naming "Design notes".
    private func world() throws -> (Tree, Bud, [String: [JournalLine]]) {
        var tree = Tree.seedAsMade()
        let design = try XCTUnwrap(tree.buds.first { $0.text == "Design notes" })
        let outline = try XCTUnwrap(tree.buds.first { $0.text == "First issue outline" })
        let short = try XCTUnwrap(tree.buds.first { $0.text == "Short names read better in the inbox" })
        let roadmap = try XCTUnwrap(tree.buds.first { $0.text == "Q4 roadmap" })
        tree.setBody(outline.id, "## Story\n- Open on the spring fair.\n- Keep the tone of [[Design notes]] and sign off warmly.")
        tree.setBody(short.id, "Match the sender to [[Launch the newsletter/Design notes|the notes]].\nAgain [[Design notes]].")
        tree.setBody(roadmap.id, "Ship the letter, see [[design notes]].")
        let journal = [
            "2026-11-23": [
                JournalLine(time: "09:10", text: "Slept well."),
                JournalLine(time: "21:10", text: "Started [[Design notes]], colour and type first."),
            ],
            "2026-11-28": [JournalLine(time: "08:00", text: "Read [[Design notes]] again.")],
            "2026-11-29": [JournalLine(time: "08:00", text: "No link here, only `[[Design notes]]` in code.")],
        ]
        return (tree, design, journal)
    }

    func testEveryPageAndJournalLineThatLinksIsListedWithItsLine() throws {
        let (tree, design, journal) = try world()
        let rows = tree.linkedFrom(design.id, journal: journal)
        let outline = try XCTUnwrap(tree.buds.first { $0.text == "First issue outline" })
        let short = try XCTUnwrap(tree.buds.first { $0.text == "Short names read better in the inbox" })
        let roadmap = try XCTUnwrap(tree.buds.first { $0.text == "Q4 roadmap" })
        XCTAssertEqual(rows.map(\.source), [
            .bud(outline.id), .bud(short.id), .bud(roadmap.id),
            .journal(day: "2026-11-28", time: "08:00", index: 0), .journal(day: "2026-11-23", time: "21:10", index: 1),
        ])
        XCTAssertEqual(rows.map(\.line), [
            "Keep the tone of Design notes and sign off warmly.",
            "Match the sender to the notes.",
            "Ship the letter, see design notes.",
            "Read Design notes again.",
            "Started Design notes, colour and type first.",
        ])
        for row in rows {
            let marked = String(Array(row.line)[row.mark])
            XCTAssertTrue(["Design notes", "the notes", "design notes"].contains(marked), marked)
        }
    }

    func testTwoLikeLinesInOneMinuteAreTwoRows() throws {
        let (tree, design, _) = try world()
        let line = JournalLine(time: "08:00", text: "See [[Design notes]].")
        let rows = tree.linkedFrom(design.id, journal: ["2026-11-30": [line, line]]).filter {
            if case .journal = $0.source { return true }
            return false
        }
        XCTAssertEqual(rows.count, 2)
        XCTAssertNotEqual(rows[0].id, rows[1].id)
    }

    func testNothingLinksHereIsNoRows() throws {
        let (tree, _, journal) = try world()
        let gifts = try XCTUnwrap(tree.buds.first { $0.text == "Gift ideas" })
        XCTAssertEqual(tree.linkedFrom(gifts.id, journal: journal), [])
        XCTAssertEqual(tree.linkedFrom(UUID(), journal: journal), [])
    }

    func testARowSaysWhereItLives() throws {
        let (tree, design, journal) = try world()
        let rows = tree.linkedFrom(design.id, journal: journal)
        XCTAssertEqual(rows[0].crumb(in: tree), "Launch the newsletter")
        XCTAssertEqual(rows[0].title(in: tree), "First issue outline")
        XCTAssertEqual(rows[2].crumb(in: tree), "")
        XCTAssertEqual(rows[4].crumb(in: tree), "Journal · 21:10")
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_GB")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let title = rows[4].title(in: tree, calendar: calendar)
        XCTAssertTrue(title.contains("Monday") && title.contains("23") && title.contains("November"), title)
    }
}
