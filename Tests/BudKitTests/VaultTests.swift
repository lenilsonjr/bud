import XCTest
@testable import BudKit

final class VaultTests: XCTestCase {
    private func vault() -> MemoryVault { MemoryVault(tree: Tree.seedAsMade()) }

    private func path(of title: String, in records: [BudRecord]) throws -> String {
        try XCTUnwrap(records.first { $0.title == title }, "No bud titled \(title)").path
    }

    func testRecordsRoundTripTheSeedWorld() {
        let seed = Tree.seedAsMade()
        let back = Tree(records: seed.records())
        XCTAssertEqual(Set(back.buds.map(\.id)), Set(seed.buds.map(\.id)))
        for bud in seed.buds {
            let other = back.bud(bud.id)
            XCTAssertEqual(other?.text, bud.text)
            XCTAssertEqual(other?.parent, bud.parent)
            XCTAssertEqual(other?.state, bud.state)
            XCTAssertEqual(other?.due, bud.due)
            XCTAssertEqual(other?.when, bud.when)
            XCTAssertEqual(other?.pinned, bud.pinned)
            XCTAssertEqual(other?.source, bud.source)
            XCTAssertEqual(other?.body, bud.body)
        }
        XCTAssertEqual(back.records(), Tree(records: back.records()).records(), "A second trip changes nothing")
    }

    func testTheJournalIsAPlaceOfItsOwn() async throws {
        XCTAssertEqual(BudPlace(rawValue: "journal"), .journal)
        let vault = vault()
        let moment = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9, minute: 10)))
        _ = try await vault.addJournalLine("Slept well.", at: moment)
        let records = try await vault.snapshot()
        XCTAssertFalse(records.contains { $0.place == .journal })
        let lines = try await vault.journal(moment)
        XCTAssertEqual(lines, [JournalLine(time: "09:10", text: "Slept well.")])
    }

    func testRecordsCarryPlaceKindAndParent() async throws {
        let records = try await vault().snapshot()
        let thread = try XCTUnwrap(records.first { $0.title == "Launch the newsletter" })
        XCTAssertEqual(thread.kind, .todo)
        XCTAssertNil(thread.parent)
        XCTAssertEqual(thread.place, .everything)
        XCTAssertTrue(thread.pinned)
        let name = try XCTUnwrap(records.first { $0.title == "Pick a name" })
        XCTAssertEqual(name.parent, thread.path)
        XCTAssertNotNil(name.due)
        let capture = try XCTUnwrap(records.first { $0.title == "Ask the printer about paper samples" })
        XCTAssertEqual(capture.place, .inbox)
        XCTAssertEqual(capture.source, "mac")
        let note = try XCTUnwrap(records.first { $0.title == "Routines" })
        XCTAssertEqual(note.kind, .note)
        XCTAssertNil(note.state)
    }

    func testParentsComeBeforeChildren() async throws {
        let records = try await vault().snapshot()
        var seen: Set<String> = []
        for record in records {
            if let parent = record.parent, parent != inboxID.uuidString {
                XCTAssertTrue(seen.contains(parent), "\(record.title) came before its parent")
            }
            seen.insert(record.path)
        }
    }

    func testCreateEditTickMoveTrashAndRestore() async throws {
        let vault = vault()
        var records = try await vault.snapshot()
        let thread = try path(of: "Launch the newsletter", in: records)
        let other = try path(of: "Q4 roadmap", in: records)

        let made = try await vault.create(parent: thread, title: "Book the printer", kind: .todo, source: nil, preferredPath: nil)
        records = try await vault.snapshot()
        let created = try XCTUnwrap(records.first { $0.path == made })
        XCTAssertEqual(created.parent, thread)
        XCTAssertEqual(created.state, .open)

        _ = try await vault.rename(made, to: "Book the printer early")
        try await vault.setBody(made, "Ask about paper weights.")
        try await vault.setPinned(made, true)
        try await vault.setState(made, .done)
        records = try await vault.snapshot()
        let edited = try XCTUnwrap(records.first { $0.path == made })
        XCTAssertEqual(edited.title, "Book the printer early")
        XCTAssertEqual(edited.body, "Ask about paper weights.")
        XCTAssertTrue(edited.pinned)
        XCTAssertEqual(edited.state, .done)

        try await vault.setState(made, nil)
        let note = try await vault.snapshot().first { $0.path == made }
        XCTAssertEqual(note?.kind, .note)

        _ = try await vault.move(made, to: other)
        records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == made }?.parent, other)

        try await vault.trash(made)
        records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == made }?.place, .trash)
        let restored = try await vault.restore(made)
        XCTAssertEqual(restored, made)
        records = try await vault.snapshot()
        XCTAssertEqual(records.first { $0.path == made }?.place, .everything)
        XCTAssertEqual(records.first { $0.path == made }?.parent, other)
    }

    func testTrashTakesTheBranchAndRestoreBringsItBack() async throws {
        let vault = vault()
        let before = try await vault.snapshot()
        let thread = try path(of: "Launch the newsletter", in: before)
        try await vault.trash(thread)
        let during = try await vault.snapshot()
        XCTAssertEqual(during.count, before.count)
        XCTAssertEqual(during.filter { $0.place == .trash }.count, 11)
        _ = try await vault.restore(thread)
        let after = try await vault.snapshot()
        XCTAssertEqual(Set(after), Set(before))
        XCTAssertEqual(after.map(\.path), before.map(\.path), "Same reading order")
    }

    func testDeleteForeverAndEmptyTrash() async throws {
        let vault = vault()
        let records = try await vault.snapshot()
        let roadmap = try path(of: "Q4 roadmap", in: records)
        let language = try path(of: "Learn a language", in: records)
        try await vault.trash(roadmap)
        try await vault.trash(language)
        try await vault.deleteForever(roadmap)
        var now = try await vault.snapshot()
        XCTAssertNil(now.first { $0.title == "Q4 roadmap" })
        XCTAssertEqual(now.first { $0.title == "Learn a language" }?.place, .trash)
        try await vault.emptyTrash()
        now = try await vault.snapshot()
        XCTAssertEqual(now.filter { $0.place == .trash }.count, 0)
    }

    func testAMoveUnderItsOwnBranchIsRefused() async throws {
        let vault = vault()
        let records = try await vault.snapshot()
        let thread = try path(of: "Launch the newsletter", in: records)
        let name = try path(of: "Pick a name", in: records)
        do {
            _ = try await vault.move(thread, to: name)
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error as? VaultError, .refused("Cannot move \(thread) there"))
        }
    }

    func testAnUnknownPathIsNotFound() async {
        let vault = vault()
        do {
            try await vault.setBody(UUID().uuidString, "x")
            XCTFail("Expected not found")
        } catch {
            XCTAssertTrue(error is VaultError)
        }
    }

    func testQueriesAnswerFromTheTree() async throws {
        let vault = vault()
        let records = try await vault.snapshot()
        let name = try path(of: "Pick a name", in: records)
        let thread = try path(of: "Launch the newsletter", in: records)

        let counts = try await vault.counts(name)
        XCTAssertEqual(counts, CountsRecord(inside: 3, openTodos: 2))

        let hits = try await vault.search("sender", limit: 10)
        XCTAssertEqual(hits.map(\.title), ["Set up the sender"])
        XCTAssertEqual(hits.first?.trail, ["Everything", "Launch the newsletter"])

        let today = try await vault.today(Date())
        XCTAssertTrue(today.contains { $0.bud.title == "Verify the address" })
        XCTAssertTrue(today.contains { $0.bud.title == "A walk before the first meeting" })

        let next = try await vault.nextStep(under: thread, date: Date())
        XCTAssertEqual(next?.bud.title, "Verify the address")
        let nowhere = try await vault.nextStep(under: try path(of: "Routines", in: records), date: Date())
        XCTAssertNil(nowhere)
    }

    func testTheDayPullFromAndProjectsAnswerFromTheTree() async throws {
        let calendar = Calendar.current
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30))!
        func on(_ offset: Int, hour: Int = 0) -> Date {
            calendar.date(byAdding: DateComponents(day: offset, hour: hour), to: day)!
        }
        let vault = MemoryVault(tree: Tree())
        try await vault.reset(to: [
            BudRecord(path: "Launch", title: "Launch the newsletter", created: on(-60)),
            BudRecord(path: "Name", parent: "Launch", title: "Pick a name", kind: .todo, state: .open,
                      when: on(0), due: on(3), created: on(-59)),
            BudRecord(path: "Readers", parent: "Name", title: "Ask readers", kind: .todo, state: .done, created: on(-58)),
            BudRecord(path: "Domain", parent: "Name", title: "Check the domain", kind: .todo, state: .open,
                      due: on(1), created: on(-57)),
            BudRecord(path: "Shortlist", parent: "Name", title: "Shortlist", created: on(-56)),
            BudRecord(path: "Welcome", parent: "Launch", title: "Write the welcome issue", kind: .todo, state: .open,
                      when: on(-2), created: on(-55)),
            BudRecord(path: "Draft", parent: "Welcome", title: "Draft it", kind: .todo, state: .open, created: on(-54)),
            BudRecord(path: "Send", parent: "Launch", title: "Send at nine", kind: .todo, state: .done,
                      when: on(0, hour: 9), created: on(-53)),
            BudRecord(path: "Reading", title: "Reading", created: on(-52)),
            BudRecord(path: "Essay", parent: "Reading", title: "Read the old essay", kind: .todo, state: .open,
                      when: on(-10, hour: 8), due: on(20), created: on(-51)),
            BudRecord(path: "Quiet", title: "Quiet", created: on(-50)),
            BudRecord(path: "Shipped", title: "Shipped", kind: .todo, state: .done, created: on(-47)),
            BudRecord(path: "Wrap", parent: "Shipped", title: "Wrap up", kind: .todo, state: .open, created: on(-46)),
            BudRecord(path: "Thank", parent: "Wrap", title: "Thank the printer", kind: .todo, state: .open, created: on(-45)),
            BudRecord(path: "Printer", title: "Call the printer", kind: .todo, state: .open, when: on(0),
                      created: on(-49), place: .inbox),
            BudRecord(path: "Reply", title: "Late reply", kind: .todo, state: .open, when: on(-1), due: on(-5),
                      created: on(-48), place: .inbox),
        ])

        let today = try await vault.day(day)
        XCTAssertEqual(today.map(\.bud.title), ["Pick a name", "Call the printer", "Send at nine"])
        let rolled = try await vault.today(day)
        XCTAssertTrue(rolled.contains { $0.bud.title == "Write the welcome issue" }, "Today still rolls forward")

        let left = try await vault.leftFrom(day)
        XCTAssertEqual(left.map(\.bud.title), ["Read the old essay", "Write the welcome issue", "Late reply"])

        let due = try await vault.dueSoon(day)
        XCTAssertEqual(due.map(\.bud.title), ["Late reply", "Check the domain", "Pick a name"])

        let areas = try await vault.areaNextSteps()
        XCTAssertEqual(areas.map(\.title), ["Launch the newsletter", "Reading"])
        XCTAssertEqual(areas.map(\.next.bud.title), ["Check the domain", "Read the old essay"])

        let projects = try await vault.projects(day)
        XCTAssertEqual(projects.map(\.row.bud.title), ["Pick a name", "Write the welcome issue", "Wrap up"])
        let launch = try XCTUnwrap(areas.first).path
        XCTAssertEqual(projects.map(\.area), [launch, launch, nil], "a finished thread is the Archive, not an area")
        XCTAssertEqual(projects.map { [$0.done, $0.total] }, [[1, 2], [0, 1], [0, 1]])
        XCTAssertEqual(projects.map(\.next?.bud.title), ["Check the domain", "Draft it", "Thank the printer"])
        XCTAssertEqual(projects.first?.row.bud.due, on(3))
        let earlier = try await vault.projects(on(-2))
        XCTAssertEqual(earlier.first?.row.bud.title, "Write the welcome issue")
    }

    func testAMomentFallsOnTheDayOfTheZoneItIsReadIn() throws {
        func calendar(_ seconds: Int) -> Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: seconds)!
            return calendar
        }
        let utc = calendar(0)
        let moment = { (text: String) in try XCTUnwrap(ISO8601DateFormatter().date(from: text)) }
        let created = Date(timeIntervalSince1970: 0)
        var tree = Tree()
        tree.buds = [
            Bud(text: "Early", state: .open, when: try moment("2026-12-01T00:30:00+02:00"), created: created),
            Bud(text: "Late", state: .open, when: try moment("2026-11-30T23:30:00-05:00"), created: created),
            Bud(text: "Bake", state: .open, when: try moment("2026-11-30T12:00:00Z"), created: created),
            Bud(text: "Ask", state: .open, when: try moment("2026-11-30T12:00:00Z"), created: created),
        ]
        let thirtieth = try moment("2026-11-30T12:00:00Z")
        let first = try moment("2026-12-01T12:00:00Z")
        XCTAssertEqual(tree.day(on: thirtieth, calendar: utc).map(\.text), ["Ask", "Bake", "Early"],
                       "ties go by title, as the core breaks them")
        XCTAssertEqual(tree.day(on: first, calendar: utc).map(\.text), ["Late"])
        XCTAssertEqual(tree.leftFrom(on: first, calendar: utc).map(\.text), ["Ask", "Bake", "Early"])
        XCTAssertEqual(tree.day(on: first, calendar: calendar(7200)).map(\.text), ["Early", "Late"])
    }

    func testWatchHearsExternalChangesUntilCancelled() async throws {
        let vault = vault()
        let heard = Counter()
        let watch = try await vault.watch { heard.bump() }
        await vault.externalChange { $0.add("Added in the folder", todo: false, under: rootID) }
        XCTAssertEqual(heard.value, 1)
        let records = try await vault.snapshot()
        XCTAssertNotNil(records.first { $0.title == "Added in the folder" })
        watch.cancel()
        try await Task.sleep(for: .milliseconds(100))
        await vault.externalChange { $0.add("Added again", todo: false, under: rootID) }
        XCTAssertEqual(heard.value, 1)
    }

    func testAFileVaultWritesAfterEveryChangeAndReadsItBack() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vault-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let vault = MemoryVault(tree: Tree.seedAsMade(), fileURL: url)
        let made = try await vault.create(parent: nil, title: "Plan the spring issue", kind: .note, source: nil, preferredPath: nil)
        let data = try Data(contentsOf: url)
        let tree = try JSONDecoder().decode(Tree.self, from: data)
        XCTAssertEqual(tree.bud(Bud.id(forPath: made))?.text, "Plan the spring issue")
    }

    func testPathsThatAreNotIdsStillMapToOneStableBud() {
        XCTAssertEqual(Bud.id(forPath: "launch/pick-a-name.md"), Bud.id(forPath: "launch/pick-a-name.md"))
        XCTAssertNotEqual(Bud.id(forPath: "launch/pick-a-name.md"), Bud.id(forPath: "launch/set-up-the-sender.md"))
        let id = UUID()
        XCTAssertEqual(Bud.id(forPath: id.uuidString), id)
    }

    func testPlantingAnItemTwiceFindsTheBudItMade() async throws {
        let vault = vault()
        let first = try await vault.plant(parent: nil, title: "Lease draft", kind: .note, from: "mail:M-1", preferredPath: nil)
        XCTAssertTrue(first.new)
        let record = try await vault.snapshot().first { $0.path == first.path }
        XCTAssertEqual(record?.from, "mail:M-1")
        XCTAssertEqual(record?.title, "Lease draft")

        let again = try await vault.plant(parent: vault.inboxPath, title: "Lease draft", kind: .note, from: "mail:M-1", preferredPath: nil)
        XCTAssertEqual(again, Planting(path: first.path, new: false))

        try await vault.trash(first.path)
        let after = try await vault.plant(parent: nil, title: "Lease draft", kind: .note, from: "mail:M-1", preferredPath: nil)
        XCTAssertTrue(after.new, "a bud in the Trash is planted again")
    }

    func testAListingHoldsTheChildrenAndTheFilesAndRepositoriesKeptThere() async throws {
        let vault = vault()
        let records = try await vault.snapshot()
        let thread = try path(of: "Launch the newsletter", in: records)
        let name = try path(of: "Pick a name", in: records)
        let file = FileRecord(
            path: "Launch the newsletter/Media kit.pdf", name: "Media kit.pdf", fileExtension: "pdf", size: 9,
            modified: Date(timeIntervalSince1970: 1_700_000_000))
        let repo = RepositoryRecord(
            path: "Launch the newsletter/Website", name: "Website", branch: "main",
            modified: Date(timeIntervalSince1970: 1_700_000_000))
        await vault.keepListing(files: [file], repositories: [repo], in: thread)

        let listing = try await vault.listing(thread)
        let children = records.filter { $0.parent == thread }.map(\.path)
        XCTAssertEqual(Set(listing.buds), Set(children))
        XCTAssertTrue(listing.folders.contains(name), "A bud with buds inside is a folder too")
        XCTAssertEqual(listing.files, [file])
        XCTAssertEqual(listing.repositories, [repo])

        let top = try await vault.listing(nil)
        XCTAssertTrue(top.buds.contains(thread))
        XCTAssertTrue(top.files.isEmpty)
        XCTAssertTrue(top.repositories.isEmpty)
        do {
            _ = try await vault.listing(UUID().uuidString)
            XCTFail("An unknown folder is not listed")
        } catch VaultError.notFound {}
    }

    func testAnEmojiATimeAndALengthReachTheRecordAndComeBack() async throws {
        let vault = vault()
        let records = try await vault.snapshot()
        let area = try path(of: "Launch the newsletter", in: records)
        let todo = try path(of: "Pick a name", in: records)
        let at = Date(timeIntervalSince1970: 1_796_048_400)
        try await vault.setEmoji(area, "🚀")
        try await vault.setEmoji(todo, "👩‍💻")
        try await vault.setWhen(todo, at)
        try await vault.setLength(todo, 90)
        let after = try await vault.snapshot()
        let areaRecord = try XCTUnwrap(after.first { $0.path == area })
        let todoRecord = try XCTUnwrap(after.first { $0.path == todo })
        XCTAssertEqual(areaRecord.emoji, "🚀")
        XCTAssertEqual(todoRecord.emoji, "👩‍💻")
        XCTAssertEqual(todoRecord.when, at)
        XCTAssertEqual(todoRecord.length, 90)
        let text = try await vault.text(todo)
        XCTAssertTrue(text.contains("emoji: 👩‍💻\nlength: 90\n"), text)

        let back = Tree(records: after)
        let bud = try XCTUnwrap(back.bud(Bud.id(forPath: todo)))
        XCTAssertEqual(bud.emoji, "👩‍💻")
        XCTAssertEqual(bud.length, 90)
        XCTAssertEqual(back.records(), Tree(records: back.records()).records(), "a second trip changes nothing")

        let data = try JSONEncoder().encode(back)
        let decoded = try JSONDecoder().decode(Tree.self, from: data)
        XCTAssertEqual(decoded.bud(bud.id)?.emoji, "👩‍💻")
        XCTAssertEqual(decoded.bud(bud.id)?.length, 90)

        try await vault.setEmoji(area, "")
        try await vault.setLength(todo, nil)
        let cleared = try await vault.snapshot()
        XCTAssertNil(cleared.first { $0.path == area }?.emoji)
        XCTAssertNil(cleared.first { $0.path == todo }?.length)
    }

    func testAnEmojiThatIsNotOneEmojiIsRefused() async throws {
        let vault = vault()
        let records = try await vault.snapshot()
        let area = try path(of: "Launch the newsletter", in: records)
        for bad in ["🚀🚀", "a", "🚀 Launch", ":)"] {
            do {
                try await vault.setEmoji(area, bad)
                XCTFail("\(bad) was taken")
            } catch let error as VaultError {
                XCTAssertEqual(error, .refused("Not one emoji: \(bad)"))
            }
        }
        try await vault.setEmoji(area, "🚀")
        for bad in [0, -5, BudLength.max + 1] {
            do {
                try await vault.setLength(area, bad)
                XCTFail("\(bad) was taken")
            } catch let error as VaultError {
                XCTAssertEqual(error, .refused("Not a length in minutes: \(bad)"))
            }
        }
        do {
            try await vault.setEmoji(area, "©")
            XCTFail("a text symbol was taken")
        } catch is VaultError {}
        let after = try await vault.snapshot()
        XCTAssertEqual(after.first { $0.path == area }?.emoji, "🚀", "the old one is kept")
        XCTAssertNil(after.first { $0.path == area }?.length)
    }

    func testTheTreeAndTheStoreKeepTheOldValueForWhatAVaultRefuses() throws {
        var tree = Tree.seedAsMade()
        let id = try XCTUnwrap(tree.children(of: rootID).first).id
        tree.setEmoji(id, "🚀")
        tree.setLength(id, 30)
        tree.setEmoji(id, "🚀🚀")
        tree.setLength(id, 0)
        tree.setLength(id, BudLength.max + 1)
        XCTAssertEqual(tree.bud(id)?.emoji, "🚀")
        XCTAssertEqual(tree.bud(id)?.length, 30)
        XCTAssertEqual(BudLength.max, 10_080, "a week, as the core keeps it")
    }

    /// The cases the core's rule runs too, so the two copies cannot drift.
    func testBudEmojiAgreesWithTheCoreOnTheSharedCases() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("core/bud-core/tests/emoji-cases.json"))
        let cases = try JSONDecoder().decode([String: [String]].self, from: data)
        let one = try XCTUnwrap(cases["one"]), not = try XCTUnwrap(cases["not"])
        XCTAssertFalse(one.isEmpty)
        for text in one { XCTAssertTrue(BudEmoji.isOne(text), text.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")) }
        for text in not { XCTAssertFalse(BudEmoji.isOne(text), text.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")) }
    }

    func testATimedWhenIsTheSameInstantOnEveryDevice() throws {
        let at = Date(timeIntervalSince1970: 1_796_048_400) // 2026-11-30 14:20 UTC
        var here = Calendar(identifier: .gregorian)
        here.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        var there = Calendar(identifier: .gregorian)
        there.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let written = DayText.fileDate(at, calendar: here)
        XCTAssertEqual(written, "2026-11-30T11:20:00-03:00")
        XCTAssertEqual(DayText.date(fromFile: written, calendar: here), at)
        XCTAssertEqual(DayText.date(fromFile: written, calendar: there), at, "the same instant in another zone")
        XCTAssertEqual(DayText.date(fromFile: "2026-11-30T14:20:00Z", calendar: there), at)

        let midnight = try XCTUnwrap(here.date(from: DateComponents(year: 2026, month: 11, day: 30)))
        XCTAssertEqual(DayText.fileDate(midnight, calendar: here), "2026-11-30")
        XCTAssertEqual(DayText.date(fromFile: "2026-11-30", calendar: here), midnight, "a day alone still loads")
        XCTAssertNil(DayText.date(fromFile: "soon", calendar: here))
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func bump() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
