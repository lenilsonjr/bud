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
        XCTAssertEqual(flags.dayHours.range, 7...21)
        XCTAssertEqual(flags.dayHours.preset, .usual)
    }

    func testTheDaysHoursSurviveARelaunch() throws {
        let defaults = try freshDefaults()
        let flags = Flags(defaults: defaults)
        flags.dayHours = .whole
        let again = Flags(defaults: defaults)
        XCTAssertEqual(again.dayHours.range, 0...24)
        XCTAssertEqual(again.dayHours.preset, .whole)
    }

    func testAnyPairOfHoursIsKept() throws {
        let defaults = try freshDefaults()
        let flags = Flags(defaults: defaults)
        flags.dayHours = flags.dayHours.starting(at: 22)
        XCTAssertEqual(Flags(defaults: defaults).dayHours.range, 22...23)
        flags.dayHours = DayHours(starts: 5, ends: 23)
        XCTAssertEqual(Flags(defaults: defaults).dayHours.range, 5...23)
        XCTAssertNil(Flags(defaults: defaults).dayHours.preset)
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
