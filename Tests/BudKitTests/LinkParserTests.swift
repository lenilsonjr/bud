import XCTest
@testable import BudKit

final class LinkParserTests: XCTestCase {
    private func parse(_ text: String) -> LinkedItem? {
        LinkParser.parse(URL(string: text)!)
    }

    func testAGitHubPullRequestReadsAsPRAndItsNumber() {
        let item = parse("https://github.com/fieldnotes/press/pull/482")
        XCTAssertEqual(item?.service, .github)
        XCTAssertEqual(item?.kind, .pullRequest)
        XCTAssertEqual(item?.id, "482")
        XCTAssertNil(item?.title, "a GitHub link carries no title")
        XCTAssertEqual(item?.shown, "PR #482")
        XCTAssertEqual(parse("https://www.github.com/fieldnotes/press/pull/482/files")?.id, "482", "a tab of the pull request is the same item")
    }

    func testAGitHubIssueReadsAsItsNumber() {
        let item = parse("https://github.com/fieldnotes/press/issues/17")
        XCTAssertEqual(item?.service, .github)
        XCTAssertEqual(item?.kind, .issue)
        XCTAssertEqual(item?.id, "17")
        XCTAssertEqual(item?.shown, "#17")
    }

    func testALinearIssueReadsAsItsKeyAndTitlesFromItsSlug() {
        let item = parse("https://linear.app/fieldnotes/issue/ABC-123/fix-the-welcome-email")
        XCTAssertEqual(item?.service, .linear)
        XCTAssertEqual(item?.kind, .issue)
        XCTAssertEqual(item?.id, "ABC-123")
        XCTAssertEqual(item?.title, "Fix the welcome email")
        XCTAssertEqual(item?.shown, "ABC-123")
        let bare = parse("https://linear.app/fieldnotes/issue/abc-123")
        XCTAssertEqual(bare?.id, "ABC-123")
        XCTAssertNil(bare?.title, "no slug, no title")
    }

    func testAClickUpTaskReadsAsItsId() {
        let item = parse("https://app.clickup.com/t/86b1xq7rd")
        XCTAssertEqual(item?.service, .clickup)
        XCTAssertEqual(item?.kind, .task)
        XCTAssertEqual(item?.id, "86b1xq7rd")
        XCTAssertNil(item?.title)
        XCTAssertEqual(item?.shown, "86b1xq7rd")
        XCTAssertEqual(parse("https://app.clickup.com/t/9000001/NEWS-42")?.id, "NEWS-42", "a custom task id")
    }

    func testListsOnTheServicesCarryOnlyTheMark() {
        let lists = [
            ("https://github.com/fieldnotes/press/pulls", LinkedItem.Service.github),
            ("https://github.com/fieldnotes/press/issues", .github),
            ("https://linear.app/fieldnotes/view/my-tickets-4f2a", .linear),
            ("https://linear.app/fieldnotes/team/ABC/active", .linear),
            ("https://app.clickup.com/9000001/v/li/901100200", .clickup),
        ]
        for (text, service) in lists {
            let item = parse(text)
            XCTAssertEqual(item?.service, service, text)
            XCTAssertEqual(item?.kind, .list, text)
            XCTAssertNil(item?.shown, text)
        }
    }

    func testOtherLinksAreNotLinkedItems() {
        for text in [
            "https://example.org/drafts/7",
            "https://github.com/fieldnotes/press",
            "https://github.com/fieldnotes",
            "https://gist.github.com/fieldnotes/abc",
            "https://linear.app/fieldnotes",
            "https://clickup.com/t/86b1xq7rd",
            "mailto:editor@example.org",
            "ftp://github.com/fieldnotes/press/pull/1",
        ] {
            XCTAssertNil(parse(text), text)
        }
    }

    func testEveryServiceHasAMarkAndAName() {
        for service in LinkedItem.Service.allCases {
            XCTAssertFalse(service.symbol.isEmpty)
            XCTAssertFalse(service.name.isEmpty)
        }
    }

    /// The row shows the mark and the id in place of the host when the link is a linked item.
    func testTheRowShowsTheMarkAndIdInPlaceOfTheHost() {
        let linked = Bud(text: "Review the archive pull request", state: .open, order: 0, body: "https://github.com/fieldnotes/press/pull/482")
        let plain = Bud(text: "Read the draft", state: .open, order: 1, body: "https://www.example.org/drafts/7")
        let lookup = TodoLookup(Tree(buds: [linked, plain]))
        let row = TodoRowParts(linked, in: lookup, mixesAreas: false, now: Date())
        XCTAssertEqual(row.linked?.service, .github)
        XCTAssertEqual(row.linked?.shown, "PR #482")
        let other = TodoRowParts(plain, in: lookup, mixesAreas: false, now: Date())
        XCTAssertNil(other.linked)
        XCTAssertEqual(other.host, "example.org", "any other link keeps its host")
    }
}
