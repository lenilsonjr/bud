import XCTest
@testable import BudKit

/// What a refused write says, and the memory vault's ways of refusing one and of moving a bud
/// under the store.
final class WriteRefusalTests: XCTestCase {
    func testTheToastNamesTheActionAndTheReasonInOneSentence() {
        XCTAssertEqual(
            WriteRefusal.message("trash Test", VaultError.refused("A file with that name is already in the trash.")),
            "Couldn't trash Test: a file with that name is already in the trash."
        )
        XCTAssertEqual(
            WriteRefusal.message("move Test", VaultError.notFound("Inbox/Test.md")),
            "Couldn't move Test: it is no longer where Bud last saw it."
        )
        XCTAssertEqual(WriteRefusal.message("save Test", VaultError.refused("IO error")), "Couldn't save Test: IO error.")
        struct Odd: Error {}
        XCTAssertEqual(WriteRefusal.message("pin Test", Odd()), "Couldn't pin Test: the vault refused it.")
    }

    func testTheVaultOnDiskSaysItsRefusalsWithoutTheirKindOrAWholePath() {
        XCTAssertEqual(WriteRefusal.plain("not a folder: /Volumes/Notes/Gardening/Inbox"), "Inbox is not a folder")
        XCTAssertEqual(WriteRefusal.plain("not a folder: /Volumes/Notes/Inbox/"), "Inbox is not a folder")
        XCTAssertEqual(WriteRefusal.plain("not a folder: "), "it is not a folder")
        XCTAssertEqual(WriteRefusal.plain("not allowed: holds a repository: Projects/Site.md"), "holds a repository: Projects/Site.md")
        XCTAssertEqual(WriteRefusal.plain("peer: the link failed: timed out"), "timed out")
        XCTAssertEqual(WriteRefusal.plain("io: Permission denied (os error 13)"), "Permission denied (os error 13)")
        XCTAssertEqual(WriteRefusal.plain("watch: too many files"), "too many files")
        XCTAssertEqual(WriteRefusal.plain("Something else"), "Something else")
    }

    func testTheFirstLetterLowersUnlessTheWordIsInCapitals() {
        XCTAssertEqual("Every weekday".loweringFirst, "every weekday")
        XCTAssertEqual("IO error".loweringFirst, "IO error")
        XCTAssertEqual("A".loweringFirst, "a")
        XCTAssertEqual("".loweringFirst, "")
        XCTAssertEqual("already there".loweringFirst, "already there")
    }

    func testOnlyAMissingPathAsksForTheBudToBeLookedForAgain() {
        XCTAssertTrue(WriteRefusal.unknownPath(VaultError.notFound("Inbox/Test.md")))
        XCTAssertFalse(WriteRefusal.unknownPath(VaultError.refused("Already there: Test")))
        struct Odd: Error {}
        XCTAssertFalse(WriteRefusal.unknownPath(Odd()))
    }

    func testTheBookSaysWhichPathsItHasSeen() {
        var book = PathBook()
        let id = UUID()
        book.learn(id, at: "Inbox/Test.md")
        XCTAssertTrue(book.knows("Inbox/Test.md"))
        XCTAssertFalse(book.knows("Inbox/Test 2.md"))
        book.move(from: "Inbox/Test.md", to: ".trash/Inbox/Test.md")
        XCTAssertFalse(book.knows("Inbox/Test.md"))
        XCTAssertTrue(book.knows(".trash/Inbox/Test.md"))
    }

    func testARefusedTrashRefusesOnceAndTheNextOneHolds() async throws {
        let vault = MemoryVault(tree: Tree.seedAsMade())
        let seed = await vault.tree
        let thread = try XCTUnwrap(seed.children(of: rootID).first)
        await vault.refuseNextTrash(.refused("No room"))
        do {
            _ = try await vault.trash(thread.path)
            XCTFail("the first trash is refused")
        } catch {
            XCTAssertEqual(error as? VaultError, .refused("No room"))
        }
        let kept = try await vault.snapshot().first { $0.path == thread.path }
        XCTAssertEqual(kept?.place, .everything)
        _ = try await vault.trash(thread.path)
        let trashed = try await vault.snapshot().first { $0.path == thread.path }
        XCTAssertEqual(trashed?.place, .trash)
    }

    func testARefusedMoveRefusesOnce() async throws {
        let vault = MemoryVault(tree: Tree.seedAsMade())
        let seed = await vault.tree
        let thread = try XCTUnwrap(seed.children(of: rootID).first)
        await vault.refuseNextMove(.refused("Not there"))
        do {
            _ = try await vault.move(thread.path, to: inboxID.uuidString)
            XCTFail("the first move is refused")
        } catch {
            XCTAssertEqual(error as? VaultError, .refused("Not there"))
        }
        _ = try await vault.move(thread.path, to: inboxID.uuidString)
        let moved = try await vault.snapshot().first { $0.path == thread.path }
        XCTAssertEqual(moved?.place, .inbox)
    }

    func testABudMovedUnderTheStoreAnswersToItsNewPathOnly() async throws {
        let vault = MemoryVault(tree: Tree.seedAsMade())
        let seed = await vault.tree
        let thread = try XCTUnwrap(seed.children(of: rootID).first)
        let child = try XCTUnwrap(seed.children(of: thread.id).first)
        await vault.repath(thread.id, to: "Threads/Launch.md")
        let records = try await vault.snapshot()
        XCTAssertNil(records.first { $0.path == thread.path })
        XCTAssertEqual(records.first { $0.path == "Threads/Launch.md" }?.title, thread.text)
        XCTAssertEqual(records.first { $0.path == child.path }?.parent, "Threads/Launch.md")
        do {
            _ = try await vault.trash(thread.path)
            XCTFail("its id no longer names it")
        } catch {
            XCTAssertEqual(error as? VaultError, .notFound(thread.path))
        }
        let trashed = try await vault.trash("Threads/Launch.md")
        XCTAssertEqual(trashed, "Threads/Launch.md")
        let restored = try await vault.restore("Threads/Launch.md")
        XCTAssertEqual(restored, "Threads/Launch.md")
        let changed = try await vault.changesSince(0) ?? []
        XCTAssertTrue(changed.contains("Threads/Launch.md"))
    }
}
