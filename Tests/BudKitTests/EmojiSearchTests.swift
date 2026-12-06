import XCTest
@testable import BudKit

final class EmojiSearchTests: XCTestCase {
    func testTheTableHoldsAFewHundredDistinctEmojiInKnownGroups() {
        let entries = EmojiTable.entries
        XCTAssertGreaterThan(entries.count, 200)
        XCTAssertLessThan(entries.count, 600)
        XCTAssertEqual(Set(entries.map(\.emoji)).count, entries.count, "Each emoji once")
        for entry in entries {
            XCTAssertTrue(BudEmoji.isOne(entry.emoji), "\(entry.name) is one emoji")
            XCTAssertFalse(entry.name.isEmpty)
            XCTAssertTrue(EmojiTable.groups.contains(entry.group))
        }
        XCTAssertEqual(Set(entries.map(\.group)), Set(EmojiTable.groups), "Every group has emoji")
    }

    func testSearchFindsByName() {
        XCTAssertEqual(EmojiTable.search("rocket").first?.emoji, "🚀")
        XCTAssertTrue(EmojiTable.search("house").map(\.emoji).contains("🏠"))
    }

    func testSearchFindsByKeyword() {
        XCTAssertTrue(EmojiTable.search("startup").map(\.emoji).contains("🚀"))
        XCTAssertTrue(EmojiTable.search("taxes").map(\.emoji).contains("🧾"))
        XCTAssertTrue(EmojiTable.search("HOME").map(\.emoji).contains("🏠"), "Case does not matter")
    }

    func testEveryWordMustMatchAndNamesThatStartWithTheQueryComeFirst() {
        XCTAssertTrue(EmojiTable.search("blue heart").map(\.emoji) == ["💙"])
        XCTAssertEqual(EmojiTable.search("blue\theart").map(\.emoji), ["💙"], "Any white space splits words")
        let found = EmojiTable.search("book")
        XCTAssertTrue(found.first?.name.hasPrefix("book") ?? false)
        XCTAssertTrue(EmojiTable.search("   ").isEmpty)
        XCTAssertTrue(EmojiTable.search("zzzzqqq").isEmpty)
    }

    func testReturnPicksTheFirstMatchOrTheEmojiTyped() {
        XCTAssertEqual(EmojiTable.pick(for: "rocket"), "🚀")
        XCTAssertEqual(EmojiTable.pick(for: "🦕"), "🦕", "One emoji pasted is taken as it is")
        XCTAssertNil(EmojiTable.pick(for: "zzzzqqq"))
        XCTAssertNil(EmojiTable.pick(for: ""))
        XCTAssertEqual(EmojiTable.pick(for: "🦕\n"), "🦕", "A pasted line end is ignored")
        XCTAssertEqual(EmojiTable.pick(for: "\trocket\n"), "🚀")
    }

    func testTheGroupsHoldEveryEntryOnceAndRecentOnesOutsideTheTableKeepTheirEmoji() {
        XCTAssertEqual(EmojiTable.byGroup.map(\.group), EmojiTable.groups)
        XCTAssertEqual(EmojiTable.byGroup.flatMap(\.entries), EmojiTable.entries)
        XCTAssertEqual(EmojiTable.entry("🚀").name, "rocket")
        XCTAssertEqual(EmojiTable.entry("🦕").name, "🦕")
    }

    func testRecentKeepsTheLastTwelveNewestFirstAndEachOnce() throws {
        let recent = RecentEmoji(defaults: try freshDefaults())
        XCTAssertEqual(recent.list, [])
        let picks = EmojiTable.entries.prefix(14).map(\.emoji)
        for emoji in picks { recent.note(emoji) }
        XCTAssertEqual(recent.list, Array(picks.reversed().prefix(12)))
        recent.note(picks[5])
        XCTAssertEqual(recent.list.first, picks[5])
        XCTAssertEqual(recent.list.count, 12)
        XCTAssertEqual(recent.list.filter { $0 == picks[5] }.count, 1)
    }

    func testRecentIgnoresWhatIsNotOneEmoji() throws {
        let recent = RecentEmoji(defaults: try freshDefaults())
        recent.note("🌱")
        recent.note("two words")
        XCTAssertEqual(recent.list, ["🌱"])
        XCTAssertEqual(RecentEmoji.noting("🌿", in: ["🌱", "🌿"]), ["🌿", "🌱"])
    }
}
