#if canImport(SwiftUI)
import Foundation

/// Today's page in the store: its list and Left from, read from the tree, and its journal, read
/// from the vault and written beside the buds.
extension BudStore {
    static let pullFromShownKey = "pullFromShown"

    /// Midnight today: the `when` a to-do planned for today carries.
    public var today: Date { DayPlan.today(now, calendar: calendar) }

    /// Today's list and Left from as the tree has them now.
    public var todayPage: DayPlan { DayPlan(tree, now: now, calendar: calendar) }

    /// A to-do typed on today's page: in the Inbox, with no area, its `when` today.
    @discardableResult
    public func addToday(_ text: String) -> Bud? {
        guard let bud = add(text, todo: true, under: inboxID) else { return nil }
        setWhen(bud.id, today)
        return tree.bud(bud.id)
    }

    /// Left from's Today: the to-do's `when` becomes today. File is `move`, Drop is `trash`.
    public func planToday(_ id: UUID) { setWhen(id, today) }

    /// Reads today's journal from the vault, once the writes queued before it have landed.
    public func reloadJournal() async {
        let moment = now
        writeBeside({ [self] vault in journal = try await vault.journal(moment) }, failed: {})
        await settle()
    }

    /// Writes a line into today's journal with the time it is now. It shows at once; the vault's
    /// copy replaces it when the write lands. Blank text writes nothing.
    public func addJournalLine(_ text: String) {
        guard let clean = JournalLine.clean(text) else { return }
        let moment = now
        journal.append(JournalLine(time: JournalLine.time(moment, in: calendar.timeZone), text: clean))
        writeBeside({ [self] vault in
            _ = try await vault.addJournalLine(clean, at: moment)
            journal = try await vault.journal(moment)
        }, failed: {})
    }

    /// Makes a journal line a to-do on today's page and takes the line out of the journal.
    @discardableResult
    public func makeTodo(from line: JournalLine) -> Bud? {
        guard let bud = addToday(line.text) else { return nil }
        if let index = journal.firstIndex(of: line) { journal.remove(at: index) }
        let moment = now
        writeBeside({ [self] vault in
            try await vault.removeJournalLine(line, on: moment)
            journal = try await vault.journal(moment)
        }, failed: {})
        return bud
    }
}
#endif
