#if canImport(SwiftUI)
import XCTest
@testable import BudKit

/// The store over a memory vault: every change goes to the vault and the tree is what comes back.
@MainActor
final class StoreVaultTests: XCTestCase {
    private func loaded() async -> (BudStore, MemoryVault) {
        let vault = MemoryVault(tree: Tree.seedAsMade())
        let store = BudStore(vault: vault)
        await store.reload()
        await store.started()
        return (store, vault)
    }

    /// The same over the seed laid out in areas, as the sidebar reads a vault.
    private func laidOut() async -> (BudStore, MemoryVault) {
        let vault = MemoryVault(tree: Tree.seed())
        let store = BudStore(vault: vault)
        await store.reload()
        await store.started()
        return (store, vault)
    }

    private func titles(_ records: [BudRecord]) -> Set<String> { Set(records.map(\.title)) }

    /// Waits until `condition` holds, for up to two seconds, so a slow runner gets the time it
    /// needs and a fast one none more.
    private func until(_ condition: () -> Bool) async {
        let end = Date().addingTimeInterval(2)
        while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    /// The store reads the time from its device store: the seed, a capture and `now` all agree.
    func testAStoreOnAFixedClockSeedsCapturesAndReadsThatMoment() throws {
        let clock: @Sendable () -> Date = { Tree.stillNow }
        let devices = DeviceStore(peers: MemoryPeers(now: clock), now: clock)
        let store = BudStore.asMade(devices: devices)
        XCTAssertEqual(store.now, Tree.stillNow)
        let seed = Tree.seedAsMade(now: Tree.stillNow)
        XCTAssertEqual(store.tree.buds.map(\.id), seed.buds.map(\.id))
        XCTAssertEqual(store.tree.buds.map(\.created), seed.buds.map(\.created))
        XCTAssertEqual(store.tree.today(on: store.now).due.map(\.text), ["Verify the address"])
        let captured = try XCTUnwrap(store.capture("Call the printer", source: "mac"))
        XCTAssertEqual(captured.created, Tree.stillNow)
        XCTAssertEqual(store.tree.bud(captured.id)?.created, Tree.stillNow)
        XCTAssertTrue(store.isFresh(captured.id))
    }

    func testTheStoreLoadsTheSnapshotIntoItsTree() async {
        let (store, vault) = await loaded()
        let records = try? await vault.snapshot()
        XCTAssertEqual(store.tree.buds.count, records?.filter { $0.place != .trash }.count)
        XCTAssertEqual(store.tree.children(of: rootID).first?.text, "Launch the newsletter")
    }

    /// ⌘N on a ringed to-do: a new one right after it, on its day, and the order reaches the vault.
    func testAToDoMadeAfterTheRingedOneLandsRightAfterItOnItsDay() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let ringed = try XCTUnwrap(store.add("Book the printer", todo: true, under: thread.id))
        let next = try XCTUnwrap(store.add("Proof the cover", todo: true, under: thread.id))
        store.setWhen(ringed.id, store.today)
        let made = try XCTUnwrap(store.addAfter(ringed.id))
        XCTAssertEqual(made.text, "New to-do")
        XCTAssertTrue(made.isTodo)
        XCTAssertEqual(made.when, store.today, "On the ringed one's day, so it shows on the same list")
        let order = store.tree.children(of: thread.id).map(\.id)
        XCTAssertEqual(order.firstIndex(of: made.id), order.firstIndex(of: ringed.id).map { $0 + 1 })
        XCTAssertEqual(order.firstIndex(of: next.id), order.firstIndex(of: made.id).map { $0 + 1 })
        await store.settle()
        XCTAssertEqual(store.tree.children(of: thread.id).map(\.id), order, "The vault keeps the order")
        XCTAssertEqual(store.tree.bud(made.id)?.when, store.today)
        let again = try XCTUnwrap(store.addAfter(made.id))
        XCTAssertEqual(again.text, "New to-do 2", "A free name beside the first")
    }

    /// The lines an area's to-dos list draws, as the area page reads them.
    private func areaLines(_ store: BudStore, _ area: UUID, _ focus: TodoFocus) -> [TodoLine] {
        let ids = store.areaListing(area, contents: FolderContents()).todos
        return TodoLine.lines(ids, in: TodoLookup(store.tree), unfolded: focus.unfolded, open: focus.open)
    }

    private func routines(_ store: BudStore) throws -> Bud {
        try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Routines" })
    }

    func testCommandDeleteOnARingedToDoInAnAreaTrashesItAndTheRingMovesOn() async throws {
        let (store, _) = await loaded()
        let area = try routines(store)
        let water = try XCTUnwrap(store.add("Water the ferns", todo: true, under: area.id))
        _ = try XCTUnwrap(store.add("Sweep the porch", todo: true, under: area.id))
        let focus = TodoFocus()
        let areaKeys = KeyLayout(defaults: UserDefaults(suiteName: "area-list-keys-\(UUID())")!, desktop: false)
        var shown = areaLines(store, area.id, focus)
        let ids = shown.map(\.id)
        XCTAssertTrue(ids.contains(TodoLine.id(water.id, under: nil)))
        // ↓ from the top of the page rings the first to-do; the page leaves ⌘⌫ to the list then.
        guard case .ring(let ring) = DayKeys.areaStep(row: nil, ring: nil, by: 1, todos: ids, rows: ["folder"]) else {
            return XCTFail("Down from the top rings a to-do")
        }
        focus.selected = ring
        XCTAssertNil(DayKeys.areaAction(for: Key(.delete, .command), gallery: false, ringed: focus.selected != nil, in: areaKeys))
        XCTAssertEqual(DayKeys.listAction(for: Key(.delete, .command), in: areaKeys, ringKeys: true), .trash)
        let line = try XCTUnwrap(focus.selectedLine(in: shown))
        let next = DayKeys.after(removing: line.id, in: ids)
        let title = store.tree.title(of: line.bud.id)
        focus.letGo(line, in: shown)
        store.trash(line.bud.id)
        XCTAssertEqual(focus.selected, next, "The ring moves to the next line")
        XCTAssertNil(store.tree.bud(line.bud.id))
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Trashed \(title)", "Once the vault has taken it")
        shown = areaLines(store, area.id, focus)
        XCTAssertFalse(shown.contains { $0.bud.id == line.bud.id })
        XCTAssertTrue(shown.contains { $0.id == next }, "The ringed line is still shown")
        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        XCTAssertNotNil(store.tree.bud(line.bud.id), "Undo puts it back")
    }

    func testCommandNOnARingedToDoInAnAreaAddsOneAfterItInTheAreaWithNoDay() async throws {
        let (store, _) = await loaded()
        let area = try routines(store)
        let water = try XCTUnwrap(store.add("Water the ferns", todo: true, under: area.id))
        let sweep = try XCTUnwrap(store.add("Sweep the porch", todo: true, under: area.id))
        let focus = TodoFocus()
        let shown = areaLines(store, area.id, focus)
        focus.selected = TodoLine.id(water.id, under: nil)
        let place = DayKeys.newPlace(ring: focus.selected, listHasKeys: true, lines: shown.map(\.id))
        guard case .after(let ring) = place, let line = shown.first(where: { $0.id == ring }) else {
            return XCTFail("⌘N goes after the ringed to-do")
        }
        let insertion = DayKeys.insertion(after: line, parent: store.tree.bud(line.bud.id)?.parent)
        let made = try XCTUnwrap(store.addTodo(at: insertion))
        focus.made(made.id, at: insertion, from: line)
        XCTAssertEqual(made.parent, area.id, "In the area")
        XCTAssertNil(made.when, "With no day")
        let order = store.tree.children(of: area.id).map(\.id)
        XCTAssertEqual(order.firstIndex(of: made.id), order.firstIndex(of: water.id).map { $0 + 1 })
        XCTAssertEqual(order.firstIndex(of: sweep.id), order.firstIndex(of: made.id).map { $0 + 1 })
        XCTAssertEqual(focus.selected, TodoLine.id(made.id, under: nil), "The ring is on the new to-do")
        await store.settle()
        XCTAssertEqual(store.tree.children(of: area.id).map(\.id), order)
        XCTAssertNil(store.tree.bud(made.id)?.when)
    }

    /// ⇧⌘N on a ringed to-do: a new one first inside it.
    func testAToDoMadeInsideTheRingedOneIsItsFirst() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let ringed = try XCTUnwrap(store.add("Book the printer", todo: true, under: thread.id))
        let older = try XCTUnwrap(store.add("Ask for a quote", todo: true, under: ringed.id))
        let made = try XCTUnwrap(store.addInside(ringed.id))
        XCTAssertEqual(store.tree.children(of: ringed.id).map(\.id), [made.id, older.id])
        XCTAssertNil(made.when)
        await store.settle()
        XCTAssertEqual(store.tree.children(of: ringed.id).map(\.id), [made.id, older.id])
        XCTAssertNil(store.addInside(UUID()), "No to-do, nothing made")
    }

    /// ⌘↑ and ⌘↓: a line trades places with its neighbour on the level shown, never with a
    /// to-do that lives elsewhere; Undo trades back.
    func testMovingALineTradesPlacesWithinItsLevel() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let holder = try XCTUnwrap(store.add("Book the printer", todo: true, under: thread.id))
        let first = try XCTUnwrap(store.add("Ask for a quote", todo: true, under: holder.id))
        let second = try XCTUnwrap(store.add("Pick the paper", todo: true, under: holder.id))
        let elsewhere = try XCTUnwrap(store.add("Proof the cover", todo: true, under: thread.id))
        let level = [first.id, second.id, elsewhere.id]
        XCTAssertTrue(store.moveLine(second.id, by: -1, in: level))
        XCTAssertEqual(store.tree.children(of: holder.id).map(\.id), [second.id, first.id])
        XCTAssertFalse(store.moveLine(second.id, by: -1, in: [second.id, first.id]), "Held at the top")
        XCTAssertFalse(store.moveLine(first.id, by: 1, in: [second.id, first.id, elsewhere.id]), "Not past its parent's own")
        await store.settle()
        XCTAssertEqual(store.tree.children(of: holder.id).map(\.id), [second.id, first.id])
        store.toasts.current?.action.undo?()
        await until { store.tree.children(of: holder.id).map(\.id) == [first.id, second.id] }
        await store.settle()
        XCTAssertEqual(store.tree.children(of: holder.id).map(\.id), [first.id, second.id])
    }

    func testAddingABudReachesTheVault() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let planted = try XCTUnwrap(store.add("Book the printer", todo: true, under: thread.id))
        await store.settle()
        let records = try await vault.snapshot()
        let record = try XCTUnwrap(records.first { $0.path == planted.id.uuidString })
        XCTAssertEqual(record.title, "Book the printer")
        XCTAssertEqual(record.kind, .todo)
        XCTAssertEqual(record.parent, thread.id.uuidString)
        XCTAssertEqual(store.tree.bud(planted.id)?.text, "Book the printer")
    }

    func testARenameRewritesTheLinksToTheBudAndUndoPutsThemBack() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let other = try XCTUnwrap(store.tree.children(of: rootID).dropFirst().first)
        store.setBody(other.id, "See [[\(thread.text)|the launch]].")
        store.update(thread.id, text: "Ship the newsletter", todo: thread.isTodo)
        await store.settle()
        XCTAssertEqual(store.tree.bud(other.id)?.body, "See [[Ship the newsletter|the launch]].")
        XCTAssertEqual(store.toasts.current?.action.message, "Updated links in 1 bud")
        let records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == other.id.uuidString }?.body, "See [[Ship the newsletter|the launch]].")
        store.toasts.current?.action.undo?()
        for _ in 0..<200 where store.tree.bud(thread.id)?.text != thread.text { try? await Task.sleep(for: .milliseconds(10)) }
        await store.settle()
        XCTAssertEqual(store.tree.bud(thread.id)?.text, thread.text)
        XCTAssertEqual(store.tree.bud(other.id)?.body, "See [[\(thread.text)|the launch]].")
    }

    func testATagRenameUndonePutsEveryBudBack() async throws {
        let (store, vault) = await loaded()
        let a = try XCTUnwrap(store.tree.children(of: rootID).first)
        let b = try XCTUnwrap(store.tree.children(of: rootID).dropFirst().first)
        store.addTag(a.id, "home")
        store.setBody(b.id, "Milk #home")
        await store.settle()
        store.renameTag("home", to: "house")
        XCTAssertEqual(store.tree.bud(a.id)?.tags, ["house"])
        // The toast comes once the rename has reached the vault.
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message.hasPrefix("Renamed #home to #house in"), true)
        store.toasts.current?.action.undo?()
        for _ in 0..<200 where store.tree.bud(b.id)?.body != "Milk #home" { try? await Task.sleep(for: .milliseconds(10)) }
        await store.settle()
        XCTAssertEqual(store.tree.bud(a.id)?.tags, ["home"])
        XCTAssertEqual(store.tree.bud(b.id)?.body, "Milk #home")
        let records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == a.id.uuidString }?.tags, ["home"])
    }

    func testRemovingATagTheBodyAlsoHasCanBeUndone() async throws {
        let (store, _) = await loaded()
        let a = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(a.id, "home")
        store.setBody(a.id, "#home too")
        await store.settle()
        store.removeTag(a.id, "home")
        await store.settle()
        XCTAssertEqual(store.tree.bud(a.id)?.tags, [])
        store.toasts.current?.action.undo?()
        for _ in 0..<200 where store.tree.bud(a.id)?.tags != ["home"] { try? await Task.sleep(for: .milliseconds(10)) }
        await store.settle()
        XCTAssertEqual(store.tree.bud(a.id)?.tags, ["home"])
    }

    func testUndoingARemovePutsTheTagBackInItsPlace() async throws {
        let (store, vault) = await loaded()
        let a = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(a.id, "home")
        store.addTag(a.id, "errands")
        await store.settle()
        store.removeTag(a.id, "home")
        await store.settle()
        XCTAssertEqual(store.tree.bud(a.id)?.tags, ["errands"])
        store.toasts.current?.action.undo?()
        for _ in 0..<200 where store.tree.bud(a.id)?.tags != ["home", "errands"] { try? await Task.sleep(for: .milliseconds(10)) }
        await store.settle()
        XCTAssertEqual(store.tree.bud(a.id)?.tags, ["home", "errands"])
        let records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == a.id.uuidString }?.tags, ["home", "errands"])
    }

    func testATickedTagFollowsARename() async throws {
        let (store, _) = await loaded()
        let a = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(a.id, "home")
        store.addTag(a.id, "house")
        await store.settle()
        store.canvasFacets = [.openTodos, .tag("Home"), .tag("house")]
        // The rows follow once the rename has landed.
        store.renameTag("home", to: "house")
        await store.settle()
        XCTAssertEqual(store.canvasFacets.map(\.name), ["Open to-dos", "#house"])
        store.renameTag("house", to: "place")
        await store.settle()
        XCTAssertEqual(store.canvasFacets.map(\.name), ["Open to-dos", "#place"])
        store.toasts.current?.action.undo?()
        // The undo's write and the reload after it, which reads off the main thread.
        for _ in 0..<200 where store.canvasFacets.map(\.name) != ["Open to-dos", "#house"] {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.canvasFacets.map(\.name), ["Open to-dos", "#house"])
        await store.settle()
    }

    func testALinkedRowTakesItsBudsNewTitleAndGoesWithTheBud() async throws {
        let (store, _) = await loaded()
        let a = try XCTUnwrap(store.tree.children(of: rootID).first)
        let facet = LensFacet.linked(a.id, title: a.text)
        store.canvasFacets = [facet]
        store.update(a.id, text: "Renamed here", todo: a.isTodo)
        await store.settle()
        XCTAssertEqual(store.facetName(facet), "Linked to Renamed here")
        store.trash(a.id)
        await store.settle()
        XCTAssertEqual(store.canvasFacets, [facet], "a bud in the Trash can come back")
        store.freshStart(sample: false)
        await store.settle()
        XCTAssertEqual(store.canvasFacets, [], "a bud gone for good takes its row with it")
    }

    func testAFreshStartEmptiesTheVaultAndTheTrash() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.trash(thread.id)
        await store.settle()
        XCTAssertFalse(store.tree.trashed.isEmpty)
        store.center = try XCTUnwrap(store.tree.children(of: rootID).first?.id)
        store.freshStart(sample: false)
        await store.settle()
        XCTAssertTrue(store.tree.buds.isEmpty)
        XCTAssertTrue(store.tree.trashed.isEmpty)
        XCTAssertEqual(store.center, rootID)
        let records = try await vault.snapshot()
        XCTAssertTrue(records.isEmpty)
        XCTAssertEqual(store.toasts.current?.action.message, "Started over")
        XCTAssertNil(store.toasts.current?.action.undo)
    }

    func testAFreshStartCanPlantTheSampleWorldAgain() async throws {
        let vault = MemoryVault(tree: Tree())
        let store = BudStore(vault: vault)
        await store.reload()
        XCTAssertTrue(store.tree.buds.isEmpty)
        store.freshStart(sample: true)
        await store.settle()
        // The sample as it ships: the loose project above the areas, the others inside them.
        XCTAssertEqual(store.tree.children(of: rootID).map(\.text), ["Q4 roadmap", "Routines", "Gift ideas", "Side project"])
        let records = try await vault.snapshot()
        XCTAssertEqual(titles(records), titles(Tree.seed().records()))
        XCTAssertEqual(OldBuds.shape(of: store.tree), OldBuds.shape(of: Tree.seed()), "Each bud where the sample puts it")
        XCTAssertEqual(store.toasts.current?.action.message, "Started over with the sample vault")
    }

    func testACaptureLandsInTheVaultsInbox() async throws {
        let (store, vault) = await loaded()
        let bud = try XCTUnwrap(store.capture("Buy stamps", source: "mac"))
        await store.settle()
        let record = try await vault.snapshot().first { $0.path == bud.id.uuidString }
        XCTAssertEqual(record?.place, .inbox)
        XCTAssertEqual(record?.source, "mac")
        XCTAssertEqual(store.tree.inbox().last?.text, "Buy stamps")
    }

    func testABudPlantedOnEverythingIsATopLevelFileNotAnInboxOne() async throws {
        let (store, vault) = await loaded()
        let bud = try XCTUnwrap(store.plant("A new thread", todo: false, at: PlantTarget.forCenter(rootID)))
        await store.settle()
        let record = try await vault.snapshot().first { $0.path == bud.id.uuidString }
        XCTAssertNotNil(record)
        XCTAssertNil(record?.parent, "Everything is the top level")
        XCTAssertNotEqual(record?.place, .inbox)
        XCTAssertTrue(store.tree.children(of: rootID).contains { $0.id == bud.id })
    }

    func testASwapReachesTheVaultAndUndoTradesBack() async throws {
        let (store, vault) = await loaded()
        let threads = store.tree.children(of: rootID).map(\.id)
        XCTAssertTrue(store.swap(threads[0], threads[1]))
        await store.settle()
        var top = try await vault.snapshot().filter { $0.parent == nil && $0.place == .everything }.map(\.path)
        XCTAssertEqual(Array(top.prefix(2)), [threads[1].uuidString, threads[0].uuidString])
        XCTAssertEqual(store.toasts.current?.action.message, "Swapped")
        store.toasts.current?.action.undo?()
        try await Task.sleep(nanoseconds: 50_000_000)
        await store.settle()
        top = try await vault.snapshot().filter { $0.parent == nil && $0.place == .everything }.map(\.path)
        XCTAssertEqual(Array(top.prefix(2)), [threads[0].uuidString, threads[1].uuidString])
        XCTAssertFalse(store.swap(threads[0], threads[0]))
    }

    func testMovingLaterTradesPlacesWithTheNextSiblingAndStopsAtTheEnd() async throws {
        let (store, vault) = await loaded()
        let threads = store.tree.children(of: rootID).map(\.id)
        XCTAssertTrue(store.shift(threads[0], by: 1))
        await store.settle()
        let top = try await vault.snapshot().filter { $0.parent == nil && $0.place == .everything }.map(\.path)
        XCTAssertEqual(Array(top.prefix(2)), [threads[1].uuidString, threads[0].uuidString])
        XCTAssertEqual(store.toasts.current?.action.message, "Moved later")
        XCTAssertFalse(store.shift(threads[1], by: -1), "Already first")
    }

    func testEditingTickingAndPinningReachTheVault() async throws {
        let (store, vault) = await loaded()
        let verify = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Verify the address" })
        store.update(verify.id, text: "Verify the sender address", todo: true)
        store.setBody(verify.id, "Check the records.")
        store.setPinned(verify.id, true)
        store.tick(verify.id)
        await store.settle()
        let record = try await vault.snapshot().first { $0.path == verify.id.uuidString }
        XCTAssertEqual(record?.title, "Verify the sender address")
        XCTAssertEqual(record?.body, "Check the records.")
        XCTAssertEqual(record?.pinned, true)
        XCTAssertEqual(record?.state, .done)
        XCTAssertEqual(store.tree.bud(verify.id)?.state, .done)
        store.tick(verify.id)
        await store.settle()
        let reopened = try await vault.snapshot().first { $0.path == verify.id.uuidString }
        XCTAssertEqual(reopened?.state, .open)
    }

    func testMoveReachesTheVaultAndUndoMovesItBack() async throws {
        let (store, vault) = await loaded()
        let name = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" })
        let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" })
        XCTAssertTrue(store.move(name.id, under: roadmap.id))
        await store.settle()
        let moved = try await vault.snapshot().first { $0.path == name.id.uuidString }
        XCTAssertEqual(moved?.parent, roadmap.id.uuidString)
        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        let back = try await vault.snapshot().first { $0.path == name.id.uuidString }
        XCTAssertEqual(back?.parent, name.parent.uuidString)
    }

    func testTrashRestoreAndUndoGoThroughTheVault() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        let before = store.tree
        store.trash(thread.id)
        await store.settle()
        XCTAssertNil(store.tree.bud(thread.id))
        XCTAssertEqual(store.tree.trashed.count, 1)
        var records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == thread.id.uuidString }?.place, .trash)
        XCTAssertEqual(store.toasts.current?.action.message, "Trashed Launch the newsletter")

        store.restore(thread.id)
        await store.settle()
        XCTAssertEqual(store.tree, before)
        XCTAssertEqual(store.toasts.current?.action.message, "Restored Launch the newsletter")
        records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == thread.id.uuidString }?.place, .everything)

        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        XCTAssertNil(store.tree.bud(thread.id))
        XCTAssertEqual(store.tree.trashed.count, 1)
    }

    func testDeletingForeverAndEmptyingTheTrashReachTheVault() async throws {
        let (store, vault) = await loaded()
        let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" })
        let language = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Learn a language" })
        store.trash(roadmap.id)
        store.trash(language.id)
        store.deleteForever(roadmap.id)
        await store.settle()
        XCTAssertEqual(store.tree.trashed.map(\.id), [language.id])
        store.emptyTrash()
        await store.settle()
        XCTAssertTrue(store.tree.trashed.isEmpty)
        let records = try await vault.snapshot()
        XCTAssertEqual(records.filter { $0.place == .trash }.count, 0)
    }

    func testAWatchCallbackReloadsTheTree() async throws {
        let (store, vault) = await loaded()
        try await Task.sleep(for: .milliseconds(100))
        await vault.externalChange { $0.add("Added in the folder", todo: false, under: rootID) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNotNil(store.tree.children(of: rootID).first { $0.text == "Added in the folder" })
    }

    func testTenChangeNoticesInARowReloadAtMostTwice() async throws {
        let (store, vault) = await loaded()
        let before = store.reloadRuns
        // The first notice's reload is held at its first read, so the nine after it land while
        // it runs, whatever order the tasks are run in.
        await vault.holdReads(true)
        await vault.externalChange { _ = $0.add("Arrived by sync 0", todo: false, under: rootID) }
        while await vault.readsWaiting == 0 { await Task.yield() }
        var edits: [(inout Tree) -> Void] = []
        for n in 1..<10 { edits.append { tree in _ = tree.add("Arrived by sync \(n)", todo: false, under: rootID) } }
        await vault.externalChanges(edits)
        while store.refreshesWaiting < 9 { await Task.yield() }
        await vault.holdReads(false)
        while store.refreshesWaiting > 0 { await Task.yield() }
        // The held reload, and the one the nine folded into.
        XCTAssertEqual(store.reloadRuns - before, 2)
        XCTAssertEqual(store.tree.children(of: rootID).filter { $0.text.hasPrefix("Arrived by sync") }.count, 10)
    }

    func testOneChangedFileReloadsThatBudAlone() async throws {
        let (store, vault) = await loaded()
        await until { store.refreshesWaiting == 0 }
        let name = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" })
        let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" })
        await vault.resetCounts()
        await vault.externalChange { $0.setBody(name.id, "Ask the [[Q4 roadmap]] first.") }
        await until { store.tree.bud(name.id)?.body == "Ask the [[Q4 roadmap]] first." && store.refreshesWaiting == 0 }
        let read = await vault.budsRead
        let snapshots = await vault.snapshotsTaken
        XCTAssertEqual(read, [name.path])
        XCTAssertEqual(snapshots, 0)
        XCTAssertEqual(store.tree.bud(name.id)?.body, "Ask the [[Q4 roadmap]] first.")
        XCTAssertEqual(store.links.out[name.id], [roadmap.id])
    }

    func testAReloadInFlightWhileABudIsPlantedKeepsThePlantedBud() async throws {
        let (store, vault) = await loaded()
        await vault.holdReads(true)
        let reloading = Task { await store.reload() }
        while await vault.readsWaiting == 0 { await Task.yield() }
        let planted = try XCTUnwrap(store.add("Planted while reading", todo: false, under: rootID))
        store.center = planted.id
        // The plant reaches the vault while the reload is still reading.
        while await vault.tree.bud(planted.id) == nil { await Task.yield() }
        await vault.holdReads(false)
        await reloading.value
        await store.settle()
        await store.reload()
        XCTAssertEqual(store.tree.bud(planted.id)?.text, "Planted while reading")
        XCTAssertEqual(store.center, planted.id, "the page stays on the planted bud")
    }

    func testTheCenterStaysPutAcrossReloadsUntilItsBudIsGone() async throws {
        let (store, vault) = await loaded()
        let name = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" })
        store.center = name.id
        await vault.externalChange { $0.add("Added in the folder", todo: false, under: rootID) }
        await store.reload()
        XCTAssertEqual(store.center, name.id)
        XCTAssertNotNil(store.tree.children(of: rootID).first { $0.text == "Added in the folder" })
        await vault.externalChange { $0.remove(name.id) }
        await store.reload()
        XCTAssertEqual(store.center, rootID)
    }

    func testTheFileStoreStillWritesTheJSONFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = BudStore(fileURL: url)
        let bud = try XCTUnwrap(store.add("Plan the spring issue", todo: false, under: rootID))
        await store.settle()
        let tree = try JSONDecoder().decode(Tree.self, from: Data(contentsOf: url))
        XCTAssertEqual(tree.bud(bud.id)?.text, "Plan the spring issue")
        let again = BudStore(fileURL: url)
        XCTAssertEqual(again.tree.bud(bud.id)?.text, "Plan the spring issue")
    }

    // MARK: planting from a source

    func testTheSoilFoldStaysFoldedOnThisDevice() async {
        let (store, _) = await loaded()
        store.soilFolded = true
        let (again, _) = await loaded()
        XCTAssertTrue(again.soilFolded)
        again.soilFolded = false
        let (third, _) = await loaded()
        XCTAssertFalse(third.soilFolded)
    }

    func testAPanelLayoutArrangedOnOneDeviceIsReadByAnotherOnTheSameVault() async throws {
        let (mac, vault) = await loaded()
        mac.arrange { $0.layout.move(.files, to: .right, at: 0) }
        mac.arrange { $0.layout.hide(.source) }
        mac.arrange { $0.toggle(.inside) }
        await mac.settle()
        let phone = BudStore(vault: vault)
        await phone.reloadLayout()
        XCTAssertEqual(phone.panels.layout, mac.panels.layout)
        XCTAssertEqual(phone.panels.layout.right, [.files, .properties, .inside, .whereItLives, .linkedFrom])
        XCTAssertEqual(phone.panels.layout.hidden, [.source, .agent], "Agent starts hidden on every device")
        XCTAssertFalse(phone.panels.isCollapsed(.inside), "Folding stays on the device that folded")
        let stored = try await vault.shared(.layout)
        XCTAssertEqual(stored.keys.sorted(), [BudStore.layoutKey])
        XCTAssertEqual(stored[BudStore.layoutKey], "{\"left\":[],\"right\":[\"files\",\"properties\",\"inside\",\"whereItLives\",\"linkedFrom\"]}")

        phone.arrange { PanelMenuItem.reset.apply(to: &$0, for: .files) }
        await phone.settle()
        await mac.reloadLayout()
        XCTAssertEqual(mac.panels.layout, .standard)
        XCTAssertTrue(mac.panels.isCollapsed(.inside))
    }

    func testShowingTheSoilWritesNothing() async throws {
        let (store, vault) = await loaded()
        let before = try await vault.snapshot()
        store.sources = SourceAccount.samples()
        XCTAssertEqual(store.roots().count, 5)
        await store.reload()
        await store.settle()
        let after = try await vault.snapshot()
        XCTAssertEqual(after, before)
    }

    private let account = SourceAccount(id: "work", kind: .mail, name: "Work mail")
    private let item = SourceItem(id: "M-7", title: "Lease renewal draft", detail: "Harbor Lettings", todo: true)

    func testDroppingOnABudPlantsItAsAChild() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let bud = store.plant(item, from: account, at: .under(thread.id))
        await store.settle()
        XCTAssertEqual(store.tree.bud(bud.id)?.parent, thread.id)
        XCTAssertEqual(store.toasts.current?.action.message, "Planted in \(thread.text), from Work mail")
        let record = try await vault.snapshot().first { $0.from == "mail:M-7" }
        XCTAssertEqual(record?.title, "Lease renewal draft")
        XCTAssertEqual(record?.kind, .todo)
        XCTAssertEqual(record?.parent, thread.id.uuidString)
    }

    func testDroppingOnEmptyCanvasPlantsItInTheInbox() async throws {
        let (store, vault) = await loaded()
        let bud = store.plant(item, from: account, at: .inbox)
        await store.settle()
        XCTAssertEqual(store.tree.bud(bud.id)?.parent, inboxID)
        XCTAssertEqual(store.toasts.current?.action.message, "Planted in Inbox, from Work mail")
        let record = try await vault.snapshot().first { $0.from == "mail:M-7" }
        XCTAssertEqual(record?.place, .inbox)
    }

    func testUndoTakesThePlantedBudAway() async throws {
        let (store, vault) = await loaded()
        let bud = store.plant(item, from: account, at: .inbox)
        await store.settle()
        store.toasts.current?.action.undo?()
        for _ in 0..<200 where store.tree.bud(bud.id) != nil { try? await Task.sleep(for: .milliseconds(10)) }
        await store.settle()
        XCTAssertNil(store.tree.bud(bud.id))
        let records = try await vault.snapshot()
        XCTAssertNil(records.first { $0.from == "mail:M-7" })
    }

    func testPlantingAgainGoesToTheBudItMade() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let first = store.plant(item, from: account, at: .under(thread.id))
        await store.settle()
        store.center = rootID
        let again = store.plant(item, from: account, at: .inbox)
        await store.settle()
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(store.center, thread.id)
        XCTAssertEqual(store.toasts.current?.action.message, "Already planted in \(thread.text)")
        let records = try await vault.snapshot()
        XCTAssertEqual(records.filter { $0.from == "mail:M-7" }.count, 1)
    }

    func testOpeningAThreadAsAFileLandsOnItsPageAndKeepsItsChildrenInTheTree() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first { store.tree.hasChildren($0.id) })
        let kids = store.tree.children(of: thread.id).map(\.id)
        store.open(.today)
        store.openAsFile(thread.id)
        XCTAssertEqual(store.surface, .files)
        XCTAssertEqual(store.center, thread.id)
        XCTAssertNil(store.lens)
        XCTAssertNil(store.place)
        XCTAssertEqual(store.tree.children(of: thread.id).map(\.id), kids, "The page shows none of them; the tree beside it still does")
    }

    // MARK: the Library

    func testKeepingABudAsATemplateMovesItToTheWarehouseAndStampingCopiesItIn() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let template = try XCTUnwrap(store.add("Weekly review", todo: true, under: thread.id))
        let step = try XCTUnwrap(store.add("Clear the inbox", todo: true, under: template.id))
        store.setBody(step.id, "Down to zero.")
        await store.settle()
        XCTAssertTrue(store.keepAsTemplate(template.id))
        await store.settle()
        XCTAssertEqual(store.tree.templates().map(\.id), [template.id])
        var records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.title == "Weekly review" }?.place, .warehouse)

        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let copy = try XCTUnwrap(store.stamp(template.id, into: thread.id, at: at))
        await store.settle()
        XCTAssertEqual(copy.parent, thread.id)
        XCTAssertEqual(copy.from, Tree.stampKey("Weekly review", at: at))
        let inside = store.tree.children(of: copy.id)
        XCTAssertEqual(inside.map(\.text), ["Clear the inbox"])
        XCTAssertEqual(inside.first?.body, "Down to zero.")
        XCTAssertEqual(store.toasts.current?.action.message, "Stamped Weekly review into \(thread.text)")
        records = try await vault.snapshot()
        let stamped = records.filter { $0.title == "Weekly review" }
        XCTAssertEqual(Set(stamped.map(\.place)), [.warehouse, .everything])
        XCTAssertEqual(records.filter { $0.title == "Clear the inbox" }.count, 2, "the template keeps its own")

        let again = store.stamp(template.id, into: thread.id, at: at)
        XCTAssertEqual(again?.id, copy.id, "the same occurrence is stamped once")
    }

    func testADueTriggerStampsItsTemplateOnceAndLogsTheFiring() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let template = try XCTUnwrap(store.add("Weekly review", todo: true, under: thread.id))
        store.add("Clear the inbox", todo: true, under: template.id)
        store.keepAsTemplate(template.id)
        await store.settle()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 9)))
        store.save(Trigger(
            name: "Monday review", template: "Weekly review", into: store.triggerPath(of: thread.id), intoName: thread.text,
            rule: .init(every: .week, hour: 9, weekday: 2), created: monday.addingTimeInterval(-86_400)))
        await store.settle()
        await store.reloadTriggers()
        XCTAssertEqual(store.triggers.count, 1, "the trigger is in the vault")

        store.fireTriggers(now: monday.addingTimeInterval(60), device: "mac", calendar: calendar)
        await store.settle()
        let copies = store.tree.children(of: thread.id).filter { $0.text == "Weekly review" }
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(copies.first?.from, Tree.stampKey("Weekly review", at: monday))
        XCTAssertEqual(store.tree.children(of: copies[0].id).map(\.text), ["Clear the inbox"])
        XCTAssertEqual(store.triggers.first?.log.first?.at, monday)
        XCTAssertEqual(store.triggers.first?.holder, "mac")

        store.fireTriggers(now: monday.addingTimeInterval(120), device: "mac", calendar: calendar)
        await store.settle()
        XCTAssertEqual(store.tree.children(of: thread.id).filter { $0.text == "Weekly review" }.count, 1, "fired once")
        store.fireTriggers(now: monday.addingTimeInterval(7 * 86_400 + 4000), device: "phone", calendar: calendar)
        await store.settle()
        XCTAssertEqual(store.tree.children(of: thread.id).filter { $0.text == "Weekly review" }.count, 2, "another device takes over after the grace")
        XCTAssertEqual(store.triggers.first?.holder, "phone")

        // A pause keeps the log, and a reload brings both back.
        var paused = try XCTUnwrap(store.triggers.first)
        paused.enabled = false
        paused.log = []
        store.save(paused)
        await store.reloadTriggers()
        XCTAssertEqual(store.triggers.first?.enabled, false)
        XCTAssertEqual(store.triggers.first?.log.count, 2, "settings never carry the log")
    }

    func testATriggerWhoseTemplateIsGoneLogsWhyAndStampsNothing() async throws {
        let (store, _) = await loaded()
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        store.save(Trigger(name: "Daily", template: "Nowhere", into: nil, intoName: "Everything", rule: .init(every: .day), created: created))
        let before = store.tree.buds.count
        store.fireTriggers(now: created.addingTimeInterval(2 * 86_400), device: "mac")
        await store.settle()
        XCTAssertEqual(store.tree.buds.count, before)
        XCTAssertEqual(store.triggers.first?.log.first?.skipped, "no template Nowhere in the Warehouse")
    }

    // MARK: keeping planted buds live

    func testAMovedEventMovesItsPlantedBudAndMarksIt() async throws {
        let (store, vault) = await loaded()
        let uid = UUID().uuidString
        let first = Date(timeIntervalSinceNow: 3 * 86_400)
        let calendar = SourceAccount(id: "cal", kind: .calendar, name: "Home")
        let bud = store.plant(SourceItem(id: uid, title: "Flat viewing", date: first), from: calendar, at: .inbox)
        await store.settle()
        XCTAssertNotNil(store.tree.bud(bud.id)?.when, "a planted event starts with its day")

        let moved = CalDAV.stamp(Date(timeIntervalSinceNow: 5 * 86_400))
        let token = "<d:multistatus xmlns:d=\"DAV:\"><d:response><d:propstat><d:prop><d:sync-token>1</d:sync-token></d:prop></d:propstat></d:response></d:multistatus>"
        let report = "<d:multistatus xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:caldav\"><d:response><d:propstat><d:prop><c:calendar-data>BEGIN:VEVENT\nUID:\(uid)\nSUMMARY:Flat viewing\nDTSTART:\(moved)\nEND:VEVENT</c:calendar-data></d:prop></d:propstat></d:response></d:multistatus>"
        let soil = SourceStore(
            defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!, tokens: MemoryTokens(),
            http: ScriptedHTTP([(token, 207), (report, 207)]))
        soil.deviceName = BudStore.deviceName
        await soil.connectCalendar(
            name: "Home", server: URL(string: "https://cal.example.org/")!, user: "sam", password: "p",
            calendar: URL(string: "https://cal.example.org/home/")!)
        await store.keepLive(soil)
        await store.settle()
        let now = try XCTUnwrap(store.tree.bud(bud.id))
        XCTAssertEqual(now.when.map { Calendar.current.startOfDay(for: $0) }, Calendar.current.startOfDay(for: Date(timeIntervalSinceNow: 5 * 86_400)))
        XCTAssertTrue(now.fromState?.hasPrefix("moved ") ?? false)
        XCTAssertEqual(store.mark(of: now)?.device, BudStore.deviceName)
        let record = try await vault.snapshot().first { $0.from == "calendar:\(uid)" }
        XCTAssertTrue(record?.fromState?.hasPrefix("moved ") ?? false)
    }

    func testAPlantedIssueCarriesItsDueDateAndTeamAndIsTickedWhenCompleted() async throws {
        let (store, vault) = await loaded()
        let due = try XCTUnwrap(LinearIssues.day("2026-12-01"))
        let linear = SourceAccount(id: "lin", kind: .linear, name: "Work")
        let issue = SourceItem(id: "ENG-41", title: "Draft the onboarding copy", detail: "ENG · Todo", date: due, priority: 2, todo: true)
        let bud = store.plant(issue, from: linear, at: .inbox)
        await store.settle()
        var record = try await vault.snapshot().first { $0.from == "linear:ENG-41" }
        XCTAssertEqual(record?.kind, .todo)
        XCTAssertNotNil(record?.due, "the issue's due date is the bud's")
        XCTAssertEqual(store.tree.bud(bud.id)?.due, due)
        XCTAssertEqual(record?.body.trimmingCharacters(in: .whitespacesAndNewlines), "ENG · Todo")

        // The issue was completed: it left the window and is looked up by its identifier.
        let empty = "{\"data\": {\"viewer\": {\"assignedIssues\": {\"nodes\": []}}}}"
        let done = """
        {"data": {"issues": {"nodes": [{"identifier": "ENG-41", "title": "Draft the onboarding copy", "dueDate": "2026-12-01", \
        "priority": 2, "url": null, "updatedAt": "2026-11-05T10:00:00.000Z", "team": {"key": "ENG"}, "state": {"name": "Done", "type": "completed"}}]}}}
        """
        let soil = SourceStore(
            defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!, tokens: MemoryTokens(),
            http: ScriptedHTTP([(empty, 200), (done, 200)]))
        await soil.connect(.linear, name: "Work", token: "k")
        await store.keepLive(soil)
        await store.settle()
        let now = try XCTUnwrap(store.tree.bud(bud.id))
        XCTAssertTrue(now.isDone)
        XCTAssertTrue(now.fromState?.hasPrefix("closed ") ?? false)
        record = try await vault.snapshot().first { $0.from == "linear:ENG-41" }
        XCTAssertEqual(record?.state, .done)
    }

    func testAPlantedClickUpTaskCarriesItsDueDateAndListAndIsTickedWhenClosed() async throws {
        let (store, vault) = await loaded()
        let due = ClickUpTasks.day(Date(timeIntervalSince1970: 1_794_268_800))
        let clickup = SourceAccount(id: "cu", kind: .clickup, name: "Work")
        let task = SourceItem(id: "86a", title: "Order the sticker run", detail: "Merch · In progress", date: due, priority: 3, todo: true)
        let bud = store.plant(task, from: clickup, at: .inbox)
        await store.settle()
        let record = try await vault.snapshot().first { $0.from == "clickup:86a" }
        XCTAssertEqual(record?.kind, .todo)
        XCTAssertEqual(store.tree.bud(bud.id)?.due, due)
        XCTAssertEqual(record?.body.trimmingCharacters(in: .whitespacesAndNewlines), "Merch · In progress")

        // The task was closed: it left the window and is looked up by its id.
        let soil = SourceStore(
            defaults: UserDefaults(suiteName: "live-\(UUID().uuidString)")!, tokens: MemoryTokens(),
            http: ScriptedHTTP([(ClickUpReplies.user, 200), (ClickUpReplies.teams("1"), 200), (ClickUpReplies.page(), 200)], routes: [
                "/api/v2/task/86a": (ClickUpReplies.task("86a", "Order the sticker run", status: "complete", type: "closed", due: "1794268800000"), 200),
            ]))
        await soil.connect(.clickup, name: "Work", token: "k")
        await store.keepLive(soil)
        await store.settle()
        let now = try XCTUnwrap(store.tree.bud(bud.id))
        XCTAssertTrue(now.isDone)
        XCTAssertTrue(now.fromState?.hasPrefix("closed ") ?? false)
    }

    /// Waits for an undo's hop to the main actor and the write it queued.
    private func undo(_ store: BudStore, until done: () -> Bool) async {
        store.toasts.current?.action.undo?()
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        await store.settle()
    }

    func testASavedLensReachesTheVaultAndAnotherDeviceReadsIt() async throws {
        let (mac, vault) = await loaded()
        XCTAssertNil(mac.saveLens("Open things"), "Nothing ticked: nothing to keep")
        mac.canvasFacets = [.openTodos, .tag("launch")]
        XCTAssertNil(mac.saveLens("   "), "No name")
        let lens = try XCTUnwrap(mac.saveLens(" Launch to-dos "))
        XCTAssertEqual(lens.name, "Launch to-dos")
        XCTAssertEqual(mac.savedLenses, [lens], "Shown at once")
        XCTAssertEqual(mac.toasts.current?.action.message, "Saved Launch to-dos")
        await mac.settle()
        let stored = try await vault.shared(.lenses)
        XCTAssertEqual(stored, [lens.id.uuidString: #"{"name":"Launch to-dos","query":{"kind":"todo","state":"open","tags":["launch"]}}"#])

        let phone = BudStore(vault: vault)
        await phone.reloadLenses()
        XCTAssertEqual(phone.savedLenses, [lens])
        phone.applyLens(lens.id)
        XCTAssertEqual(phone.canvasFacets, [.saved(lens)])
        XCTAssertEqual(phone.canvasLens, lens.query)
        XCTAssertNil(phone.saveLens("Again"), "Saved already")
        phone.open(saved: lens.id)
        XCTAssertEqual(phone.savedLens, lens.id)
        XCTAssertEqual(phone.surface, .files)
        XCTAssertNil(phone.page)
        phone.lens = .today
        XCTAssertNil(phone.savedLens, "Another lens takes the page")
    }

    func testUndoTakesASavedLensBack() async throws {
        let (store, vault) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Pinned", query: .pinnedBuds))
        await store.settle()
        await undo(store) { store.savedLenses.isEmpty }
        XCTAssertEqual(store.savedLenses, [])
        let stored = try await vault.shared(.lenses)
        XCTAssertNil(stored[lens.id.uuidString])
    }

    func testRenamingAndDeletingASavedLensEachOfferTheirUndo() async throws {
        let (store, vault) = await loaded()
        let errands = try XCTUnwrap(store.saveLens("Errands", query: .todos))
        let today = try XCTUnwrap(store.saveLens("Today", query: .today))
        XCTAssertEqual(store.savedLenses.map(\.name), ["Errands", "Today"])

        store.renameLens(errands.id, to: "Weekend")
        XCTAssertEqual(store.savedLenses.map(\.name), ["Today", "Weekend"], "Sorted by name")
        XCTAssertEqual(store.toasts.current?.action.message, "Renamed Errands to Weekend")
        await store.settle()
        await undo(store) { store.saved(errands.id)?.name == "Errands" }
        XCTAssertEqual(store.savedLenses.map(\.name), ["Errands", "Today"])

        store.open(saved: today.id)
        store.deleteLens(today.id)
        XCTAssertEqual(store.savedLenses.map(\.name), ["Errands"])
        XCTAssertNil(store.savedLens, "The page on a deleted lens closes")
        XCTAssertEqual(store.toasts.current?.action.message, "Deleted Today")
        await store.settle()
        var stored = try await vault.shared(.lenses)
        XCTAssertEqual(Set(stored.keys), [errands.id.uuidString])
        await undo(store) { store.saved(today.id) != nil }
        XCTAssertEqual(store.saved(today.id), today, "Back under the same id")
        stored = try await vault.shared(.lenses)
        XCTAssertEqual(Set(stored.keys), [errands.id.uuidString, today.id.uuidString])
    }

    func testASavedLensOnTheCanvasStaysExactWhenItsLinkedBudGoes() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let lens = try XCTUnwrap(store.saveLens("Around it", query: LensQuery(linked: [thread.id])))
        store.applyLens(lens.id)
        store.trash(thread.id)
        await store.settle()
        XCTAssertEqual(store.canvasFacets, [.saved(lens)], "The row stays")
        XCTAssertEqual(store.canvasLens, lens.query)
        store.applyLens(lens.id)
        XCTAssertEqual(store.canvasFacets, [], "Asked again, it lets go")
    }

    func testAReadOvertakenBySavingHereEndsWithTheSavedLens() async throws {
        let (store, _) = await loaded()
        async let reading: Void = store.reloadLenses()
        let lens = try XCTUnwrap(store.saveLens("Pinned", query: .pinnedBuds))
        await reading
        XCTAssertEqual(store.savedLenses, [lens])
    }

    func testStartingOverLeavesNoSavedLensPage() async throws {
        let (store, _) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Pinned", query: .pinnedBuds))
        store.open(saved: lens.id)
        store.freshStart(sample: false)
        XCTAssertNil(store.savedLens)
    }

    func testATagRenameReachesTheSavedLensesAndTheCanvasAndUndoTakesItBack() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(thread.id, "home")
        await store.settle()
        let lens = try XCTUnwrap(store.saveLens("Home", query: LensQuery(tags: ["home"])))
        store.applyLens(lens.id)
        store.renameTag("home", to: "house")
        await store.settle()
        XCTAssertEqual(store.saved(lens.id)?.query.tags, ["house"])
        XCTAssertEqual(store.canvasLens, LensQuery(tags: ["house"]), "The ticked lens asks the new tag")
        let stored = try await vault.shared(.lenses)
        XCTAssertEqual(stored[lens.id.uuidString], #"{"name":"Home","query":{"tags":["house"]}}"#)
        await undo(store) { store.saved(lens.id)?.query.tags == ["home"] }
        XCTAssertEqual(store.saved(lens.id), lens)
        XCTAssertEqual(store.canvasLens, lens.query)
    }

    func testUndoingASaveLeavesALensRenamedSince() async throws {
        let (store, _) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Pinned", query: .pinnedBuds))
        let saving = try XCTUnwrap(store.toasts.current?.action.undo)
        store.renameLens(lens.id, to: "Kept")
        saving()
        for _ in 0..<20 { await Task.yield() }
        await store.settle()
        XCTAssertEqual(store.savedLenses.map(\.name), ["Kept"])
    }

    func testUndoingADeleteSkipsALensWhoseQuestionIsSavedAgain() async throws {
        let (store, _) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Pinned", query: .pinnedBuds))
        store.deleteLens(lens.id)
        let deleting = try XCTUnwrap(store.toasts.current?.action.undo)
        let again = try XCTUnwrap(store.saveLens("Pinned again", query: .pinnedBuds))
        deleting()
        for _ in 0..<20 { await Task.yield() }
        await store.settle()
        XCTAssertEqual(store.savedLenses, [again])
    }

    func testDeletingOrRenamingASavedLensReachesTheCanvas() async throws {
        let (store, vault) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Pinned", query: .pinnedBuds))
        store.applyLens(lens.id)
        store.renameLens(lens.id, to: "Stuck")
        XCTAssertEqual(store.canvasFacets.first?.name, "Stuck", "The chip shows the new name")
        store.deleteLens(lens.id)
        XCTAssertEqual(store.canvasFacets, [])
        XCTAssertNil(store.canvasLens)

        let other = try XCTUnwrap(store.saveLens("Today", query: .today))
        store.applyLens(other.id)
        await store.settle()
        try await vault.setShared(.lenses, other.id.uuidString, nil)
        await store.reloadLenses()
        XCTAssertEqual(store.canvasFacets, [], "Deleted on another device")
    }

    func testUndoingALensRenameKeepsATagRenameMadeSince() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(thread.id, "home")
        await store.settle()
        let lens = try XCTUnwrap(store.saveLens("Home", query: LensQuery(tags: ["home"])))
        store.renameLens(lens.id, to: "House things")
        let renaming = try XCTUnwrap(store.toasts.current?.action.undo)
        store.renameTag("home", to: "house")
        renaming()
        for _ in 0..<20 { await Task.yield() }
        await store.settle()
        XCTAssertEqual(store.saved(lens.id)?.name, "Home")
        XCTAssertEqual(store.saved(lens.id)?.query.tags, ["house"])
    }

    func testUndoingALensDeleteBringsItBackWithATagRenameMadeSince() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(thread.id, "home")
        await store.settle()
        let lens = try XCTUnwrap(store.saveLens("Home", query: LensQuery(tags: ["home"])))
        store.deleteLens(lens.id)
        let deleting = try XCTUnwrap(store.toasts.current?.action.undo)
        store.renameTag("home", to: "house")
        deleting()
        for _ in 0..<20 { await Task.yield() }
        await store.settle()
        XCTAssertEqual(store.saved(lens.id)?.query.tags, ["house"])
        let stored = try await vault.shared(.lenses)
        XCTAssertEqual(stored[lens.id.uuidString], #"{"name":"Home","query":{"tags":["house"]}}"#)
    }

    func testATagRenameReachesASavedLensWhenNoBudHereCarriesTheTag() async throws {
        let (store, vault) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Garden", query: LensQuery(tags: ["garden"])))
        store.renameTag("garden", to: "yard")
        await store.settle()
        XCTAssertEqual(store.saved(lens.id)?.query.tags, ["yard"])
        XCTAssertEqual(store.toasts.current?.action.message, "Renamed #garden to #yard in 1 saved lens")
        let stored = try await vault.shared(.lenses)
        XCTAssertEqual(stored[lens.id.uuidString], #"{"name":"Garden","query":{"tags":["yard"]}}"#)
    }

    func testUndoingATagRenameTakesItBackFromADeletedLensToo() async throws {
        let (store, _) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Garden", query: LensQuery(pinned: true, tags: ["garden"])))
        // A lens on show, so the rename has a toast and an Undo of its own.
        let shown = try XCTUnwrap(store.saveLens("Beds", query: LensQuery(tags: ["garden"])))
        store.deleteLens(lens.id)
        let deleting = try XCTUnwrap(store.toasts.current?.action.undo)
        store.renameTag("garden", to: "yard")
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Renamed #garden to #yard in 1 saved lens")
        await undo(store) { store.saved(shown.id)?.query.tags == ["garden"] }
        deleting()
        for _ in 0..<20 { await Task.yield() }
        await store.settle()
        XCTAssertEqual(store.saved(lens.id)?.query.tags, ["garden"], "Back as it was deleted")
    }

    func testTappingATickedSavedLensUnticksItsRowAlone() async throws {
        let (store, _) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Today", query: .today))
        store.applyLens(lens.id)
        store.canvasFacets.append(.pinned)
        store.applyLens(lens.id)
        XCTAssertEqual(store.canvasFacets, [.pinned])
        store.canvasFacets = [.done]
        store.applyLens(lens.id)
        XCTAssertEqual(store.canvasFacets, [.saved(lens)], "Unticked, it takes the place of the rows")
    }

    func testATagRenameKeepsBothLensesThatNowAskTheSameAndSaysSo() async throws {
        let (store, vault) = await loaded()
        let pantry = try XCTUnwrap(store.saveLens("Pantry", query: LensQuery(tags: ["house"])))
        let kitchen = try XCTUnwrap(store.saveLens("Kitchen", query: LensQuery(tags: ["home"])))
        store.renameTag("home", to: "house")
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message,
                       "Renamed #home to #house in 1 saved lens; Kitchen and Pantry now ask the same")
        XCTAssertEqual(store.savedLenses.map(\.id), [kitchen.id, pantry.id], "Both stay")
        XCTAssertEqual(store.saved(kitchen.id)?.query.tags, ["house"])
        let stored = try await vault.shared(.lenses)
        XCTAssertEqual(Set(stored.keys), [kitchen.id.uuidString, pantry.id.uuidString])
        await undo(store) { store.saved(kitchen.id)?.query.tags == ["home"] }
        XCTAssertEqual(store.savedLenses, [kitchen, pantry])
    }

    func testALensWriteTheVaultRefusesIsUndoneBeforeSettleReturns() async throws {
        let (store, vault) = await loaded()
        await vault.refuseShared(true)
        XCTAssertNotNil(store.saveLens("Pinned", query: .pinnedBuds))
        XCTAssertEqual(store.savedLenses.count, 1, "Shown at once")
        await store.settle()
        XCTAssertEqual(store.savedLenses, [], "Back to what the vault holds")
    }

    func testASavedViewReachesTheVaultAndAnotherDeviceOpensIt() async throws {
        let (mac, vault) = await loaded()
        XCTAssertNil(mac.saveView("   ", filters: [.open]), "No name")
        XCTAssertNil(mac.saveView("Nothing", filters: []), "No chips")
        let view = try XCTUnwrap(mac.saveView(" Waiting on others ", filters: [.tag("waiting"), .open]))
        XCTAssertEqual(view.name, "Waiting on others")
        XCTAssertEqual(view.filters, [.open, .tag("waiting")])
        XCTAssertEqual(mac.savedViews, [view], "Shown at once")
        XCTAssertEqual(mac.savedView, view.id, "Saving opens it")
        XCTAssertEqual(mac.toasts.current?.action.message, "Saved Waiting on others")
        await mac.settle()
        let stored = try await vault.shared(.views)
        XCTAssertEqual(stored, [view.id.uuidString: try XCTUnwrap(view.text)])
        let lenses = try await vault.shared(.lenses)
        XCTAssertTrue(lenses.isEmpty, "A view is not a lens")

        let phone = BudStore(vault: vault)
        await phone.reload()
        await phone.reloadViews()
        XCTAssertEqual(phone.savedViews, [view])
        phone.open(view: view.id)
        XCTAssertEqual(phone.savedView, view.id)
        XCTAssertEqual(phone.surface, .files)
        XCTAssertNil(phone.page)
        phone.lens = .today
        XCTAssertNil(phone.savedView, "A lens takes the page")
        phone.open(view: view.id)
        phone.openInbox()
        XCTAssertNil(phone.savedView, "So does a place")
        phone.open(view: view.id)
        phone.openAsFile(try XCTUnwrap(phone.tree.children(of: rootID).first).id)
        XCTAssertNil(phone.savedView, "So does a page")
    }

    func testUndoTakesASavedViewBackUnlessItChangedSince() async throws {
        let (store, vault) = await loaded()
        let view = try XCTUnwrap(store.saveView("Pinned", filters: [.open, .pinned]))
        await store.settle()
        await undo(store) { store.savedViews.isEmpty }
        XCTAssertEqual(store.savedViews, [])
        XCTAssertNil(store.savedView, "Its page closes")
        var stored = try await vault.shared(.views)
        XCTAssertNil(stored[view.id.uuidString])

        let kept = try XCTUnwrap(store.saveView("Kept", filters: [.open]))
        let undoSave = store.toasts.current?.action.undo
        store.editView(kept.id, name: "Renamed")
        await store.settle()
        undoSave?()
        for _ in 0..<20 { await Task.yield() }
        await store.settle()
        XCTAssertEqual(store.view(kept.id)?.name, "Renamed", "A view changed since its save stays")
        stored = try await vault.shared(.views)
        XCTAssertNotNil(stored[kept.id.uuidString])
    }

    func testEditingAndDeletingASavedView() async throws {
        let (store, vault) = await loaded()
        let view = try XCTUnwrap(store.saveView("Waiting", filters: [.open]))
        store.editView(view.id, name: "  ")
        store.editView(view.id, filters: [])
        XCTAssertEqual(store.view(view.id), view, "No name or no chips leaves it as it was")
        store.editView(view.id, name: "Waiting on others", filters: [.tag("waiting"), .open])
        XCTAssertEqual(store.view(view.id)?.name, "Waiting on others")
        XCTAssertEqual(store.view(view.id)?.filters, [.open, .tag("waiting")])
        XCTAssertEqual(store.view(view.id)?.saved, view.saved, "Its day stays")
        await store.settle()
        var stored = try await vault.shared(.views)
        XCTAssertEqual(stored[view.id.uuidString], store.view(view.id)?.text)

        let edited = try XCTUnwrap(store.view(view.id))
        store.open(view: view.id)
        store.deleteView(view.id)
        XCTAssertEqual(store.savedViews, [])
        XCTAssertNil(store.savedView, "The page on a deleted view closes")
        XCTAssertEqual(store.toasts.current?.action.message, "Deleted Waiting on others")
        await store.settle()
        stored = try await vault.shared(.views)
        XCTAssertTrue(stored.isEmpty)
        await undo(store) { store.view(view.id) != nil }
        XCTAssertEqual(store.view(view.id), edited, "Back under the same id, as it was")
        stored = try await vault.shared(.views)
        XCTAssertEqual(Set(stored.keys), [view.id.uuidString])
    }

    func testAViewDeletedOnAnotherDeviceClosesItsPageOnTheNextRead() async throws {
        let (mac, vault) = await loaded()
        let view = try XCTUnwrap(mac.saveView("Waiting", filters: [.open]))
        await mac.settle()
        let phone = BudStore(vault: vault)
        await phone.reloadViews()
        phone.deleteView(view.id)
        await phone.settle()
        XCTAssertEqual(mac.savedView, view.id)
        await mac.reloadViews()
        XCTAssertEqual(mac.savedViews, [])
        XCTAssertNil(mac.savedView)
    }

    func testAViewWriteTheVaultRefusesIsUndoneBeforeSettleReturns() async throws {
        let (store, vault) = await loaded()
        await vault.refuseShared(true)
        XCTAssertNotNil(store.saveView("Pinned", filters: [.open, .pinned]))
        XCTAssertEqual(store.savedViews.count, 1, "Shown at once")
        await store.settle()
        XCTAssertEqual(store.savedViews, [], "Back to what the vault holds")
        XCTAssertNil(store.savedView, "Its page closes with it")
    }

    func testTheTagRenameToastNamesBudsLensesOrBoth() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(thread.id, "home")
        await store.settle()
        store.renameTag("home", to: "house")
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Renamed #home to #house in 1 bud")
        _ = try XCTUnwrap(store.saveLens("House", query: LensQuery(tags: ["house"])))
        store.renameTag("house", to: "flat")
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Renamed #house to #flat in 1 bud and 1 saved lens")
        let garden = try XCTUnwrap(store.saveLens("Garden", query: LensQuery(tags: ["garden"])))
        store.deleteLens(garden.id)
        store.renameTag("garden", to: "yard")
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Deleted Garden", "A deleted lens alone shows nothing")
        _ = try XCTUnwrap(store.saveLens("Shed", query: LensQuery(tags: ["shed"])))
        store.renameTag("shed", to: "barn")
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Renamed #shed to #barn in 1 saved lens")
    }

    func testATagRenameOfLensesAloneNeitherReloadsTheTreeNorWritesOnUndo() async throws {
        let (store, vault) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Garden", query: LensQuery(tags: ["garden"])))
        await store.settle()
        for _ in 0..<50 { await Task.yield() }
        let before = await vault.snapshotsTaken
        store.renameTag("garden", to: "yard")
        await store.settle()
        XCTAssertEqual(store.saved(lens.id)?.query.tags, ["yard"])
        await undo(store) { store.saved(lens.id)?.query.tags == ["garden"] }
        XCTAssertEqual(store.saved(lens.id), lens)
        let after = await vault.snapshotsTaken
        XCTAssertEqual(after, before, "No reload of the tree")
    }

    func testUndoingTheDeleteOfATickedLensTicksItAgainWhereItWas() async throws {
        let (store, _) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("Today", query: .today))
        store.canvasFacets = [.pinned, .saved(lens), .done]
        store.deleteLens(lens.id)
        XCTAssertEqual(store.canvasFacets, [.pinned, .done])
        await store.settle()
        await undo(store) { store.saved(lens.id) != nil }
        XCTAssertEqual(store.canvasFacets, [.pinned, .saved(lens), .done], "Back in its place")
        XCTAssertEqual(store.canvasLens, LensQuery.pinnedBuds.and(.today).and(LensQuery(state: .done)))

        // Rows changed since the delete: the lens comes back, unticked.
        store.deleteLens(lens.id)
        store.canvasFacets = [.pinned]
        await store.settle()
        await undo(store) { store.saved(lens.id) != nil }
        XCTAssertEqual(store.canvasFacets, [.pinned])

        let other = try XCTUnwrap(store.saveLens("Done", query: LensQuery(state: .done)))
        store.deleteLens(other.id)
        await store.settle()
        await undo(store) { store.saved(other.id) != nil }
        XCTAssertFalse(store.canvasFacets.contains(.saved(other)), "Not ticked when it went")
    }

    func testTheOpenLensPageStaysOnALensATagRenameReaches() async throws {
        let (store, _) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(thread.id, "home")
        await store.settle()
        let lens = try XCTUnwrap(store.saveLens("Home", query: LensQuery(tags: ["home"])))
        store.open(saved: lens.id)
        XCTAssertEqual(store.savedLensThreads.map(\.thread.id), [thread.id])
        store.renameTag("home", to: "house")
        await store.settle()
        XCTAssertEqual(store.savedLens, lens.id, "The page stays open on it")
        XCTAssertEqual(store.saved(lens.id)?.query.tags, ["house"])
        XCTAssertEqual(store.savedLensThreads.map(\.thread.id), [thread.id], "And still finds the thread")
    }

    func testABoardReadOvertakenByAChangeHereEndsWithTheChange() async throws {
        let (store, _) = await loaded()
        let columns = BoardColumns(tags: ["doing"])
        async let reading: Void = store.reloadBoards()
        store.setBoardColumns(columns, of: rootID)
        await reading
        XCTAssertEqual(store.boards[rootID], columns)
    }

    func testALayoutReadOvertakenByAChangeHereEndsWithTheChange() async throws {
        let (store, _) = await loaded()
        async let reading: Void = store.reloadLayout()
        store.arrange { $0.layout.hide(.source) }
        let arranged = store.panels.layout
        await reading
        XCTAssertEqual(store.panels.layout, arranged)
    }

    func testTheSavedLensPageGroupsAreWorkedOutWhenTheTreeOrLensChanges() async throws {
        let (store, _) = await loaded()
        let lens = try XCTUnwrap(store.saveLens("To-dos", query: .todos))
        XCTAssertEqual(store.savedLensThreads, [])
        store.open(saved: lens.id)
        XCTAssertEqual(store.savedLensThreads, LensQuery.todos.hitsByThread(store.tree, links: store.links, on: store.now))
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        _ = store.add("Call the printer", todo: true, under: thread.id)
        XCTAssertTrue(store.savedLensThreads.flatMap(\.hits).contains { $0.text == "Call the printer" })
        store.lens = .today
        XCTAssertEqual(store.savedLensThreads, [])
    }

    func testLensWritesTheVaultRefusesAreReadBackOnceAndTheToastSaysSo() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        store.addTag(thread.id, "home")
        await store.settle()
        let kitchen = try XCTUnwrap(store.saveLens("Kitchen", query: LensQuery(tags: ["home"])))
        let pantry = try XCTUnwrap(store.saveLens("Pantry", query: LensQuery(pinned: true, tags: ["home"])))
        await store.settle()
        await vault.refuseShared(true)
        store.renameTag("home", to: "house")
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message,
                       "Renamed #home to #house in 1 bud, but couldn't change the saved lenses")
        XCTAssertEqual(store.savedLenses, [kitchen, pantry], "Back as the vault holds them")
        XCTAssertEqual(store.tree.bud(thread.id)?.tags, ["house"])

        let (lensOnly, other) = await loaded()
        let garden = try XCTUnwrap(lensOnly.saveLens("Garden", query: LensQuery(tags: ["garden"])))
        await lensOnly.settle()
        await other.refuseShared(true)
        lensOnly.canvasFacets = [.tag("garden")]
        lensOnly.renameTag("garden", to: "yard")
        await lensOnly.settle()
        XCTAssertEqual(lensOnly.toasts.current?.action.message, "Couldn't rename #garden to #yard in the saved lenses")
        XCTAssertEqual(lensOnly.canvasFacets.map(\.name), ["#garden"], "Nothing changed, the rows included")
        XCTAssertNil(lensOnly.toasts.current?.action.undo)
        XCTAssertEqual(lensOnly.savedLenses, [garden])
    }

    func testARenameReachingOnlyADeletedLensLeavesDuplicatesThatWereThere() async throws {
        let (store, vault) = await loaded()
        let a = UUID(), b = UUID()
        try await vault.setShared(.lenses, a.uuidString, #"{"name":"One","query":{"pinned":true}}"#)
        try await vault.setShared(.lenses, b.uuidString, #"{"name":"Two","query":{"pinned":true}}"#)
        await store.reloadLenses()
        let garden = try XCTUnwrap(store.saveLens("Garden", query: LensQuery(tags: ["garden"])))
        store.deleteLens(garden.id)
        store.renameTag("garden", to: "pinned")
        await store.settle()
        XCTAssertEqual(store.savedLenses.map(\.id), [a, b])
        let stored = try await vault.shared(.lenses)
        XCTAssertEqual(Set(stored.keys), [a.uuidString, b.uuidString])
    }

    func testALensDeletedOnAnotherDeviceGoesAndItsPageCloses() async throws {
        let (mac, vault) = await loaded()
        let lens = try XCTUnwrap(mac.saveLens("Pinned", query: .pinnedBuds))
        await mac.settle()
        mac.open(saved: lens.id)
        try await vault.setShared(.lenses, lens.id.uuidString, nil)
        await mac.reloadLenses()
        XCTAssertEqual(mac.savedLenses, [])
        XCTAssertNil(mac.savedLens)
    }

    // MARK: rename from a page

    private func named(_ text: String, in store: BudStore) throws -> Bud {
        try XCTUnwrap(store.tree.buds.first { $0.text == text })
    }

    func testRenamePageOpensAnAreaOnItsRowWithTheNameAsked() async throws {
        let (store, _) = await laidOut()
        let routines = try named("Routines", in: store)
        store.rename(page: routines.id)
        XCTAssertEqual(store.pageKind(routines.id), .area)
        XCTAssertEqual(store.opened, .area(routines.id))
        XCTAssertEqual(store.page, routines.id)
        XCTAssertNil(store.project)
        XCTAssertEqual(store.naming, routines.id)
    }

    func testRenamePageOpensAFolderAsItsListingWithTheNameAsked() async throws {
        let (store, _) = await laidOut()
        store.dayFace = true
        let newsletter = try named("Launch the newsletter", in: store)
        let area = try named("Side project", in: store)
        store.addFolder("Drafts", under: newsletter.id)
        let drafts = try named("Drafts", in: store)
        store.rename(page: drafts.id)
        XCTAssertEqual(store.pageKind(drafts.id), .folder)
        XCTAssertTrue(store.isFolder(drafts.id))
        XCTAssertNotNil(area)
        XCTAssertEqual(store.opened, .project(newsletter.id), "Inside a project with a row: the project's")
        XCTAssertEqual(store.page, drafts.id)
        XCTAssertNil(store.project)
        XCTAssertEqual(store.naming, drafts.id)
    }

    func testRenamePageOpensADocumentWithTheNameAsked() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let outline = try named("First issue outline", in: store)
        store.rename(page: outline.id)
        XCTAssertEqual(store.pageKind(outline.id), .document)
        XCTAssertFalse(store.isFolder(outline.id))
        XCTAssertEqual(store.surface, .files)
        XCTAssertEqual(store.page, outline.id)
        XCTAssertNil(store.project)
        XCTAssertEqual(store.naming, outline.id)
    }

    func testRenamePageOpensAProjectOverTheRowWithTheNameAsked() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let pick = try named("Pick a name", in: store)
        store.rename(page: pick.id)
        XCTAssertEqual(store.pageKind(pick.id), .project)
        XCTAssertEqual(store.project, pick.id)
        XCTAssertEqual(store.naming, pick.id)
    }

    func testGoingElsewhereDropsANameAskedAndNotTaken() async throws {
        let (store, _) = await loaded()
        let outline = try named("First issue outline", in: store)
        store.rename(page: outline.id)
        store.show(.today)
        XCTAssertNil(store.naming)
        store.rename(page: UUID())
        XCTAssertNil(store.naming, "a bud the tree does not hold opens nothing")
    }

    func testANewDocumentRenamedFromItsPageKeepsItsUndo() async throws {
        let (store, vault) = await loaded()
        let routines = try named("Routines", in: store)
        let doc = try XCTUnwrap(store.add("New document", todo: false, under: routines.id))
        store.rename(page: doc.id)
        XCTAssertEqual(store.naming, doc.id)
        XCTAssertTrue(store.rename(doc.id, to: "Morning pages"))
        await store.settle()
        let records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == doc.id.uuidString }?.title, "Morning pages")
        XCTAssertEqual(store.toasts.current?.action.message, "Renamed to “Morning pages”")
        XCTAssertNotNil(store.toasts.current?.action.undo)
    }

    /// Move to tomorrow, from a block's menu: the same time a day on, the end with it, the file
    /// written, and Undo puts the day back.
    func testMoveToTomorrowKeepsTheTimeAndAdvancesTheDay() async throws {
        let (store, vault) = await loaded()
        let calendar = store.calendar
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 11) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
        }
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let proof = try XCTUnwrap(store.add("Proof the first issue", todo: true, under: thread.id))
        store.setWhen(proof.id, at(30, 10, 30))
        store.setDue(proof.id, at(30, 11, 30))
        store.setLength(proof.id, 60)
        await store.settle()

        XCTAssertTrue(store.moveToTomorrow(proof.id))
        await store.settle()
        XCTAssertEqual(store.tree.bud(proof.id)?.when, at(1, 10, 30, month: 12))
        XCTAssertEqual(store.tree.bud(proof.id)?.due, at(1, 11, 30, month: 12))
        XCTAssertEqual(store.tree.bud(proof.id)?.length, 60)
        let text = try await vault.text(proof.id.uuidString)
        XCTAssertTrue(text.contains("when: 2026-12-01T"), text)

        store.toasts.undo()
        for _ in 0..<200 where store.tree.bud(proof.id)?.when != at(30, 10, 30) { try? await Task.sleep(for: .milliseconds(10)) }
        await store.settle()
        XCTAssertEqual(store.tree.bud(proof.id)?.when, at(30, 10, 30))
        XCTAssertEqual(store.tree.bud(proof.id)?.due, at(30, 11, 30))
        XCTAssertFalse(store.moveToTomorrow(thread.id), "a bud with no day has none to move")
    }

    // MARK: The day at midnight

    /// The calendar the journal names its days in, so the store's days and the journal's agree.
    private var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// A moment in 2026 on the local clock.
    private func local(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        localCalendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    /// A store over a memory vault on a clock the test moves.
    private func clocked(at moment: Date) async -> (BudStore, MemoryVault, TestClock) {
        let clock = TestClock(moment)
        let read: @Sendable () -> Date = { clock.now }
        let devices = DeviceStore(peers: MemoryPeers(now: read), now: read, calendar: localCalendar)
        let vault = MemoryVault(tree: Tree.seedAsMade(now: moment))
        let store = BudStore(vault: vault, devices: devices)
        await store.reload()
        await store.started()
        return (store, vault, clock)
    }

    func testTheDayMovesOnWhenTheClockPassesMidnight() async throws {
        let (store, _, clock) = await clocked(at: local(11, 30, 14, 0))
        let monday = localCalendar.startOfDay(for: local(11, 30, 14, 0))
        let tuesday = localCalendar.startOfDay(for: local(12, 1, 0, 1))
        XCTAssertEqual(store.today, monday)
        XCTAssertEqual(store.shownKind, .today)
        clock.advance(local(12, 1, 0, 1).timeIntervalSince(local(11, 30, 14, 0)))
        XCTAssertEqual(store.today, monday, "the day stays until it is told to move")
        XCTAssertEqual(store.shownKind, .today)
        store.dayChanged()
        XCTAssertEqual(store.today, tuesday)
        XCTAssertEqual(store.shownDay, tuesday)
        XCTAssertEqual(store.shownKind, .today)
        XCTAssertEqual(store.shownPage.kind, .today)
        XCTAssertEqual(store.railDay, tuesday)
        store.showDay(monday)
        XCTAssertEqual(store.shownKind, .past)
    }

    func testALineWrittenBeforeMidnightStaysOnItsDayAndLeavesTheNextPage() async throws {
        let (store, vault, clock) = await clocked(at: local(11, 30, 23, 59))
        await store.reloadJournal()
        let written = try XCTUnwrap(store.addJournalLine("Sent the proofs to the printer."))
        await store.settle()
        XCTAssertEqual(store.journalOnShownDay.map(\.text), ["Sent the proofs to the printer."])
        clock.advance(120)
        store.dayChanged()
        XCTAssertEqual(store.journal, [])
        XCTAssertEqual(store.journalOnShownDay, [])
        XCTAssertEqual(store.journalDate.map { JournalLine.day($0) }, JournalLine.day(local(12, 1, 0, 1)))
        await store.reloadJournal()
        XCTAssertEqual(store.journal, [])
        XCTAssertEqual(store.journalDate.map { JournalLine.day($0) }, JournalLine.day(local(12, 1, 0, 1)))
        let monday = try await vault.journal(local(11, 30, 12, 0))
        XCTAssertEqual(monday, [written.line])
    }

    func testTheJournalIsReadWhileABudWriteIsHeld() async throws {
        let (store, vault) = await loaded()
        _ = try await vault.addJournalLine("Slept well.", at: store.now)
        await vault.holdReads(true)
        // A bud write reloads the tree after it, and that reload is held at its first read.
        _ = try XCTUnwrap(store.add("Book the printer", todo: false, under: rootID))
        while await vault.readsWaiting == 0 { await Task.yield() }
        let reading = Task { await store.reloadJournal() }
        await until { store.journal.map(\.text) == ["Slept well."] }
        XCTAssertEqual(store.journal.map(\.text), ["Slept well."], "the read lands while the write is held")
        await vault.holdReads(false)
        await reading.value
        await store.settle()
    }

    func testATodoTypedJustAfterMidnightLandsOnTheNewDayBeforeTheNotice() async throws {
        let (store, _, clock) = await clocked(at: local(11, 30, 23, 59))
        clock.advance(90)
        // No notice has moved the day: typing on the page moves it.
        let planted = try XCTUnwrap(store.addOnShownDay("Mail the subscribers"))
        let tuesday = localCalendar.startOfDay(for: local(12, 1, 0, 0))
        XCTAssertEqual(store.today, tuesday)
        XCTAssertEqual(store.tree.bud(planted.id)?.when, tuesday)
        XCTAssertEqual(store.shownKind, .today)
        await store.settle()
    }

    func testAJournalLineWrittenJustAfterMidnightShowsOnThePage() async throws {
        let (store, _, clock) = await clocked(at: local(11, 30, 23, 59))
        await store.reloadJournal()
        clock.advance(90)
        let written = try XCTUnwrap(store.addJournalLine("Up early for the printer."))
        XCTAssertEqual(store.shownDay, localCalendar.startOfDay(for: local(12, 1, 0, 0)))
        XCTAssertEqual(store.journalOnShownDay, [written.line])
        await store.settle()
        await store.reloadJournal()
        XCTAssertEqual(store.journalOnShownDay, [written.line])
    }

    func testAReadOfTheDayBeforeThatLandsAfterMidnightIsReadAgain() async throws {
        let (store, vault, clock) = await clocked(at: local(11, 30, 23, 59))
        clock.advance(59)
        _ = try await vault.addJournalLine("Slept well.", at: local(11, 30, 9, 0))
        _ = try await vault.addJournalLine("Up early for the printer.", at: local(12, 1, 0, 0))
        await vault.holdJournalReads(true)
        let reading = Task { await store.reloadJournal() }
        while await vault.journalReadsWaiting == 0 { await Task.yield() }
        clock.advance(2)
        store.dayChanged()
        while await vault.journalReadsWaiting < 2 { await Task.yield() }
        // The read of the day before lands first: it is overtaken and reads again, held once more.
        await vault.releaseOneJournalRead()
        let tuesday = JournalLine.day(local(12, 1, 0, 0))
        var waited = 0
        while await vault.journalReadsWaiting < 2, store.journalDate.map({ JournalLine.day($0) }) == tuesday, waited < 400 {
            try await Task.sleep(nanoseconds: 5_000_000)
            waited += 1
        }
        XCTAssertEqual(store.journal, [], "the day before's lines never come back")
        XCTAssertEqual(store.journalDate.map { JournalLine.day($0) }, tuesday)
        await vault.holdJournalReads(false)
        await reading.value
        await until { store.journal.map(\.text) == ["Up early for the printer."] }
        XCTAssertEqual(store.journal.map(\.text), ["Up early for the printer."])
        XCTAssertEqual(store.journalDate.map { JournalLine.day($0) }, tuesday)
    }

    func testAStoreInAnotherZoneShowsTodaysJournal() async throws {
        // Late evening fourteen hours ahead: the local clock names another day for the moment
        // than for that zone's midnight.
        var far = Calendar(identifier: .gregorian)
        far.timeZone = TimeZone(identifier: "Pacific/Kiritimati")!
        let moment = far.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 0))!
        try XCTSkipIf(JournalLine.day(moment) == JournalLine.day(far.startOfDay(for: moment)), "the local zone is that zone")
        let read: @Sendable () -> Date = { moment }
        let devices = DeviceStore(peers: MemoryPeers(now: read), now: read, calendar: far)
        let store = BudStore(vault: MemoryVault(tree: Tree.seedAsMade(now: moment)), devices: devices)
        await store.reload()
        await store.started()
        let written = try XCTUnwrap(store.addJournalLine("Picked the masthead font."))
        XCTAssertEqual(store.journalOnShownDay, [written.line])
        await store.settle()
    }

    // MARK: Writes the vault refuses

    /// The Drop that did not hold: a trash the vault refuses brings the bud back at once and says
    /// why, with no Undo; the next one holds, and a to-do added after it leaves it in the Trash.
    func testATrashTheVaultRefusesComesBackAndSaysWhyAndTheNextOneStays() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        await vault.refuseNextTrash(.refused("A file with that name is already in the trash."))
        store.trash(thread.id)
        XCTAssertNil(store.tree.bud(thread.id))
        XCTAssertNil(store.toasts.current, "no Undo before the vault has taken it")
        await store.settle()
        XCTAssertNotNil(store.tree.bud(thread.id), "the view shows what the vault holds")
        XCTAssertTrue(store.tree.trashed.isEmpty)
        XCTAssertEqual(
            store.toasts.current?.action.message,
            "Couldn't trash Launch the newsletter: a file with that name is already in the trash."
        )
        XCTAssertNil(store.toasts.current?.action.undo)

        store.trash(thread.id)
        await store.settle()
        XCTAssertNil(store.tree.bud(thread.id))
        XCTAssertEqual(store.toasts.current?.action.message, "Trashed Launch the newsletter")
        XCTAssertNotNil(store.toasts.current?.action.undo)
        XCTAssertNotNil(store.addToday("Book the printer"))
        await store.settle()
        XCTAssertNil(store.tree.bud(thread.id), "adding a to-do does not bring it back")
        XCTAssertEqual(store.tree.trashed.map(\.id), [thread.id])
        let record = try await vault.snapshot().first { $0.path == thread.id.uuidString }
        XCTAssertEqual(record?.place, .trash)
    }

    /// File from Left from: a move the vault refuses puts the bud back where it was and says
    /// why, and offers no Undo.
    func testAMoveTheVaultRefusesPutsTheBudBackAndSaysWhy() async throws {
        let (store, vault) = await loaded()
        let name = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" })
        let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" })
        await vault.refuseNextMove(.refused("Not allowed there"))
        XCTAssertTrue(store.move(name.id, under: roadmap.id))
        XCTAssertEqual(store.tree.bud(name.id)?.parent, roadmap.id)
        await store.settle()
        XCTAssertEqual(store.tree.bud(name.id)?.parent, name.parent)
        XCTAssertEqual(store.toasts.current?.action.message, "Couldn't move Pick a name: not allowed there.")
        XCTAssertNil(store.toasts.current?.action.undo)
    }

    /// A bud the vault moved under the store's feet, as a sync does before the store has read
    /// it: the trash finds it at its new path and holds.
    func testATrashFollowsABudTheVaultMovedUnderTheStore() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        let inside = store.tree.descendants(of: thread.id)
        await vault.repath(thread.id, to: "Threads/Launch the newsletter.md")
        store.trash(thread.id)
        await store.settle()
        XCTAssertNil(store.tree.bud(thread.id))
        XCTAssertEqual(store.tree.trashed.map(\.id), [thread.id], "the bud keeps its id across the move")
        XCTAssertEqual(store.toasts.current?.action.message, "Trashed Launch the newsletter")
        let record = try await vault.snapshot().first { $0.path == "Threads/Launch the newsletter.md" }
        XCTAssertEqual(record?.place, .trash)
        XCTAssertTrue(inside.allSatisfy { store.tree.bud($0) == nil })

        store.toasts.undo()
        for _ in 0..<200 where store.tree.bud(thread.id) == nil { try? await Task.sleep(for: .milliseconds(10)) }
        await store.settle()
        XCTAssertNotNil(store.tree.bud(thread.id), "Undo restores it at the path the vault gave it")
        XCTAssertTrue(store.tree.trashed.isEmpty)
    }

    /// A trash refused while a reload is already reading: that read cannot drop the rebuild, so
    /// the bud shows again once the reads are done.
    func testATrashRefusedWhileAReloadReadsStillBringsTheBudBack() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        await vault.refuseNextTrash(.refused("No room in the trash"))
        await vault.holdReads(true)
        store.trash(thread.id)
        let reading = Task { await store.reload() }
        var waiting = 0
        for _ in 0..<200 where waiting == 0 {
            waiting = await vault.readsWaiting
            if waiting == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        }
        XCTAssertGreaterThan(waiting, 0, "a reload is reading")
        await until { store.toasts.current != nil }
        await vault.holdReads(false)
        await reading.value
        await store.settle()
        await store.reload()
        XCTAssertNotNil(store.tree.bud(thread.id), "the view shows what the vault holds")
        XCTAssertTrue(store.tree.trashed.isEmpty)
        XCTAssertEqual(store.toasts.current?.action.message, "Couldn't trash Launch the newsletter: no room in the trash.")
    }

    /// Taking back a bud the vault moved under the store: the store looks for it by the title
    /// it had, though the tree no longer holds it.
    func testTakingBackABudTheVaultMovedFindsItByItsTitle() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first)
        let planted = try XCTUnwrap(store.add("Book the printer", todo: true, under: thread.id))
        await store.settle()
        await vault.repath(planted.id, to: "Moved/Book the printer.md")
        store.remove(planted.id)
        await store.settle()
        let records = try await vault.snapshot()
        XCTAssertFalse(records.contains { $0.title == "Book the printer" })
        XCTAssertNil(store.tree.bud(planted.id))
        XCTAssertNotEqual(store.toasts.current?.action.message.hasPrefix("Couldn't"), true)
    }

    /// A bud the vault no longer has anywhere: the trash says so and the bud shows as the vault
    /// holds it.
    func testATrashOfABudTheVaultCannotFindSaysSo() async throws {
        let (store, vault) = await loaded()
        let thread = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
        await vault.refuseNextTrash(.notFound(thread.id.uuidString))
        store.trash(thread.id)
        await store.settle()
        XCTAssertNotNil(store.tree.bud(thread.id))
        XCTAssertEqual(
            store.toasts.current?.action.message,
            "Couldn't trash Launch the newsletter: it is no longer where Bud last saw it."
        )
    }

    /// Today from Left from: a plan the vault refuses says why, and the drop's toast with its
    /// Undo shows only for one it took.
    func testPlanningForTodayShowsItsUndoOnlyOnceTheVaultTookIt() async throws {
        let (store, _) = await loaded()
        let name = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" && $0.isTodo })
        var landed = false
        store.planToday(name.id) { landed = true }
        XCTAssertFalse(landed)
        await store.settle()
        XCTAssertTrue(landed)
        XCTAssertNotNil(store.tree.bud(name.id)?.when)
    }

    // MARK: The order of a level

    /// Move earlier lands in the vault, numbering the level only as far as the move reaches: a
    /// store read again over it, as after a relaunch, has the same order, and Undo takes the
    /// numbers off again, there too.
    func testMoveEarlierLandsInTheVaultSurvivesAReloadAndUndoLandsTheOldOrder() async throws {
        let vault = MemoryVault(tree: Tree())
        for name in ["Studio", "Attic", "Pantry", "Cellar"] {
            _ = try await vault.create(parent: nil, title: name, kind: .note, source: nil, preferredPath: nil)
        }
        // No numbers, as a folder made outside the app reads.
        try await vault.clearOrder(under: nil)
        let store = BudStore(vault: vault)
        await store.reload()
        await store.started()
        let areas = store.tree.children(of: rootID)
        XCTAssertEqual(areas.map(\.text), ["Attic", "Cellar", "Pantry", "Studio"], "No numbers: by name")
        XCTAssertTrue(store.shift(areas[2].id, by: -1))
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Moved earlier", "once the vault has it")
        let numbers = try await vault.snapshot().map(\.order)
        XCTAssertEqual(numbers, [1, 2, 3, nil], "Numbered through the farther of the two, the rest by name")

        let relaunched = BudStore(vault: vault)
        await relaunched.reload()
        XCTAssertEqual(relaunched.tree.children(of: rootID).map(\.text), ["Attic", "Pantry", "Cellar", "Studio"])

        store.toasts.current?.action.undo?()
        await until { store.tree.children(of: rootID).map(\.text) == ["Attic", "Cellar", "Pantry", "Studio"] }
        await store.settle()
        let cleared = try await vault.snapshot().map(\.order)
        XCTAssertEqual(cleared, [nil, nil, nil, nil], "Undo takes off the numbers the move gave")
        let again = BudStore(vault: vault)
        await again.reload()
        XCTAssertEqual(again.tree.children(of: rootID).map(\.text), ["Attic", "Cellar", "Pantry", "Studio"])
    }

    /// A bud planted in a level put in order by hand takes the next number, in the vault too.
    func testABudPlantedInANumberedLevelTakesTheNextNumber() async throws {
        let (store, vault) = await loaded()
        let made = try XCTUnwrap(store.add("Zine swap", todo: false, under: rootID))
        XCTAssertEqual(store.tree.children(of: rootID).last?.id, made.id)
        await store.settle()
        let record = try await vault.bud(store.tree.path(of: made.id))
        XCTAssertNotNil(record?.order)
        XCTAssertEqual(store.tree.children(of: rootID).last?.text, "Zine swap")
    }

    /// Sort by name takes the numbers off a level, and Undo puts them back.
    func testSortByNameTakesTheNumbersOffAndUndoPutsThemBack() async throws {
        let (store, vault) = await loaded()
        let before = store.tree.children(of: rootID).map(\.text)
        store.sortByName(under: rootID)
        await store.settle()
        XCTAssertEqual(
            store.tree.children(of: rootID).map(\.text),
            ["Gift ideas", "Health reset", "Launch the newsletter", "Learn a language", "Q4 roadmap", "Routines", "Side project"]
        )
        XCTAssertEqual(store.toasts.current?.action.message, "Sorted by name")
        let numbers = try await vault.snapshot().filter { $0.parent == nil && $0.place == .everything }.compactMap(\.order)
        XCTAssertEqual(numbers, [])
        store.toasts.current?.action.undo?()
        await until { store.tree.children(of: rootID).map(\.text) == before }
        await store.settle()
        XCTAssertEqual(store.tree.children(of: rootID).map(\.text), before)
    }

    /// An area dragged above another keeps its place in the vault, and after a relaunch.
    func testAnAreaDroppedAboveAnotherKeepsItsPlace() async throws {
        let (store, vault) = await laidOut()
        let areas = SidebarItem.areas(in: store.tree).map(\.id)
        let last = try XCTUnwrap(areas.last)
        XCTAssertTrue(store.drop(last, at: 0, in: areas))
        XCTAssertEqual(SidebarItem.areas(in: store.tree).map(\.id), [last] + areas.dropLast())
        XCTAssertFalse(store.drop(last, at: 1, in: SidebarItem.areas(in: store.tree).map(\.id)), "its own gap changes nothing")
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Moved")
        let relaunched = BudStore(vault: vault)
        await relaunched.reload()
        XCTAssertEqual(SidebarItem.areas(in: relaunched.tree).map(\.id), [last] + areas.dropLast())
        store.toasts.current?.action.undo?()
        await until { SidebarItem.areas(in: store.tree).map(\.id) == areas }
        XCTAssertEqual(SidebarItem.areas(in: store.tree).map(\.id), areas)
    }

    /// Sort by Newest is kept on the folder's own frontmatter, takes the level's numbers off, and
    /// Undo puts both back.
    func testSortByNewestIsKeptOnTheFolderAndUndoPutsTheNumbersBack() async throws {
        let (store, vault) = await loaded()
        let area = try XCTUnwrap(store.tree.children(of: rootID).first { !store.tree.children(of: $0.id).isEmpty })
        XCTAssertEqual(FolderSort.of(area.id, in: store.tree), .manual, "the seed's levels are numbered")
        let before = store.tree.orders(under: area.id)
        store.setSort(area.id, .newest)
        XCTAssertEqual(FolderSort.of(area.id, in: store.tree), .newest)
        XCTAssertTrue(store.tree.numbered(under: area.id).isEmpty)
        await store.settle()
        XCTAssertEqual(store.toasts.current?.action.message, "Sorted by newest")
        let record = try await vault.bud(store.tree.path(of: area.id))
        XCTAssertEqual(record?.sort, "newest")
        let relaunched = BudStore(vault: vault)
        await relaunched.reload()
        XCTAssertEqual(FolderSort.of(area.id, in: relaunched.tree), .newest)

        store.setSort(area.id, .newest)
        XCTAssertEqual(store.toasts.current?.action.message, "Sorted by newest", "the sort shown already writes nothing")
        store.toasts.current?.action.undo?()
        await until { store.tree.bud(area.id)?.sort == nil && !store.tree.numbered(under: area.id).isEmpty }
        await store.settle()
        XCTAssertEqual(store.tree.orders(under: area.id), before)
        XCTAssertEqual(FolderSort.of(area.id, in: store.tree), .manual)
        let undone = try await vault.bud(store.tree.path(of: area.id))
        XCTAssertNil(undone?.sort)
    }

    // MARK: open a bud under no area

    func testOpeningAnInboxToDoShowsItsPageWithNoRowAndBackReturnsToTheInbox() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let todo = try XCTUnwrap(store.capture("Ask the printer about paper stock", todo: true))
        await store.settle()
        XCTAssertTrue(store.tree.ancestors(of: todo.id).contains(inboxID))
        store.show(.inbox)
        XCTAssertTrue(store.openPage(todo.id))
        XCTAssertEqual(store.center, todo.id)
        XCTAssertEqual(store.surface, .files)
        XCTAssertNil(store.opened)
        XCTAssertEqual(store.page, todo.id)
        XCTAssertEqual(store.backRow, .inbox)

        store.show(.inbox)
        XCTAssertEqual(store.opened, .inbox)
        XCTAssertNil(store.backRow)
    }

    func testOpeningAnInboxToDoFromTheCalendarShowsItsPageToo() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let todo = try XCTUnwrap(store.capture("Ask the printer about paper stock", todo: true))
        store.show(.calendar)
        store.openAsFile(todo.id)
        XCTAssertNil(store.opened)
        XCTAssertEqual(store.page, todo.id)
        XCTAssertEqual(store.backRow, .calendar)
    }

    func testAPageWithNoRowOpenedFromAnotherKeepsTheRowBackGoesTo() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let first = try XCTUnwrap(store.capture("Ask the printer about paper stock", todo: true))
        let second = try XCTUnwrap(store.capture("Book the hall for the launch", todo: true))
        store.show(.inbox)
        store.openAsFile(first.id)
        store.openAsFile(second.id)
        XCTAssertEqual(store.center, second.id)
        XCTAssertEqual(store.backRow, .inbox)

        store.openTrash()
        XCTAssertNil(store.backRow, "The Trash is another page with no row")
    }

    func testOpeningAToDoInsideAnAreaStillOpensTheAreasRow() async throws {
        let (store, _) = await laidOut()
        store.dayFace = true
        let area = try named("Side project", in: store)
        let todo = try XCTUnwrap(store.add("Send the first issue", todo: true, under: area.id))
        store.show(.inbox)
        XCTAssertTrue(store.openPage(todo.id))
        XCTAssertEqual(store.center, todo.id)
        XCTAssertEqual(store.surface, .files)
        XCTAssertEqual(store.opened, .area(area.id))
        XCTAssertNil(store.backRow)
    }

    func testOpeningAWarehouseBudShowsItsPageWithNoRow() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let area = try named("Launch the newsletter", in: store)
        let template = try XCTUnwrap(store.add("Weekly review", todo: false, under: area.id))
        XCTAssertTrue(store.keepAsTemplate(template.id))
        await store.settle()
        XCTAssertTrue(store.tree.ancestors(of: template.id).contains(warehouseID))
        store.show(.today)
        XCTAssertTrue(store.openPage(template.id))
        XCTAssertEqual(store.center, template.id)
        XCTAssertEqual(store.surface, .files)
        XCTAssertNil(store.opened)
        XCTAssertEqual(store.page, template.id)
        XCTAssertEqual(store.backRow, .today)
    }

    func testAnOpenAreaThatGoesStillHandsItsPlaceToToday() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let area = try XCTUnwrap(store.add("Spring fair", todo: false, under: rootID))
        store.show(.area(area.id))
        store.trash(area.id)
        XCTAssertEqual(store.opened, .today)
    }

    func testTrashingAnInboxToDoFromItsPageGoesBackToTheInboxNotEverything() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let todo = try XCTUnwrap(store.capture("Ask the printer about paper stock", todo: true))
        store.show(.inbox)
        store.openAsFile(todo.id)
        store.trash(todo.id)
        await store.settle()
        XCTAssertEqual(store.opened, .inbox)
        XCTAssertNil(store.page)
    }

    func testAnInboxToDoRemovedBySyncWhileItsPageShowsGoesBackToTheInbox() async throws {
        let (store, vault) = await loaded()
        store.dayFace = true
        let todo = try XCTUnwrap(store.capture("Ask the printer about paper stock", todo: true))
        await store.settle()
        store.show(.inbox)
        store.openAsFile(todo.id)
        await vault.externalChange { $0.remove(todo.id) }
        await store.reload()
        XCTAssertEqual(store.opened, .inbox)
        XCTAssertEqual(store.center, rootID)
    }

    func testAPageOpenedFromNoRowGoesToTodayWhenItsBudGoes() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let area = try named("Launch the newsletter", in: store)
        let template = try XCTUnwrap(store.add("Weekly review", todo: false, under: area.id))
        XCTAssertTrue(store.keepAsTemplate(template.id))
        await store.settle()
        store.openWarehouse()
        store.openAsFile(template.id)
        XCTAssertNil(store.backRow)
        store.trash(template.id)
        await store.settle()
        XCTAssertEqual(store.opened, .today)
    }

    func testBackFromAPageOpenedInAnAreaThatGoesIsToday() async throws {
        let (store, _) = await loaded()
        store.dayFace = true
        let todo = try XCTUnwrap(store.capture("Ask the printer about paper stock", todo: true))
        let area = try XCTUnwrap(store.add("Spring fair", todo: false, under: rootID))
        XCTAssertNotNil(store.add("Book the hall", todo: true, under: area.id), "an area holds something")
        store.show(.area(area.id))
        store.openAsFile(todo.id)
        XCTAssertEqual(store.backRow, .area(area.id))
        store.trash(area.id)
        await store.settle()
        XCTAssertNil(store.opened)
        XCTAssertEqual(store.backRow, .today)
    }
}
#endif
