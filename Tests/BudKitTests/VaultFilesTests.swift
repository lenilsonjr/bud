import XCTest
@testable import BudKit

/// A listing's files renamed, moved and trashed on disk, from their menu.
final class VaultFilesTests: XCTestCase {
    private var root: URL!
    private let files = FileManager.default

    override func setUpWithError() throws {
        root = files.temporaryDirectory.appendingPathComponent("vault-files-\(UUID().uuidString)")
        try files.createDirectory(at: root.appendingPathComponent("Newsletter/Issues"), withIntermediateDirectories: true)
        try Data("masthead".utf8).write(to: root.appendingPathComponent("Newsletter/Masthead.pdf"))
        try Data("cover".utf8).write(to: root.appendingPathComponent("Newsletter/Cover.png"))
    }

    override func tearDownWithError() throws {
        try? files.removeItem(at: root)
    }

    private func exists(_ path: String) -> Bool {
        files.fileExists(atPath: root.appendingPathComponent(path).path)
    }

    func testANameTypedWithoutAnExtensionKeepsTheFilesOwn() {
        XCTAssertEqual(VaultFiles.renamed("Newsletter/Masthead.pdf", to: " Logo "), "Logo.pdf")
        XCTAssertEqual(VaultFiles.renamed("Newsletter/Masthead.pdf", to: "Logo.png"), "Logo.png")
        XCTAssertNil(VaultFiles.renamed("Newsletter/Masthead.pdf", to: "Masthead"), "the name it has")
        XCTAssertNil(VaultFiles.renamed("Newsletter/Masthead.pdf", to: "  "))
        XCTAssertNil(VaultFiles.renamed("Newsletter/Masthead.pdf", to: "Issues/Logo"), "a rename does not move")
        XCTAssertNil(VaultFiles.renamed("Newsletter/Masthead.pdf", to: ".hidden"))
    }

    func testADotInsideANameIsNoExtension() {
        XCTAssertEqual(VaultFiles.renamed("Newsletter/Masthead.pdf", to: "Issue 2.5"), "Issue 2.5.pdf")
        XCTAssertEqual(VaultFiles.renamed("Newsletter/Masthead.pdf", to: "Logo.PDF"), "Logo.PDF", "its own, in any case")
        XCTAssertEqual(VaultFiles.renamed("Newsletter/Notes", to: "v1.2"), "v1.2", "a file with no extension takes the name as typed")
        XCTAssertThrowsError(try VaultFiles.checked("Newsletter/Masthead.pdf", to: "Masthead.pdf")) { error in
            XCTAssertEqual(error as? VaultFiles.Failure, .sameName)
        }
        XCTAssertThrowsError(try VaultFiles.checked("Newsletter/Masthead.pdf", to: " ")) { error in
            XCTAssertEqual(error as? VaultFiles.Failure, .badName)
        }
    }

    func testARenameThatChangesOnlyTheCaseIsNoClash() throws {
        let new = try VaultFiles.rename("Newsletter/Masthead.pdf", to: "masthead", in: root)
        XCTAssertEqual(new, "Newsletter/masthead.pdf")
        XCTAssertTrue(exists("Newsletter/masthead.pdf"))
    }

    func testRenameAndPutBack() throws {
        let new = try VaultFiles.rename("Newsletter/Masthead.pdf", to: "Logo", in: root)
        XCTAssertEqual(new, "Newsletter/Logo.pdf")
        XCTAssertTrue(exists("Newsletter/Logo.pdf"))
        XCTAssertFalse(exists("Newsletter/Masthead.pdf"))
        try VaultFiles.move(new, to: "Newsletter/Masthead.pdf", in: root)
        XCTAssertTrue(exists("Newsletter/Masthead.pdf"), "Undo gives it its old name back")
    }

    func testARenameOntoATakenNameIsRefused() {
        XCTAssertThrowsError(try VaultFiles.rename("Newsletter/Masthead.pdf", to: "Cover.png", in: root)) { error in
            XCTAssertEqual(error as? VaultFiles.Failure, .taken("Newsletter/Cover.png"))
        }
        XCTAssertTrue(exists("Newsletter/Masthead.pdf"))
    }

    func testMoveIntoAFolderTakesTheNextFreeName() throws {
        try Data("old".utf8).write(to: root.appendingPathComponent("Newsletter/Issues/Cover.png"))
        let moved = try VaultFiles.move("Newsletter/Cover.png", into: root.appendingPathComponent("Newsletter/Issues"), in: root)
        XCTAssertEqual(moved, "Newsletter/Issues/Cover 2.png")
        XCTAssertNil(try VaultFiles.move("Newsletter/Issues/Cover 2.png", into: root.appendingPathComponent("Newsletter/Issues"), in: root),
                     "already there")
    }

    func testTrashGoesToTheVaultsTrashBesideTheBuds() throws {
        let trashed = try VaultFiles.trash("Newsletter/Masthead.pdf", in: root)
        XCTAssertEqual(trashed, ".trash/Newsletter/Masthead.pdf")
        XCTAssertTrue(exists(trashed))
        XCTAssertFalse(exists("Newsletter/Masthead.pdf"))
        try VaultFiles.move(trashed, to: "Newsletter/Masthead.pdf", in: root)
        XCTAssertTrue(exists("Newsletter/Masthead.pdf"), "Undo puts it back")
    }

    func testAMissingFileSaysSo() {
        XCTAssertThrowsError(try VaultFiles.trash("Newsletter/Gone.pdf", in: root)) { error in
            XCTAssertEqual(error as? VaultFiles.Failure, .missing("Newsletter/Gone.pdf"))
        }
    }
}
