import XCTest
@testable import BudKit

final class ShortcutTextTests: XCTestCase {
    func testTheSheetsWords() {
        XCTAssertEqual(ShortcutText.title, "Keyboard shortcuts")
        XCTAssertEqual(ShortcutText.note, "Click a key to record a new one.")
        XCTAssertEqual(ShortcutText.systemWideTitle, "From any app")
        XCTAssertEqual(ShortcutText.systemWideCaption, "On the Mac, with any app in front, whatever the input source.")
        XCTAssertEqual(ShortcutText.takenBySystem, "Another app or the system already answers to this key.")
        XCTAssertEqual(Command.Scope.allCases.map(ShortcutText.groupTitle), ["Everywhere", "On the canvas", "In Files", "On a page", "On the day page", "In a list", "In an area", "In the calendar"])
    }

    func testTheRecordersWords() {
        XCTAssertEqual(ShortcutText.recording, "Press keys…")
        XCTAssertEqual(ShortcutText.recordingHint, "Esc cancels.")
        XCTAssertEqual(ShortcutText.bareKeyRefused, "Hold ⌘, ⌥ or ⌃ with it: alone it would type.")
        XCTAssertEqual(ShortcutText.unnamedKey, "That key cannot be recorded.")
        XCTAssertEqual(ShortcutText.taken(by: Command.of(.soil), key: Key("j", .command)), "Soil already answers to ⌘J.")
        XCTAssertEqual(ShortcutText.wanted(by: Command.of(.goAnywhere)), "Go anywhere wants this key.")
        XCTAssertEqual(ShortcutText.reset, "Reset")
        XCTAssertEqual(ShortcutText.resetAll, "Reset all")
        XCTAssertNil(ShortcutText.changed(0), "The footer goes while every row has its default")
        XCTAssertEqual(ShortcutText.changed(1), "1 key changed from the defaults")
        XCTAssertEqual(ShortcutText.changed(2), "2 keys changed from the defaults")
    }

    func testTheSystemWideKeysComeLastInTheirOwnGroupMarkedMac() throws {
        let groups = ShortcutText.groups()
        let last = try XCTUnwrap(groups.last)
        XCTAssertEqual(last.title, ShortcutText.systemWideTitle)
        XCTAssertEqual(last.caption, ShortcutText.systemWideCaption)
        XCTAssertEqual(last.commands.map(\.id), [.capture, .goAnywhereDesktop])
        XCTAssertEqual(groups.dropLast().map(\.title), ["Everywhere", "On the canvas", "On a page"], "Files has no rows yet, so no group")
        XCTAssertTrue(groups.dropLast().allSatisfy { $0.caption == nil })
    }

    func testEveryRowOfTheTableIsOnTheSheetOfItsFaceOnce() {
        let classic = ShortcutText.groups().flatMap(\.commands).map(\.id)
        let day = ShortcutText.groups(dayFace: true).flatMap(\.commands).map(\.id)
        XCTAssertEqual(classic.count, Set(classic).count)
        XCTAssertEqual(day.count, Set(day).count)
        XCTAssertEqual(Set(classic).union(day), Set(Command.ID.allCases))
        XCTAssertEqual(Set(classic), Set(Command.all.filter { $0.face != .day }.map(\.id)))
        XCTAssertEqual(Set(day), Set(Command.all.filter { $0.face != .classic }.map(\.id)))
        XCTAssertEqual(ShortcutText.groups()[0].commands.map(\.id).first, .goAnywhere)
        XCTAssertFalse(ShortcutText.groups()[0].commands.map(\.id).contains(.capture), "A system-wide key is listed in its group alone")
        XCTAssertFalse(ShortcutText.groups()[0].commands.map(\.id).contains(.goAnywhereDesktop))
    }

    func testTheHalvesSplitWholeGroupsAroundTheMiddle() {
        let groups = ShortcutText.groups()
        let (left, right) = ShortcutText.halves(groups)
        XCTAssertEqual(left + right, groups)
        XCTAssertEqual(left.map(\.title), ["Everywhere"])
        XCTAssertEqual(right.map(\.title), ["On the canvas", "On a page", ShortcutText.systemWideTitle])
        let one = [ShortcutText.Group(title: "A", caption: nil, commands: [Command.of(.undo)])]
        XCTAssertEqual(ShortcutText.halves(one).0, one)
        XCTAssertEqual(ShortcutText.halves(one).1, [])
        XCTAssertEqual(ShortcutText.halves([]).0, [])
    }

    func testThePhoneSheetLeavesOutTheRail() throws {
        let mac = try XCTUnwrap(ShortcutText.groups(dayFace: true).first).commands.map(\.id)
        let phone = try XCTUnwrap(ShortcutText.groups(dayFace: true, phone: true).first).commands.map(\.id)
        XCTAssertTrue(mac.contains(.toggleRail))
        XCTAssertFalse(phone.contains(.toggleRail), "The iPhone has no rail yet")
        XCTAssertEqual(phone, mac.filter { $0 != .toggleRail })
    }

    func testTheSidebarsSheetListsOnlyWhatWorksThere() throws {
        let groups = ShortcutText.groups(dayFace: true)
        XCTAssertEqual(groups.map(\.title), ["Everywhere", "On a page", "On the day page", "In a list", "In an area", "In the calendar", ShortcutText.systemWideTitle])
        let everywhere = try XCTUnwrap(groups.first).commands.map(\.id)
        XCTAssertEqual(everywhere, [.goAnywhere, .undo, .shortcuts, .rowDown, .rowUp, .choose, .close, .newTodo, .today, .dayCalendar, .projects, .firstArea, .nextSidebarRow, .previousSidebarRow, .toggleRail])
        let keys = groups.flatMap(\.commands)
        for gone in [Command.ID.canvas, .files, .board, .calendar, .newUnderThis, .openInFiles, .open, .soil] {
            XCTAssertFalse(keys.contains { $0.id == gone }, "\(gone) does nothing on the sidebar's face")
        }
        XCTAssertEqual(keys.first { $0.id == .today }?.key.label, "⌘1", "⌘1 is Today here, not the canvas")
        XCTAssertFalse(ShortcutText.groups().flatMap(\.commands).contains { $0.id == .today }, "And the classic face keeps ⌘1 for the canvas")
    }

    func testThePalettesFooterNamesOnlyWhatThePickDoesOnTheFaceThatIsOn() {
        let keys = KeyLayout(defaults: UserDefaults(suiteName: "footer-\(UUID())")!, desktop: false)
        XCTAssertEqual(ShortcutText.paletteFooter(keys, dayFace: true), "↩ open · ↑↓ pick · type to search every bud · Esc close")
        XCTAssertEqual(ShortcutText.paletteFooter(keys), "↩ center on canvas · ⌘↩ open in Files · ↑↓ move · Esc back")
    }
}
