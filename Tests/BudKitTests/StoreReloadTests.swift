import XCTest
@testable import BudKit

/// A reload asks the vault what changed and reads only those buds: the tree and the links it
/// builds must be the ones a whole snapshot gives.
final class StoreReloadTests: XCTestCase {
    /// A load that kept what it read, and what it built from it.
    private struct Loaded {
        var load = TreeLoad()
        var built: TreeLoad.Built?
        var parsed = LinkParses()
        var book = PathBook()

        var tree: Tree { built?.tree ?? Tree() }
        var links: LinkGraph { built?.links ?? LinkGraph() }

        mutating func read(_ vault: MemoryVault) async throws {
            let trashedAt = Dictionary(tree.trashed.map { ($0.id, $0.at) }, uniquingKeysWith: { a, _ in a })
            let made = try await load.read(from: vault, book: book, trashedAt: trashedAt, parsed: parsed, current: tree, links: links)
            parsed = made.parsed
            book = made.book
            built = made
        }
    }

    /// What a whole snapshot of the vault builds now, from nothing kept.
    private func fresh(_ vault: MemoryVault) async throws -> Tree {
        var load = TreeLoad()
        return try await load.read(from: vault, book: PathBook(), trashedAt: [:], parsed: LinkParses(), current: Tree(), links: LinkGraph()).tree
    }

    /// The same buds in the same places, the Trash's branches alike; when each went there is
    /// told by the caller, so it is left out.
    private func assertSame(_ a: Tree, _ b: Tree, _ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.buds, b.buds, step, file: file, line: line)
        XCTAssertEqual(a.trashed.map(\.buds), b.trashed.map(\.buds), step, file: file, line: line)
    }

    private func loaded() async throws -> (MemoryVault, Loaded) {
        let vault = MemoryVault(tree: LargeVault.tree())
        var loaded = Loaded()
        try await loaded.read(vault)
        XCTAssertEqual(loaded.built?.whole, true, "the first read takes the whole snapshot")
        await vault.resetCounts()
        return (vault, loaded)
    }

    func testEachKindOfChangeReloadsToTheTreeAWholeSnapshotGives() async throws {
        let (vault, start) = try await loaded()
        var loaded = start
        let tree = loaded.tree
        let areas = tree.children(of: rootID)
        let issues = try XCTUnwrap(tree.children(of: areas[0].id).first { $0.text == "Issue notes" })
        let notes = tree.children(of: issues.id)

        func check(_ step: String) async throws {
            await vault.resetCounts()
            try await loaded.read(vault)
            let snapshots = await vault.snapshotsTaken
            XCTAssertEqual(snapshots, 0, "\(step): no whole snapshot")
            XCTAssertEqual(loaded.built?.whole, false, step)
            let whole = try await fresh(vault)
            assertSame(loaded.tree, whole, step)
            XCTAssertEqual(loaded.built?.links, LinkGraph(whole), "\(step): the links")
        }

        _ = try await vault.rename(notes[3].path, to: "Issue 4 notes, renamed")
        try await check("a rename")
        _ = try await vault.move(notes[5].path, to: areas[2].path)
        try await check("a move")
        let trashed = try await vault.trash(areas[7].path)
        try await check("a trash")
        _ = try await vault.restore(trashed)
        try await check("a restore")
        try await vault.setBody(notes[9].path, "Now it links to [[\(notes[400].text)]] and [[Garden club]].")
        try await check("a body edit")
        _ = try await vault.create(parent: issues.path, title: "Issue 1301 notes", kind: .note, source: nil, preferredPath: nil)
        try await check("an added bud")
        await vault.externalChange { $0.remove(notes[11].id) }
        try await check("a removed bud")
        try await vault.reorder(tree.children(of: areas[1].id).map(\.path).reversed(), under: areas[1].path)
        try await check("a reorder")
        try await vault.setState(areas[4].path, .done)
        try await check("a closed area")
    }

    func testOneChangedBodyIsTheOneBudReadAndTheOneBodyParsed() async throws {
        let (vault, start) = try await loaded()
        var loaded = start
        let note = try XCTUnwrap(loaded.tree.buds.first { $0.text == "Issue 20 notes 2026-01-20" })
        let parsesBefore = loaded.parsed.parses
        try await vault.setBody(note.path, "See [[Garden club]] and [[Printing]].")
        await vault.resetCounts()
        try await loaded.read(vault)
        let read = await vault.budsRead
        let snapshots = await vault.snapshotsTaken
        XCTAssertEqual(read, [note.path], "only the changed bud is read")
        XCTAssertEqual(snapshots, 0)
        XCTAssertEqual(loaded.parsed.parses - parsesBefore, 1, "only the changed body is parsed")
        XCTAssertEqual(loaded.built?.changed, true)
        let garden = try XCTUnwrap(loaded.tree.children(of: rootID).first { $0.text == "Garden club" })
        XCTAssertTrue(loaded.built?.links.out[note.id]?.contains(garden.id) == true)
    }

    func testNothingChangedReadsNoBudAndSaysSo() async throws {
        let (vault, start) = try await loaded()
        var loaded = start
        try await loaded.read(vault)
        let read = await vault.budsRead
        XCTAssertEqual(read, [])
        XCTAssertEqual(loaded.built?.changed, false)
        XCTAssertEqual(loaded.built?.whole, false)
    }

    /// Reads `load` again against an empty tree and empty links: a read that builds anything
    /// hands back the vault's tree, one that builds nothing hands back these.
    private func readAgainstNothing(_ load: inout TreeLoad, _ vault: MemoryVault, _ loaded: Loaded) async throws -> TreeLoad.Built {
        try await load.read(from: vault, book: loaded.book, trashedAt: [:], parsed: loaded.parsed, current: Tree(), links: LinkGraph())
    }

    func testAnEmptyChangeLogReadsNothingAndBuildsNothing() async throws {
        let (vault, loaded) = try await loaded()
        var load = loaded.load
        let built = try await readAgainstNothing(&load, vault, loaded)
        let read = await vault.budsRead
        let snapshots = await vault.snapshotsTaken
        XCTAssertEqual(read, [])
        XCTAssertEqual(snapshots, 0)
        XCTAssertEqual(built.changed, false)
        XCTAssertEqual(built.whole, false)
        XCTAssertEqual(built.tree, Tree(), "the tree handed in comes back; none was built")
        XCTAssertEqual(built.links, LinkGraph(), "the links handed in come back; none were built")
        XCTAssertEqual(built.parsed.parses, loaded.parsed.parses)
    }

    func testAChangeLogOfOnlyJournalDaysReadsNoBudAndChangesNothing() async throws {
        let (vault, loaded) = try await loaded()
        var load = loaded.load
        let before = load.revision
        await vault.logChanged(["Journal/2026-11-30.md", "Journal/2026-12-01.md"])
        let built = try await readAgainstNothing(&load, vault, loaded)
        let read = await vault.budsRead
        let snapshots = await vault.snapshotsTaken
        XCTAssertEqual(read, [], "a journal day is never read as a bud")
        XCTAssertEqual(snapshots, 0)
        XCTAssertEqual(built.changed, false)
        XCTAssertEqual(built.tree, Tree(), "no tree was built")
        XCTAssertEqual(built.links, LinkGraph(), "no links were built")
        XCTAssertEqual(load.records, loaded.load.records, "the records stay")
        XCTAssertNotEqual(load.revision, before, "the revision moves past the days")

        // The next read asks from the moved revision: one changed bud is the one read.
        let note = try XCTUnwrap(loaded.tree.buds.first { $0.text == "Issue 20 notes 2026-01-20" })
        try await vault.setBody(note.path, "Proofs went out.")
        await vault.logChanged(["Journal/2026-12-02.md"])
        await vault.resetCounts()
        let next = try await readAgainstNothing(&load, vault, loaded)
        let again = await vault.budsRead
        XCTAssertEqual(again, [note.path])
        XCTAssertEqual(next.changed, true)
    }

    func testATreeNotShownIsBuiltAgainWhenNothingChanged() async throws {
        let (vault, loaded) = try await loaded()
        var load = loaded.load
        load.keepUnshown()
        let built = try await readAgainstNothing(&load, vault, loaded)
        let read = await vault.budsRead
        XCTAssertEqual(read, [], "nothing is read again")
        assertSame(built.tree, loaded.tree, "the kept records are built into a tree")
        XCTAssertEqual(built.changed, true)
        let after = try await readAgainstNothing(&load, vault, loaded)
        XCTAssertEqual(after.tree, Tree(), "once built, a read with nothing changed builds nothing")
    }

    func testOnlyARootDayFileIsAJournalDay() {
        XCTAssertTrue(TreeLoad.isJournalDay("Journal/2026-11-30.md"))
        XCTAssertFalse(TreeLoad.isJournalDay("Journal/Ideas.md"))
        XCTAssertFalse(TreeLoad.isJournalDay("Journal"))
        XCTAssertFalse(TreeLoad.isJournalDay("Journal.md"))
        XCTAssertFalse(TreeLoad.isJournalDay("Journal/2026-11-30.txt"))
        XCTAssertFalse(TreeLoad.isJournalDay("Journal/Old/2026-11-30.md"))
        XCTAssertFalse(TreeLoad.isJournalDay("Garden/Journal/2026-11-30.md"))
        XCTAssertFalse(TreeLoad.isJournalDay("Journal/2026-1-30.md"))
    }

    func testALogThatNoLongerReachesBackFallsBackToTheWholeSnapshot() async throws {
        let (vault, start) = try await loaded()
        var loaded = start
        let area = loaded.tree.children(of: rootID)[3]
        _ = try await vault.rename(area.path, to: "Readers, all of them")
        await vault.forgetChanges()
        try await loaded.read(vault)
        let snapshots = await vault.snapshotsTaken
        XCTAssertEqual(snapshots, 1)
        XCTAssertEqual(loaded.built?.whole, true)
        XCTAssertEqual(loaded.tree.bud(area.id)?.text, "Readers, all of them")
        assertSame(loaded.tree, try await fresh(vault), "after the whole snapshot")
    }

    func testWhenMostOfTheVaultChangedOneWholeSnapshotIsReadInstead() async throws {
        let (vault, start) = try await loaded()
        var loaded = start
        let issues = try XCTUnwrap(loaded.tree.buds.first { $0.text == "Issue notes" })
        // A rename of every issue note, as a folder renamed outside the app would read.
        await vault.externalChange { tree in
            for bud in tree.children(of: issues.id) { tree.update(bud.id, text: bud.text + ", filed", todo: bud.isTodo) }
        }
        try await loaded.read(vault)
        let read = await vault.budsRead
        let snapshots = await vault.snapshotsTaken
        XCTAssertEqual(read, [], "no bud is read one at a time")
        XCTAssertEqual(snapshots, 1)
        XCTAssertEqual(loaded.built?.whole, true)
        assertSame(loaded.tree, try await fresh(vault), "after the whole snapshot")
    }

    func testAFewChangesAreReadOneByOneAndManyAsAWhole() {
        XCTAssertFalse(TreeLoad.readsBetterWhole(1, of: 2_000))
        XCTAssertFalse(TreeLoad.readsBetterWhole(200, of: 2_000))
        XCTAssertTrue(TreeLoad.readsBetterWhole(201, of: 2_000))
        XCTAssertTrue(TreeLoad.readsBetterWhole(30, of: 100), "more than a quarter of a small vault")
        XCTAssertFalse(TreeLoad.readsBetterWhole(0, of: 0))
    }

    func testTheDiskOrderIsByPathLengthThenByBytes() {
        let records = ["Garden/Seeds.md", "Garden.md", "Garden", "Ärchive.md", "Zines.md", "a.md", "B.md", "A.md"].map { BudRecord(path: $0, title: $0) }
        XCTAssertEqual(BudRecord.diskOrder(records).map(\.path), ["A.md", "B.md", "a.md", "Garden", "Zines.md", "Garden.md", "Ärchive.md", "Garden/Seeds.md"])
    }

    /// Ten change notices in a row, each asking for a reload while the first runs: the reload
    /// runs once more after it, not ten times.
    @MainActor
    func testTenNoticesInARowReloadAtMostTwice() async throws {
        let (vault, start) = try await loaded()
        var loaded = start
        let reloads = Coalesced {
            try? await loaded.read(vault)
        }
        // The first reload is held at its first read, so the nine notices after it land while it
        // runs, whatever order the tasks are run in.
        await vault.holdReads(true)
        await vault.externalChange { _ = $0.add("Arrived by sync 0", todo: false, under: rootID) }
        let first = Task { @MainActor in await reloads.run() }
        while await vault.readsWaiting == 0 { await Task.yield() }
        var notices = [first]
        for n in 1..<10 {
            await vault.externalChange { _ = $0.add("Arrived by sync \(n)", todo: false, under: rootID) }
            notices.append(Task { @MainActor in await reloads.run() })
        }
        while reloads.waiting < 9 { await Task.yield() }
        await vault.holdReads(false)
        for notice in notices { await notice.value }
        let asked = await vault.changesAsked
        let snapshots = await vault.snapshotsTaken
        XCTAssertEqual(reloads.runs, 2)
        XCTAssertEqual(asked + snapshots, 2)
        XCTAssertEqual(loaded.tree.children(of: rootID).filter { $0.text.hasPrefix("Arrived by sync") }.count, 10, "the last reload saw every change")
    }
}
