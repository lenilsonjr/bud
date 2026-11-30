import XCTest
@testable import BudKit

final class JournalTests: XCTestCase {
    private func at(_ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)))
    }

    func testALineIsNamedByItsLocalDayAndTime() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        var later = utc
        later.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 3 * 3600))
        let moment = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 22, minute: 5)))
        XCTAssertEqual(JournalLine.day(moment, calendar: utc), "2026-11-30")
        XCTAssertEqual(JournalLine.time(moment, calendar: utc), "22:05")
        XCTAssertEqual(JournalLine.day(moment, calendar: later), "2026-12-01")
        XCTAssertEqual(JournalLine.time(moment, calendar: later), "01:05")
    }

    func testTextIsKeptToOneLine() {
        XCTAssertEqual(JournalLine.clean("  Up early.\nStill  tired. "), "Up early. Still tired.")
        XCTAssertNil(JournalLine.clean(" \n "))
    }

    func testALineIsSavedWithTheTimeItWasWritten() async throws {
        let vault = MemoryVault()
        let line = try await vault.addJournalLine("Slept well.", at: try at(30, 9, 10))
        XCTAssertEqual(line, JournalLine(time: "09:10", text: "Slept well."))
        let lines = try await vault.journal(try at(30, 0, 0))
        XCTAssertEqual(lines, [line])
        let otherDay = try await vault.journal(try at(29, 9, 10))
        XCTAssertEqual(otherDay, [])
    }

    func testADayReadsInTimeOrder() async throws {
        let vault = MemoryVault()
        _ = try await vault.addJournalLine("Sent the first issue to the printer.", at: try at(30, 14, 5))
        _ = try await vault.addJournalLine("Slept well.", at: try at(30, 9, 10))
        _ = try await vault.addJournalLine("Picked the masthead font.", at: try at(30, 9, 10))
        let lines = try await vault.journal(try at(30, 12, 0))
        XCTAssertEqual(lines.map(\.text), ["Slept well.", "Picked the masthead font.", "Sent the first issue to the printer."])
    }

    func testALineIsRemovedAndTheRestStays() async throws {
        let vault = MemoryVault()
        let first = try await vault.addJournalLine("Slept well.", at: try at(30, 9, 10))
        let second = try await vault.addJournalLine("Call the printer about paper weight.", at: try at(30, 10, 0))
        let removed = try await vault.removeJournalLine(first, on: try at(30, 0, 0))
        XCTAssertTrue(removed)
        let again = try await vault.removeJournalLine(first, on: try at(30, 0, 0))
        XCTAssertFalse(again)
        let lines = try await vault.journal(try at(30, 0, 0))
        XCTAssertEqual(lines, [second])
    }

    func testAnEmptyLineIsRefused() async throws {
        let vault = MemoryVault()
        do {
            _ = try await vault.addJournalLine(" \n", at: try at(30, 9, 10))
            XCTFail("An empty line was saved")
        } catch {
            XCTAssertEqual(error as? VaultError, .refused("An empty journal line"))
        }
    }

    func testTheJournalIsNotABud() async throws {
        let vault = MemoryVault()
        let before = try await vault.snapshot()
        _ = try await vault.addJournalLine("Slept well.", at: try at(30, 9, 10))
        let after = try await vault.snapshot()
        XCTAssertEqual(after, before)
        let hits = try await vault.search("Slept", limit: 10)
        XCTAssertEqual(hits, [])
    }
}
