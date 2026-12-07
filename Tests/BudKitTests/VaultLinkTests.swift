import XCTest
@testable import BudKit

/// A to-do's link to something in the vault: read from its body, resolved through the tree's
/// links, drawn as the thing's mark on its row and card, and opened in the app.
final class VaultLinkTests: XCTestCase {
    private let newsletter = Bud(text: "Newsletter", order: 0)
    private lazy var guide = Bud(text: "Style guide", parent: newsletter.id, order: 0, body: "Warm, brief, plain.", emoji: "🖋️")
    private lazy var welcome = Bud(text: "Welcome series", state: .open, parent: newsletter.id, order: 1)
    private lazy var first = Bud(text: "Write the first email", state: .open, parent: welcome.id, order: 0)
    private lazy var kit = Bud(text: "Media kit", parent: newsletter.id, order: 2)
    private lazy var review = Bud(text: "Review the masthead", state: .open, parent: newsletter.id, order: 3)

    private func tree(_ extra: Bud...) -> Tree {
        Tree(buds: [newsletter, guide, welcome, first, kit, review] + extra)
    }

    private func todo(_ body: String) -> Bud {
        Bud(text: "Read it over", state: .open, parent: inboxID, order: 0, body: body)
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private var now: Date { utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))! }

    func testTheLinksToTheVaultAreReadInOrderAndWebLinksAreNot() {
        let body = """
        [[Style guide]] then [kit](Newsletter/Media%20kit.md) and [plan](https://example.org/plan)
        - [[Review the masthead]]
        ![cover](Newsletter/cover.png) and `[[in code]]` and [mail](mailto:editor@example.org)
        [Media kit](<./Newsletter/Media kit.md#contents>)
        """
        let links = LinkParser.vaultLinks(in: body)
        XCTAssertEqual(links.map(\.target), ["Style guide", "Newsletter/Media kit.md", "Review the masthead", "Newsletter/Media kit.md"])
        XCTAssertEqual(links.map(\.line), [0, 0, 1, 3])
        XCTAssertEqual(links.map(\.listed), [false, false, true, false])
        XCTAssertEqual(links.map(\.wiki), [true, false, true, false])
        XCTAssertEqual(links.map(\.alone), [nil, nil, nil, "[Media kit](<./Newsletter/Media kit.md#contents>)"])
        XCTAssertTrue(LinkParser.vaultLinks(in: "- [ ] a box, not a link\nhttps://example.org").isEmpty)
    }

    func testAPathMayHoldBracketsThatPairUp() {
        let links = LinkParser.vaultLinks(in: "[plan](Notes/Plan (draft).md) and [x](Notes/(a)(b).md) then (aside)")
        XCTAssertEqual(links.map(\.target), ["Notes/Plan (draft).md", "Notes/(a)(b).md"])
        XCTAssertTrue(LinkParser.vaultLinks(in: "[plan](Notes/Plan (draft.md").isEmpty, "a link that never closes is none")
    }

    func testAWikiLinkOrAPathNamesTheBudWithOrWithoutItsMd() {
        let tree = tree()
        XCTAssertEqual(tree.landing("Style guide"), .bud(guide.id))
        XCTAssertEqual(tree.landing("Newsletter/Style guide"), .bud(guide.id))
        XCTAssertEqual(tree.landing("Newsletter/Style guide.md"), .bud(guide.id))
        XCTAssertEqual(tree.landing("Newsletter/Media kit.md"), .bud(kit.id))
        XCTAssertNil(tree.landing("Newsletter/Press photo.png"))
    }

    func testAPathTheTitlesMissLandsOnTheVaultsBudThenOnAFileOnDisk() throws {
        let folder = URL(fileURLWithPath: "/vault")
        let places = VaultPlaces(
            folder: folder, bud: { $0 == "Newsletter/style-guide.md" ? self.guide.id : nil },
            exists: { $0.path == "/vault/Newsletter/Press photo.png" })
        let tree = tree()
        XCTAssertEqual(tree.landing("Newsletter/style-guide", places: places), .bud(guide.id), "a file named apart from its title")
        XCTAssertEqual(tree.landing("/vault/Newsletter/style-guide.md", places: places), .bud(guide.id), "a whole path inside the vault")
        XCTAssertEqual(
            tree.landing("Newsletter/Press photo.png", places: places),
            .file(folder.appendingPathComponent("Newsletter/Press photo.png")), "a file with no bud")
        XCTAssertNil(tree.landing("Newsletter/Gone.png", places: places))
        XCTAssertEqual(LinkParser.vaultRelative("/vault/Launch/Media kit.pdf", in: folder), "Launch/Media kit.pdf")
        XCTAssertEqual(LinkParser.vaultRelative("/elsewhere/a.png", in: folder), "/elsewhere/a.png")

        let photo = todo("[Press photo.png](<Newsletter/Press photo.png>)\n")
        let link = try XCTUnwrap(TodoRowParts(photo, in: TodoLookup(self.tree(photo), places: places), mixesAreas: false, now: now, calendar: utc).vault)
        XCTAssertEqual(link.title, "Press photo.png")
        XCTAssertEqual(link.symbol, "doc")
        XCTAssertEqual(link.opens, .file("Newsletter/Press photo.png"), "the row opens what the block opens")
        XCTAssertEqual(self.tree(photo).madeTime(for: photo.id), .file("Newsletter/Press photo.png"))
    }

    func testTheRowDrawsTheThingsEmojiAndTitleAndTheBodyIsNoNote() throws {
        let made = todo("[[Style guide]]\n")
        let tree = tree(made)
        let row = TodoRowParts(made, in: TodoLookup(tree), mixesAreas: false, now: now, calendar: utc)
        let link = try XCTUnwrap(row.vault)
        XCTAssertEqual(link.landing, .bud(guide.id))
        XCTAssertEqual(link.emoji, "🖋️")
        XCTAssertEqual(link.title, "Style guide", "its title, not the path")
        XCTAssertEqual(link.opens, .bud(guide.id))
        XCTAssertEqual(link.line, "[[Style guide]]")
        XCTAssertNil(row.link, "no web link")
        XCTAssertNil(row.host)
        XCTAssertFalse(row.hasNote, "the link alone is drawn as the link, not as a note")
        XCTAssertNil(TodoText.note(TodoLookup(tree).note(of: made.id), without: link.line))
    }

    func testACRLFBodyDrawsItsLinkOnce() throws {
        let made = todo("[[Style guide]]\r\nBring the proofs.\r\n")
        let tree = tree(made)
        let link = try XCTUnwrap(TodoLookup(tree).vaultLink(of: made.id))
        XCTAssertEqual(link.line, "[[Style guide]]")
        XCTAssertEqual(TodoText.note("[[Style guide]]\r\nBring the proofs.", without: link.line), "Bring the proofs.")
        XCTAssertEqual(TodoText.note(TodoLookup(tree).note(of: made.id), without: link.line), "Bring the proofs.")
    }

    func testAThingWithNoEmojiWearsTheSymbolOfItsKind() throws {
        let project = todo("[Welcome series](Newsletter/Welcome%20series.md)\nAsk the editor first.")
        let tree = tree(project)
        let link = try XCTUnwrap(TodoRowParts(project, in: TodoLookup(tree), mixesAreas: false, now: now, calendar: utc).vault)
        XCTAssertEqual(link.landing, .bud(welcome.id))
        XCTAssertNil(link.emoji)
        XCTAssertEqual(link.symbol, PageKind.project.symbol)
        XCTAssertEqual(link.title, "Welcome series")
        XCTAssertEqual(
            TodoText.note(TodoLookup(tree).note(of: project.id), without: link.line), "Ask the editor first.",
            "the rest of the body stays the note")
    }

    func testALinkThatNamesNoBudShowsItsPathAndOpensNothing() throws {
        let lost = todo("[Press photo.png](</elsewhere/Press photo.png>)\n")
        let link = try XCTUnwrap(TodoRowParts(lost, in: TodoLookup(tree(lost)), mixesAreas: false, now: now, calendar: utc).vault)
        XCTAssertNil(link.landing)
        XCTAssertEqual(link.title, "/elsewhere/Press photo.png")
        XCTAssertNil(link.opens, "a click does nothing")
    }

    func testAToDoInsideIsARowNotTheLink() throws {
        let holder = todo("- [[Review the masthead]]\nSee [[Style guide]] and https://example.org/plan")
        let row = TodoRowParts(holder, in: TodoLookup(tree(holder)), mixesAreas: false, now: now, calendar: utc)
        XCTAssertEqual(row.vault?.landing, .bud(guide.id), "the list line's to-do is inside, so the link is the next one")
        XCTAssertNil(row.vault?.line, "not alone on its line: the note draws it")
        XCTAssertEqual(row.host, "example.org", "a web link still opens in the browser")
        XCTAssertEqual(row.count, "0/1")
    }

    func testOpenOnAMadeTimeBlockOpensTheThingAndOpenToDoTheToDo() throws {
        var tree = tree()
        let slot = HourSlot(day: utc.startOfDay(for: now), start: 15 * 60, length: 60)
        let made = try XCTUnwrap(tree.makeTime(for: .bud(guide.id), named: "Style guide", in: slot, calendar: utc))
        let block = BudMenuPlace(dayFace: true, template: false, block: true, made: tree.madeTime(for: made.id))
        XCTAssertEqual(block.made, .bud(guide.id))
        let items = BudMenuModel.items(for: made.id, in: tree, kind: .document, at: block, today: now, calendar: utc)
        XCTAssertEqual(Array(items.prefix(3)), [.open, .openTodo, .rename])
        XCTAssertEqual(BudMenuItem.openTodo.label.title, "Open to-do")
        XCTAssertEqual(BudMenuModel.command(for: .open, dayFace: true), .choose, "Open keeps ↩")

        let plain = try XCTUnwrap(tree.add("Send the issue", todo: true, under: inboxID))
        tree.setWhen(plain.id, now)
        let plainBlock = BudMenuPlace(dayFace: true, template: false, block: true, made: tree.madeTime(for: plain.id))
        let plainItems = BudMenuModel.items(for: plain.id, in: tree, kind: .document, at: plainBlock, today: now, calendar: utc)
        XCTAssertEqual(plainItems.first, .open)
        XCTAssertFalse(plainItems.contains(.openTodo), "a plain to-do's block keeps Open as it is")
        let row = BudMenuModel.items(for: made.id, in: tree, kind: .document, at: BudMenuPlace(dayFace: true, made: .bud(guide.id)), today: now, calendar: utc)
        XCTAssertFalse(row.contains(.openTodo), "a row in a list is no block")
    }
}

#if canImport(SwiftUI)
/// The store opens a vault link in the app, the way the app opens the thing.
@MainActor
final class VaultLinkStoreTests: XCTestCase {
    func testALinkToTheVaultOpensItsBudAndOneToNothingOpensNothing() async throws {
        let newsletter = Bud(text: "Newsletter", order: 0)
        let guide = Bud(text: "Style guide", parent: newsletter.id, order: 0, body: "Warm, brief, plain.")
        let made = Bud(text: "Style guide", state: .open, parent: inboxID, order: 0, body: "[[Newsletter/Style guide.md]]\n")
        let vault = MemoryVault(tree: Tree(buds: [newsletter, guide, made]))
        let store = BudStore(vault: vault, devices: DeviceStore(peers: MemoryPeers(now: { Date() })))
        await store.reload()

        XCTAssertTrue(store.open(.file("Newsletter/Style guide.md")))
        XCTAssertEqual(store.center, guide.id)
        XCTAssertEqual(store.surface, .files)

        store.center = newsletter.id
        XCTAssertTrue(store.open(.bud(guide.id)))
        XCTAssertEqual(store.center, guide.id)

        store.center = newsletter.id
        XCTAssertFalse(store.open(.file("Newsletter/Press photo.png")))
        XCTAssertEqual(store.center, newsletter.id, "a link to nothing opens nothing")
    }
}
#endif
