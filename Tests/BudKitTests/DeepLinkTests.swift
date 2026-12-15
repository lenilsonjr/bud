import XCTest
@testable import BudKit

/// The links the widgets open the app with.
final class DeepLinkTests: XCTestCase {
    func testEachLinkParses() {
        let id = UUID()
        XCTAssertEqual(DeepLink(URL(string: "bud://today")!), .today)
        XCTAssertEqual(DeepLink(URL(string: "bud://inbox")!), .inbox)
        XCTAssertEqual(DeepLink(URL(string: "bud://inbox/add")!), .inboxAdd)
        XCTAssertEqual(DeepLink(URL(string: "bud://\(id.uuidString)")!), .bud(id))
        XCTAssertEqual(DeepLink(URL(string: "bud://\(id.uuidString.lowercased())")!), .bud(id))
    }

    func testEachLinkReadsBackAsItself() {
        for link in [DeepLink.today, .inbox, .inboxAdd, .bud(UUID())] {
            XCTAssertEqual(DeepLink(link.url), link)
        }
        XCTAssertEqual(DeepLink.inboxAdd.url.absoluteString, "bud://inbox/add")
    }

    func testAnUnknownLinkIsNone() {
        for text in ["bud://", "bud://projects", "bud://inbox/remove", "bud://not-an-id", "bud://bud/\(UUID().uuidString)", "bud://\(UUID().uuidString)/extra",
                     "bud://today/extra", "https://today", "other://inbox"] {
            XCTAssertNil(DeepLink(URL(string: text)!), text)
        }
    }

    func testABudLinkWaitsForTheTreeToHoldItsBud() {
        var tree = Tree()
        let bud = tree.add("Call the printer", todo: true, under: inboxID)
        XCTAssertFalse(DeepLink.bud(bud.id).waits(in: tree))
        XCTAssertTrue(DeepLink.bud(UUID()).waits(in: tree), "Not read yet, as on a cold launch")
        XCTAssertFalse(DeepLink.inboxAdd.waits(in: Tree()))
        XCTAssertFalse(DeepLink.today.waits(in: Tree()))
    }
}
