import XCTest
@testable import BudKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Every request any URLSession makes while it is registered fails and is counted, so a test
/// can show a code path asks nothing of the network.
final class NoNetwork: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var seen = 0

    static var requests: Int { lock.lock(); defer { lock.unlock() }; return seen }

    override class func canInit(with request: URLRequest) -> Bool {
        lock.lock(); seen += 1; lock.unlock()
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

/// Checking a linked item checks it in Bud only: nothing is sent to the service it points at.
final class LinkedItemToggleTests: XCTestCase {
    override func setUp() {
        super.setUp()
        URLProtocol.registerClass(NoNetwork.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(NoNetwork.self)
        super.tearDown()
    }

    private let linked = Bud(text: "Review the archive pull request", state: .open, order: 0, body: "https://github.com/fieldnotes/press/pull/482")

    func testCheckingALinkedItemTouchesNoNetwork() {
        var tree = Tree(buds: [linked])
        let before = NoNetwork.requests
        tree.toggle(linked.id)
        XCTAssertEqual(tree.bud(linked.id)?.state, .done)
        let row = TodoRowParts(tree.bud(linked.id)!, in: TodoLookup(tree), mixesAreas: false, now: Date())
        XCTAssertTrue(row.done)
        XCTAssertEqual(row.linked?.shown, "PR #482", "reading the link is the URL alone")
        tree.toggle(linked.id)
        XCTAssertEqual(tree.bud(linked.id)?.state, .open)
        XCTAssertEqual(NoNetwork.requests, before, "no request left Bud")
    }

    #if canImport(SwiftUI)
    @MainActor
    func testTheStoresCheckboxTouchesNoNetwork() async {
        let store = BudStore(vault: MemoryVault(tree: Tree(buds: [linked])))
        await store.reload()
        let before = NoNetwork.requests
        store.toggle(linked.id)
        await store.settle()
        XCTAssertEqual(store.tree.bud(linked.id)?.state, .done)
        XCTAssertEqual(NoNetwork.requests, before, "no request left Bud")
    }
    #endif
}
