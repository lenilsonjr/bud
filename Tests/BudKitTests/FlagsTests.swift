import XCTest
@testable import BudKit

final class FlagEnumTests: XCTestCase {
    func testTheChoicesReadAsTheirLabels() {
        XCTAssertEqual(Appearance.allCases.map(\.rawValue), ["System", "Light", "Dark"])
    }
}

#if canImport(Combine)
@MainActor
final class FlagsTests: XCTestCase {
    func testAFreshInstallHasTheDefaults() throws {
        let flags = Flags(defaults: try freshDefaults())
        XCTAssertEqual(flags.appearance, .system)
        XCTAssertFalse(flags.classic, "The Mac opens on the sidebar")
        XCTAssertEqual(flags.dayStartsHour, 7)
        XCTAssertEqual(flags.dayEndsHour, 21)
        XCTAssertEqual(flags.dayHours.preset, .usual)
    }

    func testTheDaysHoursSurviveARelaunch() throws {
        let defaults = try freshDefaults()
        let flags = Flags(defaults: defaults)
        flags.dayHours = DayHours(DayHours.whole)
        let again = Flags(defaults: defaults)
        XCTAssertEqual(again.dayStartsHour, 0)
        XCTAssertEqual(again.dayEndsHour, 24)
        XCTAssertEqual(again.dayHours.preset, .whole)
    }

    func testOneHourSetPastTheOtherMovesItAlong() throws {
        let defaults = try freshDefaults()
        let flags = Flags(defaults: defaults)
        flags.dayStartsHour = 22
        XCTAssertEqual(flags.dayHours.range, 22...23, "The last hour moves to an hour after the first")
        flags.dayEndsHour = 5
        XCTAssertEqual(flags.dayHours.range, 4...5, "The first hour moves to an hour before the last")
        flags.dayEndsHour = 30
        XCTAssertEqual(flags.dayEndsHour, 24, "Kept to the day")
        XCTAssertEqual(Flags(defaults: defaults).dayHours.range, 4...24)
        flags.dayHours = DayHours(starts: 20, ends: 23)
        XCTAssertEqual(Flags(defaults: defaults).dayHours.range, 20...23)
    }

    func testTheClassicViewsAreKeptBehindTheirFlag() throws {
        let defaults = try freshDefaults()
        let flags = Flags(defaults: defaults)
        flags.classic = true
        XCTAssertTrue(Flags(defaults: defaults).classic)
        flags.classic = false
        XCTAssertFalse(Flags(defaults: defaults).classic)
    }

    func testAChoiceIsKeptAndReadBack() throws {
        let defaults = try freshDefaults()
        let flags = Flags(defaults: defaults)
        flags.appearance = .dark
        let again = Flags(defaults: defaults)
        XCTAssertEqual(again.appearance, .dark)
    }

    func testAnUnknownStoredValueFallsBackToTheDefault() throws {
        let defaults = try freshDefaults()
        defaults.set("Sepia", forKey: Flags.Key.appearance)
        XCTAssertEqual(Flags(defaults: defaults).appearance, .system)
    }
}
#endif
