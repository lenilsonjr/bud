import XCTest
@testable import BudKit

final class TodoCardTests: XCTestCase {
    private let launch = Bud(text: "🚀 Launch the newsletter", order: 0)
    private let roadmap = Bud(text: "Q4 roadmap", order: 1)
    private lazy var issue = Bud(text: "Ship the first issue", state: .open, parent: launch.id, order: 0, tags: ["writing"])
    private lazy var pick = Bud(text: "Pick a name", state: .done, parent: issue.id, order: 0)
    private lazy var sender = Bud(text: "Set up the sender", state: .open, parent: issue.id, order: 1)
    private lazy var dns = Bud(text: "Check the records", state: .open, parent: sender.id, order: 0)
    private lazy var review = Bud(text: "Review the onboarding flow", state: .open, parent: roadmap.id, order: 0)
    private let friday = Bud(text: "Friday focus", state: .open, order: 2, body: "The block for the week.\n- [[Review the onboarding flow]]\nSee https://example.org/plan")

    private func tree() -> Tree {
        Tree(buds: [launch, roadmap, issue, pick, sender, dns, review, friday])
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private var now: Date { utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 9))! }

    func testTheRowDrawsOnlyWhatIsSet() {
        let tree = tree()
        let plain = TodoRowParts(review, in: TodoLookup(tree), mixesAreas: false, now: now, calendar: utc)
        XCTAssertFalse(plain.hasNote)
        XCTAssertNil(plain.count)
        XCTAssertNil(plain.host)
        XCTAssertEqual(plain.tags, [])
        XCTAssertNil(plain.shownArea, "a list of one area draws no area")
        XCTAssertEqual(plain.area?.name, "Q4 roadmap", "but the card still has it")
        XCTAssertNil(plain.time)
        XCTAssertNil(plain.deadline)

        let full = TodoRowParts(friday, in: TodoLookup(tree), mixesAreas: true, now: now, calendar: utc)
        XCTAssertTrue(full.hasNote)
        XCTAssertEqual(full.count, "0/1", "a linked to-do counts inside")
        XCTAssertEqual(full.host, "example.org")

        let mixed = TodoRowParts(issue, in: TodoLookup(tree), mixesAreas: true, now: now, calendar: utc)
        XCTAssertEqual(mixed.count, "1/2")
        XCTAssertEqual(mixed.shownArea?.emoji, "🚀")
        XCTAssertEqual(mixed.area?.name, "Launch the newsletter")
        XCTAssertEqual(mixed.tags, ["writing"])
    }

    func testTheCountUnfoldsOneLevelOnly() {
        let lookup = TodoLookup(tree())
        let top = { (id: UUID) in TodoLine.id(id, under: nil) }
        XCTAssertEqual(TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: []).map(\.bud.id), [issue.id, friday.id])
        let unfolded: Set = [top(issue.id), TodoLine.id(sender.id, under: issue.id), top(friday.id)]
        let lines = TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: unfolded)
        XCTAssertEqual(lines.map(\.bud.id), [issue.id, pick.id, sender.id, friday.id, review.id])
        XCTAssertEqual(lines.map(\.depth), [0, 1, 1, 0, 1])
        XCTAssertEqual(lines[2].unfolded, false, "one level down stays folded")
        XCTAssertEqual(TodoRowParts(sender, in: lookup, mixesAreas: false, now: now).count, "0/1", "and still shows its count")
        XCTAssertEqual(Set(lines.map(\.id)).count, lines.count)
        let open = TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: unfolded, open: top(issue.id))
        XCTAssertEqual(open.map(\.bud.id), [issue.id, friday.id, review.id], "the open card shows its own to-dos inside")
    }

    func testOneCardIsOpenAtATimeByLine() {
        let lookup = TodoLookup(tree())
        let lines = TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: [TodoLine.id(friday.id, under: nil)])
        let focus = TodoFocus()
        focus.toggleOpen(lines[0])
        XCTAssertEqual(focus.open, lines[0].id)
        focus.toggleOpen(lines[1])
        XCTAssertEqual(focus.open, lines[1].id)
        XCTAssertEqual(focus.card, friday.id)
        focus.goInside(review.id)
        XCTAssertEqual(focus.card, review.id, "a title in the card goes inside in its place")
        focus.toggleOpen(lines[1])
        XCTAssertNil(focus.open)
        XCTAssertNil(focus.card)
        focus.toggleFold(lines[0].id)
        XCTAssertEqual(focus.unfolded, [lines[0].id])
        focus.toggleFold(lines[0].id)
        XCTAssertEqual(focus.unfolded, [])
    }

    func testRenameOpensTheCardWithItsTitleAskedForAndKeepsItOpen() {
        let lookup = TodoLookup(tree())
        let lines = TodoLine.lines([issue.id, friday.id], in: lookup, unfolded: [])
        let focus = TodoFocus()
        focus.toggleOpen(lines[0])
        focus.rename(lines[1])
        XCTAssertEqual(focus.open, lines[1].id, "the card open before closes")
        XCTAssertEqual(focus.card, friday.id)
        XCTAssertEqual(focus.selected, lines[1].id)
        XCTAssertEqual(focus.renaming, friday.id)
        focus.renaming = nil
        focus.rename(lines[1])
        XCTAssertEqual(focus.open, lines[1].id, "Rename on the open card leaves it open")
        focus.goInside(review.id)
        focus.rename(lines[1])
        XCTAssertEqual(focus.card, friday.id, "and shows the line's own to-do again")
        focus.close()
        XCTAssertNil(focus.renaming, "closing drops the ask")
    }

    func testTheNoteKeepsEveryLineThatIsNotATodoInside() {
        var tree = tree()
        tree.setBody(friday.id, "Warm.\n- [[Review the onboarding flow]]\n- [[Q4 roadmap]]\n- [[Nowhere]]\n- [[Friday focus]]\n```\n- [[Pick a name]]\n```")
        XCTAssertEqual(TodoLookup(tree).note(of: friday.id), "Warm.\n- [[Q4 roadmap]]\n- [[Nowhere]]\n- [[Friday focus]]\n```\n- [[Pick a name]]\n```")
        tree.setBody(friday.id, "- [[Review the onboarding flow]]\n")
        XCTAssertNil(TodoLookup(tree).note(of: friday.id))
    }

    func testTheCardsRowOfIcons() {
        var tree = tree()
        tree.setWhen(friday.id, utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14))!)
        tree.setLength(friday.id, 60)
        tree.setDue(friday.id, utc.date(from: DateComponents(year: 2026, month: 12, day: 5))!)
        let lookup = TodoLookup(tree)
        let bud = tree.bud(friday.id)!
        let row = TodoRowParts(bud, in: lookup, mixesAreas: false, now: now, calendar: utc)
        let parts = TodoCardPart.parts(for: bud, row: row, now: now, calendar: utc)
        XCTAssertEqual(parts.map(\.kind), [.when, .deadline, .tags, .area, .link, .repeats])
        XCTAssertEqual(parts.map(\.value), ["Today, 14:00, 1h", "Sat 5 Dec", nil, nil, "example.org", nil],
                       "A to-do at the top is a loose project, in no area")
        let bareRow = TodoRowParts(review, in: lookup, mixesAreas: false, now: now, calendar: utc)
        XCTAssertEqual(TodoCardPart.parts(for: review, row: bareRow, now: now, calendar: utc).map(\.value), [nil, nil, nil, "Q4 roadmap", nil, nil])
    }

    func testTheRepeatShowsItsValueWithNoLabel() {
        let lookup = TodoLookup(tree())
        let row = TodoRowParts(review, in: lookup, mixesAreas: false, now: now, calendar: utc)
        let value = { (rule: Trigger.Rule?) in
            TodoCardPart.parts(for: self.review, row: row, now: self.now, calendar: self.utc, repeats: rule).last?.value
        }
        XCTAssertNil(value(nil), "a to-do that does not repeat shows the icon alone")
        XCTAssertEqual(value(.init(every: .month, day: 15)), "Every month on the 15th")
        XCTAssertEqual(value(.init(every: .week, weekday: 2)), "Every Monday")
        XCTAssertEqual(value(.init(every: .day, hour: 7)), "Every day")
        XCTAssertEqual(TodoCardPart.parts(for: review, row: row, now: now, calendar: utc, repeats: .init(every: .day)).last?.kind, .repeats)
    }

    func testTheRepeatIndexReadsTheTodoAndItsCopiesButNotAPausedOneOrALibraryCopy() {
        var running = Trigger(name: "Review", template: "Review", into: nil, intoName: "Everything", rule: .init(every: .day))
        running.todo = friday.id.uuidString
        var paused = Trigger(name: "Friday", template: "Friday", into: nil, intoName: "Everything", rule: .init(every: .week), enabled: false)
        paused.todo = review.id.uuidString
        let library = Trigger(name: "Weekly", template: "Review", into: nil, intoName: "Everything", rule: .init(every: .month))
        let index = RepeatIndex([running, paused, library])
        XCTAssertEqual(index.rule(of: friday), .init(every: .day))
        XCTAssertNil(index.rule(of: review), "a paused repeat shows none")
        var copy = Bud(text: "Review", state: .open, order: 3)
        copy.from = running.stampKey(at: now)
        XCTAssertEqual(index.rule(of: copy), .init(every: .day))
        XCTAssertTrue(running.repeats(copy))
        copy.from = Tree.stampKey("Review", at: now)
        XCTAssertNil(index.rule(of: copy), "a Library copy of the same name is not the repeat's")
        XCTAssertFalse(running.repeats(copy))
        XCTAssertEqual(index.todos, [friday.id])

        let projects = tree().projects(on: now, calendar: utc, repeating: index.todos)
        XCTAssertEqual(projects.map(\.project.id).last, friday.id, "the to-do a repeat was set on lists with the repeating ones")
        XCTAssertEqual(projects.last?.repeats, true)
        var dated = tree()
        dated.setWhen(friday.id, now.addingTimeInterval(86_400))
        let entry = CalendarEntry.all(in: dated, calendar: utc, repeating: index.todos).first { $0.id == friday.id }
        XCTAssertEqual(entry?.isRoutine, true)
    }

    func testTheRepeatPickerStartsFromTheTodosDayAndStepsAQuarter() {
        let afternoon = utc.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 14, minute: 30))!
        let draft = TodoRepeat.draft(when: afternoon, now: now, calendar: utc)
        XCTAssertEqual(draft, Trigger.Rule(every: .week, hour: 14, minute: 30, weekday: 3, day: 15), "a Tuesday at 14:30")
        let bare = TodoRepeat.draft(when: nil, now: now, calendar: utc)
        XCTAssertEqual(TodoRepeat.time(bare), "09:00", "no time of its own starts at nine")
        XCTAssertEqual(bare.weekday, 2, "on today's weekday")
        XCTAssertEqual(TodoRepeat.time(TodoRepeat.moved(draft, by: 2)), "15:00")
        XCTAssertEqual(TodoRepeat.time(TodoRepeat.moved(bare, by: -100)), "00:00")
        XCTAssertEqual(TodoRepeat.time(TodoRepeat.moved(bare, by: 100)), "23:45")
    }

    func testWhatEachWhenChoiceWrites() {
        let afternoon = utc.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14, minute: 30))!
        let midnight = { (day: Int) in self.utc.date(from: DateComponents(year: 2026, month: day < 30 ? 12 : 11, day: day))! }
        XCTAssertEqual(TodoWhen.today.write(now: now, calendar: utc), .init(when: midnight(30), length: nil))
        XCTAssertEqual(TodoWhen.tomorrow.write(now: now, calendar: utc), .init(when: midnight(1), length: nil))
        XCTAssertEqual(TodoWhen.day(afternoon).write(now: now, calendar: utc), .init(when: midnight(3), length: nil), "a day drops the time")
        XCTAssertEqual(TodoWhen.time(afternoon, minutes: 90).write(now: now, calendar: utc), .init(when: afternoon, length: 90))
        XCTAssertEqual(TodoWhen.time(afternoon, minutes: 0).write(now: now, calendar: utc), .init(when: afternoon, length: nil))
        XCTAssertEqual(TodoWhen.none.write(now: now, calendar: utc), .init(when: nil, length: nil))
    }

    func testTheTimeDraftStepsAQuarterAndPicksADay() {
        var fresh = TodoTimeDraft(when: nil, length: nil, now: now, calendar: utc)
        XCTAssertEqual(fresh.text, "10:00", "the next whole hour, with no length")
        fresh.moveStart(by: 2)
        fresh.moveLength(by: 4)
        XCTAssertEqual(fresh.text, "10:30, 1h")
        fresh.moveLength(by: -5)
        XCTAssertEqual(fresh.length, 0, "a length stops at none")
        let timed = utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 14))!
        XCTAssertEqual(TodoTimeDraft(when: timed, length: nil, now: now, calendar: utc).text, "14:00", "no length made up for a timed to-do")
        var own = TodoTimeDraft(when: timed, length: 45, now: now, calendar: utc)
        XCTAssertEqual(own.text, "14:00, 45m")
        own.moveLength(by: 1)
        let friday = utc.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 8))!
        XCTAssertEqual(own.choice(on: friday, calendar: utc), .time(utc.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 14))!, minutes: 60))
        XCTAssertEqual(TodoTimeDraft(start: 24 * 60, length: 0).text, "23:45")
        var early = TodoTimeDraft(start: 30, length: 0)
        early.moveStart(by: -4)
        XCTAssertEqual(early.text, "00:15", "midnight would read back as a day alone")
    }

    func testTheTagPickerTicksFiltersAndCreates() {
        let counts = [TagCount(tag: "deep-work", buds: 22), TagCount(tag: "admin", buds: 14), TagCount(tag: "writing", buds: 9), TagCount(tag: "errand", buds: 6)]
        let all = TodoTagLine.lines(for: "", in: counts, carried: ["writing", "admin"])
        XCTAssertEqual(all, [
            .tag(TagCount(tag: "admin", buds: 14), carried: true), .tag(TagCount(tag: "writing", buds: 9), carried: true),
            .tag(TagCount(tag: "deep-work", buds: 22), carried: false), .tag(TagCount(tag: "errand", buds: 6), carried: false),
        ], "the ones it carries first, then the rest by count")
        XCTAssertEqual(TodoTagLine.lines(for: "ad", in: counts, carried: ["writing"]), [.tag(TagCount(tag: "admin", buds: 14), carried: false), .create("ad")])
        XCTAssertEqual(TodoTagLine.lines(for: "#Admin", in: counts, carried: []), [.tag(TagCount(tag: "admin", buds: 14), carried: false)], "no create for a tag in use")
        XCTAssertEqual(TodoTagLine.lines(for: "r", in: counts, carried: []).count, 4, "r: deep-work, writing, errand, and a new r")
        XCTAssertEqual(TodoTagLine.lines(for: "two words", in: counts, carried: []), [], "not a tag")
        XCTAssertNil(TodoTagLine.submitted("  ", in: counts), "Return with nothing typed takes nothing")
        XCTAssertEqual(TodoTagLine.submitted("ad", in: counts), "ad", "the typed tag, not the first line")
        XCTAssertEqual(TodoTagLine.submitted("#ADMIN", in: counts), "admin")
        XCTAssertEqual(BudTags.removing(body: "Call the bank #admin today.\n#admin first\n#admin/later", tag: "Admin"), "Call the bank today.\nfirst\n#admin/later")
        XCTAssertNil(BudTags.removing(body: "No tags.", tag: "admin"))
    }

    func testTheLinkIsTheBodysFirstAddress() {
        XCTAssertEqual(TodoLink.url(from: " example.org/plan "), URL(string: "https://example.org/plan"))
        XCTAssertEqual(TodoLink.url(from: "http://example.org"), URL(string: "http://example.org"))
        XCTAssertNil(TodoLink.url(from: "not a link"))
        XCTAssertNil(TodoLink.url(from: ""))
        XCTAssertNil(TodoLink.url(from: "ftp://example.org"))
        XCTAssertEqual(TodoLink.url(from: "https://en.wikipedia.org/wiki/Mercury_(planet)."), URL(string: "https://en.wikipedia.org/wiki/Mercury_(planet)"))
        XCTAssertEqual(TodoText.firstURL(in: "(see https://en.wikipedia.org/wiki/Mercury_(planet))"), URL(string: "https://en.wikipedia.org/wiki/Mercury_(planet)"))
        XCTAssertEqual(TodoText.firstURL(in: "(see https://example.org/plan)"), URL(string: "https://example.org/plan"))
        let url = URL(string: "https://example.net/issue/7")!
        XCTAssertEqual(TodoLink.body("", setting: url), "https://example.net/issue/7")
        XCTAssertEqual(TodoLink.body("Check the drafts.", setting: url), "Check the drafts.\nhttps://example.net/issue/7")
        XCTAssertEqual(TodoLink.body("See https://example.org/plan, then write.", setting: url), "See https://example.net/issue/7, then write.")
        XCTAssertEqual(TodoLink.body("See https://example.org/plan, then write.", setting: nil), "See then write.")
        XCTAssertEqual(TodoLink.body("Check the drafts.\nhttps://example.org/plan.", setting: nil), "Check the drafts.", "no stray full stop")
        XCTAssertEqual(TodoLink.body("https://example.org/plan\nCheck the drafts.", setting: nil), "Check the drafts.")
        XCTAssertEqual(TodoLink.body("No link here.", setting: nil), "No link here.")
        var tree = tree()
        tree.setBody(review.id, TodoLink.body("", setting: url))
        XCTAssertEqual(TodoRowParts(tree.bud(review.id)!, in: TodoLookup(tree), mixesAreas: false, now: now).host, "example.net", "the row shows the link set")
    }
}

#if canImport(SwiftUI)
@MainActor
final class TodoCardStoreTests: XCTestCase {
    func testCheckingALinkedTodoChecksItsTarget() throws {
        let store = BudStore.asMade()
        let holder = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.state == .open })
        let target = try XCTUnwrap(store.tree.walk(under: rootID).first {
            $0.state == .open && $0.id != holder.id && !store.tree.ancestors(of: $0.id).contains(holder.id)
                && !store.tree.ancestors(of: holder.id).contains($0.id)
        })
        var linked = store.tree
        XCTAssertTrue(linked.linkTodo(holder.id, to: target.id))
        store.setBody(holder.id, try XCTUnwrap(linked.bud(holder.id)?.body))
        let line = try XCTUnwrap(TodoLine.lines([holder.id], in: TodoLookup(store.tree), unfolded: [TodoLine.id(holder.id, under: nil)]).first { $0.bud.id == target.id })
        store.toggle(line.bud.id)
        XCTAssertEqual(store.tree.bud(target.id)?.state, .done)
        XCTAssertEqual(store.tree.bud(holder.id)?.state, .open)
    }
    func testTheCardsPickersWriteTheTodosFile() async throws {
        let vault = MemoryVault(tree: Tree.seedAsMade())
        let store = BudStore(vault: vault)
        await store.reload()
        let todo = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" })
        let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" }.map(AreaRow.init))
        let calendar = Calendar.current
        let at = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: store.now)!
        store.setWhen(todo.id, choosing: .time(at, minutes: 60))
        let deadline = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 5, to: store.now)!)
        store.setDue(todo.id, deadline)
        store.toggleTag(todo.id, "admin")
        store.toggleTag(todo.id, "writing")
        store.toggleTag(todo.id, "writing")
        store.setLink(todo.id, URL(string: "https://example.org/names"))
        XCTAssertTrue(store.move(todo.id, under: roadmap.id))
        await store.settle()
        let recordRecords = try await vault.snapshot()
        let record = try XCTUnwrap(recordRecords.first { $0.path == todo.id.uuidString })
        XCTAssertEqual(record.when, at)
        XCTAssertEqual(record.length, 60)
        XCTAssertEqual(record.due, deadline)
        XCTAssertEqual(record.tags, ["admin"])
        XCTAssertEqual(TodoText.firstURL(in: record.body), URL(string: "https://example.org/names"))
        XCTAssertEqual(record.parent, roadmap.id.uuidString)

        store.setWhen(todo.id, choosing: .time(at, minutes: 100_000))
        XCTAssertEqual(store.tree.bud(todo.id)?.when, at, "a length out of range writes neither")
        store.setWhen(todo.id, choosing: .none)
        store.setLink(todo.id, nil)
        await store.settle()
        let clearedRecords = try await vault.snapshot()
        let cleared = try XCTUnwrap(clearedRecords.first { $0.path == todo.id.uuidString })
        XCTAssertNil(cleared.when)
        XCTAssertNil(cleared.length)
        XCTAssertNil(TodoText.firstURL(in: cleared.body))
        store.toasts.undo()
        try await Task.sleep(for: .milliseconds(100))
        await store.settle()
        let backRecords = try await vault.snapshot()
        let back = try XCTUnwrap(backRecords.first { $0.path == todo.id.uuidString })
        XCTAssertEqual(back.when, at, "one undo puts the time back")
        XCTAssertEqual(back.length, 60, "and the length with it")
    }

    func testUntickingABodyTagTakesItOutOfTheText() async throws {
        let vault = MemoryVault(tree: Tree.seedAsMade())
        let store = BudStore(vault: vault)
        await store.reload()
        let todo = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" })
        store.setBody(todo.id, "Ask the readers #poll first.")
        store.toggleTag(todo.id, "poll")
        await store.settle()
        let recordRecords = try await vault.snapshot()
        let record = try XCTUnwrap(recordRecords.first { $0.path == todo.id.uuidString })
        XCTAssertEqual(record.body, "Ask the readers first.")
        XCTAssertFalse(store.tree.bud(todo.id)!.carries("poll"))
    }
}
#endif
