import XCTest
@testable import BudKit

final class ModalTests: XCTestCase {
    func testAddingUnderTheHubPlantsOnTheCanvas() {
        XCTAssertEqual(Modal.adding(under: rootID), .add(parent: rootID))
        let other = UUID()
        XCTAssertEqual(Modal.adding(under: other), .add(parent: other))
    }

    func testEachModalHasItsOwnIdentity() {
        let a = UUID()
        let b = UUID()
        XCTAssertNotEqual(Modal.add(parent: a).id, Modal.add(parent: b).id)
        XCTAssertNotEqual(Modal.add(parent: a).id, Modal.capture.id)
        XCTAssertEqual(Modal.add(parent: a).id, Modal.add(parent: a).id)
        let sheets: [Modal] = [.connectMail(account: nil), .connectCalendar, .connectLinear, .calendars(account: "x"), .connectGitHub, .connectClickUp]
        XCTAssertEqual(Set(sheets.map(\.id)).count, sheets.count, "each connect sheet is its own modal")
    }

    func testCardWidthIs480OrTheWindowMinus32WhenNarrower() {
        XCTAssertEqual(ModalMetrics.cardWidth(window: 1400), 480)
        XCTAssertEqual(ModalMetrics.cardWidth(window: 512), 480)
        XCTAssertEqual(ModalMetrics.cardWidth(window: 390), 358)
        XCTAssertEqual(ModalMetrics.cardWidth(window: 20), 0, "a window caught mid-resize asks for no negative width")
    }

    func testACardIsNoTallerThanTheWindowLessItsMargins() {
        XCTAssertEqual(ModalMetrics.cardHeight(window: 852), 820, "an iPhone's window leaves 16 pt above and below")
        XCTAssertEqual(ModalMetrics.cardHeight(window: 20), 0)
    }

    func testTheShortcutsSheetIsAWideCardUntilTheWindowIsNarrower() {
        XCTAssertEqual(Modal.shortcuts.width, 720)
        XCTAssertEqual(Modal.settings.width, 480)
        XCTAssertEqual(ModalMetrics.cardWidth(window: 1400, card: Modal.shortcuts.width), 720)
        XCTAssertEqual(ModalMetrics.cardWidth(window: 700, card: Modal.shortcuts.width), 668)
        XCTAssertNotEqual(Modal.shortcuts.id, Modal.settings.id)
    }

    func testCardMetricsFollowTheKit() {
        XCTAssertEqual(ModalMetrics.padding, 24)
        XCTAssertEqual(ModalMetrics.appearScale, 0.96)
        XCTAssertEqual(ModalMetrics.appearDuration, 0.18)
        XCTAssertEqual(Radius.xl, 22)
    }

    func testButtonMetricsFollowTheKit() {
        XCTAssertEqual(ButtonMetrics.cornerRadius, 8)
        XCTAssertEqual(ButtonMetrics.verticalPadding, 7)
        XCTAssertEqual(ButtonMetrics.horizontalPadding, 12)
        XCTAssertEqual(ButtonMetrics.iconSize, 14)
        XCTAssertEqual(ButtonMetrics.labelSize, 13)
        XCTAssertEqual(ButtonMetrics.pressedOpacity, 0.85)
    }

    func testOnlyTagIsASheetOnACompactWidth() {
        let id = UUID()
        XCTAssertTrue(Modal.tag(id: id).sheetWhenCompact)
        XCTAssertFalse(Modal.moveTo(id: id).sheetWhenCompact)
        XCTAssertFalse(Modal.emoji(id: id).sheetWhenCompact)
        XCTAssertFalse(Modal.settings.sheetWhenCompact)
    }
}
