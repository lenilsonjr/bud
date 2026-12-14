#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// A day: the date and the weekday with the arrows to the days around it, Left from when anything
/// is, the to-dos whose `when` is the day with a line to add one, the journal below, Pull from
/// when shown. The day's calendar is the rail beside the page, which follows the day shown;
/// while it is closed, Due soon sits under Left from. Today is the page as it opens; a past day
/// shows only what was done on it and its journal, read only; a future day takes to-dos for it
/// and its journal opens on the day. At a compact width, an iPhone, Pull from does not show
/// beside the list.
struct DayPage: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact
    @StateObject private var focus = TodoFocus()
    @State private var addLine = LinkLine()
    @State private var newLine = ""
    @State private var filing: Bud?
    /// Whether a bud hovers over the list, or over the page around it.
    @State private var overList = false
    @State private var overPage = false
    /// Whether the add line has the keyboard: ⌘N puts it there.
    @FocusState private var adding: Bool
    @Environment(\.keys) private var keys
    /// Whether the page itself has the keyboard, as on a past day, whose list takes none.
    @FocusState private var pageKeys: Bool
    /// Whether ⌘N asked for the add line, which may only just be coming in: the ask holds until
    /// the line has the keyboard.
    @State private var wantsAddLine = false

    var body: some View {
        let plan = store.shownPage
        HStack(spacing: 0) {
            MaybeScroll {
                VStack(alignment: .leading, spacing: 0) {
                    header(plan)
                    if !plan.leftFrom.isEmpty {
                        leftFrom(plan).padding(.bottom, 20)
                    }
                    let due = store.dueSoonStrip
                    if !due.isEmpty {
                        dueSoon(due).padding(.bottom, 20)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        // A past day is read only: its rows take no click and no key. The list comes
                        // in again when the day stops or starts being past, so it takes the keyboard
                        // back as it shows.
                        // Left from's lines share the ring, above the list's own.
                        TodoList(
                            store: store, focus: focus, ids: plan.list.map(\.id), mixesAreas: true, takesKeys: plan.kind != .past,
                            ringKeys: plan.kind != .past, sortedTop: true, leftFrom: plan.leftFrom.map(\.id),
                            onLeftFrom: leftFromKey)
                            .allowsHitTesting(plan.kind != .past)
                            .id(plan.kind == .past)
                        if let prompt = plan.addPrompt { addRow(prompt, plan: plan) }
                    }
                    .background { DropHighlight(on: overList || overPage, cornerRadius: Radius.md).padding(-8) }
                    .budDrop(onTarget: { overList = $0 && plan.kind == .today }) { plan.kind == .today && store.land($0, on: .today) }
                    Theme.line.frame(height: 1).padding(.vertical, 24)
                    journal(plan)
                }
                .padding(.horizontal, compact ? 20 : 48)
                .padding(.top, compact ? 20 : 40)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background { emptyRoom }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { emptyRoom }
            // The page around the list takes a bud too, and lights the list.
            .budDrop(onTarget: { overPage = $0 && plan.kind == .today }) { plan.kind == .today && store.land($0, on: .today) }
            if showsPullFrom && plan.kind != .past {
                PullFromColumn(store: store)
                    .frame(width: PullFromColumn.width)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .leading) { Theme.line.frame(width: 1) }
            }
        }
        // The first read as the page opens; at midnight `dayChanged()` reads the new day's.
        .task { await store.reloadJournal() }
        .task(id: store.shownDay) { await store.reloadShownJournal() }
        .sheet(item: $filing) { bud in MoveToPicker(store: store, filing: bud) }
        .onChange(of: store.lastCommand) { _, now in
            guard now?.command == .newTodo, now?.bud == nil else { return }
            // A past day takes no to-do: ⌘N goes back to today's line.
            if store.shownKind == .past {
                store.showToday()
                wantsAddLine = true
                return
            }
            // A ringed line in the list that has the keyboard: the new to-do goes right after it.
            let lines = shownLines
            let place = DayKeys.newPlace(
                ring: focus.selected, listHasKeys: focus.listHasKeys || focus.editing != nil, lines: lines.map(\.id))
            if case .after(let ring) = place, let line = lines.first(where: { $0.id == ring }) {
                TodoList.add(after: line, store: store, focus: focus)
            } else {
                wantsAddLine = true
            }
        }
        .onChange(of: adding) { _, now in if now { wantsAddLine = false } }
        // ← and → step the day and T comes back to today, from whichever part of the page has
        // the keyboard, never from a text field. A past day's list takes no keys, so the page
        // holds them there.
        .focusable()
        .focused($pageKeys)
        .focusEffectDisabled()
        // On a past day the page holds the keyboard; off it, the list, come in again, takes it back.
        .onChange(of: store.shownKind) { _, kind in pageKeys = kind == .past }
        .onDayKeys({ DayKeys.dayPageAction(for: $0, typing: Keys.typing, in: keys) }) { action in
            switch action {
            case .step(let offset): store.stepDay(by: offset)
            case .today: store.showToday()
            }
            return true
        }
    }

    /// The lines of the shown day's list as the list draws them, for ⌘N to find the ringed one.
    private var shownLines: [TodoLine] {
        let lookup = TodoLookup(store.tree, places: store.vaultPlaces)
        return TodoLine.lines(store.shownPage.list.map(\.id), in: lookup, unfolded: focus.unfolded, open: focus.open)
    }

    /// The page's empty room: a click there gives the list the keyboard back.
    private var emptyRoom: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { focus.askKeys() }
    }

    /// A key on a ringed Left from line: Today plans it for today and the ring follows it into
    /// the list, File opens Move to…, Drop trashes it.
    private func leftFromKey(_ action: DayKeys.LeftFromAction, _ id: UUID) {
        switch action {
        case .today:
            store.planToday(id)
            focus.selected = TodoLine.id(id, under: nil)
        case .file:
            filing = store.tree.bud(id)
        case .drop:
            store.trash(id)
        }
    }

    /// Pull from beside the list when asked for, at any width but a compact one.
    private var showsPullFrom: Bool { !compact && store.pullFromShown }

    /// Each journal line with a key that stays with it: its place in the day as written, its
    /// time and its text.
    static func keyed(_ lines: [JournalLine]) -> [(key: String, line: JournalLine)] {
        lines.enumerated().map { ("\($0.offset) \($0.element.time) \($0.element.text)", $0.element) }
    }

    /// The date in small capitals, the weekday large, and on the right Today on any other day,
    /// the arrows to the day before and after, and Pull from.
    private func header(_ plan: DayPlan) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.dateLine)
                    .textRole(.eyebrow)
                    .foregroundStyle(Theme.text3)
                Text(plan.weekday)
                    .textRole(.display)
                    .foregroundStyle(Theme.text)
            }
            Spacer(minLength: 16)
            if plan.kind != .today {
                Button("Today") { store.showToday() }
                    .buttonStyle(.budSecondary)
                    .help("Back to today")
            }
            dayArrows
            if !compact {
                Button { store.pullFromShown.toggle() } label: {
                    Label("Pull from", systemImage: "sidebar.right")
                }
                .buttonStyle(.budSecondary)
                .accessibilityAddTraits(store.pullFromShown ? .isSelected : [])
            }
        }
        .padding(.bottom, 28)
    }

    /// The day before and the day after, side by side in one bordered pair.
    private var dayArrows: some View {
        let shape = RoundedRectangle(cornerRadius: ButtonMetrics.cornerRadius, style: .continuous)
        return HStack(spacing: 0) {
            dayArrow("chevron.left", label: "Previous day") { store.stepDay(by: -1) }
            Theme.lineStrong.frame(width: 1)
            dayArrow("chevron.right", label: "Next day") { store.stepDay(by: 1) }
        }
        .fixedSize()
        .background(Theme.raised, in: shape)
        .overlay { shape.stroke(Theme.lineStrong, lineWidth: 1) }
        .clipShape(shape)
    }

    private func dayArrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .textRole(.label)
                .foregroundStyle(Theme.text2)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// Every open to-do left on an earlier day, each with Today, File and Drop.
    private func leftFrom(_ plan: DayPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(plan.leftFromTitle)
                .textRole(.cardTitle)
                .foregroundStyle(Theme.text2)
            ForEach(plan.leftFrom) { bud in
                HStack(spacing: 16) {
                    Text(bud.text)
                        .textRole(.body)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    leftFromAction("Today", ink: Theme.leaf) { store.planToday(bud.id) }
                    leftFromAction("File", ink: Theme.text3) { filing = bud }
                    leftFromAction("Drop", ink: Theme.text3) { store.trash(bud.id) }
                }
                .contentShape(Rectangle())
                .budDraggable(bud.id)
                .budMenu(bud.id, store: store, template: false)
                .selectionRing(focus.listHasKeys && focus.selected == DayKeys.leftFromID(bud.id))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    /// The open to-dos due within seven days, each with its area and deadline and Today. Not
    /// shown while the rail is open beside the page.
    private func dueSoon(_ buds: [Bud]) -> some View {
        let lookup = store.pullFromLookup
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "flag").foregroundStyle(Theme.rose)
                Text("Due soon").foregroundStyle(Theme.text2)
            }
            .textRole(.cardTitle)
            ForEach(buds) { bud in
                let parts = TodoRowParts(bud, in: lookup, mixesAreas: true, now: store.now, calendar: store.calendar)
                HStack(spacing: 12) {
                    Text(bud.text)
                        .textRole(.body)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if let area = parts.area {
                        Text(area.shown)
                            .textRole(.label)
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 12)
                    if let deadline = parts.deadline {
                        Label(deadline.text, systemImage: "flag")
                            .textRole(.label)
                            .foregroundStyle(deadline.tone == .plain ? Theme.text3 : Theme.rose)
                    }
                    leftFromAction("Today", ink: Theme.leaf) { store.planToday(bud.id) }
                        .disabled(bud.when.map { store.calendar.isDate($0, inSameDayAs: store.today) } ?? false)
                }
                .contentShape(Rectangle())
                .budDraggable(bud.id)
                .budMenu(bud.id, store: store, template: false)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("due-soon")
    }

    private func leftFromAction(_ title: String, ink: Color, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .textRole(.label)
            .foregroundStyle(ink)
    }

    /// The last line of the list: a to-do typed here lands in the Inbox with `when` the day
    /// shown. A future day says under it what Return does and where else a to-do comes from.
    private func addRow(_ prompt: String, plan: DayPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Theme.lineStrong, lineWidth: 1.5)
                    .frame(width: 18, height: 18)
                LinkLineField(line: $addLine, placeholder: prompt, focus: $adding, id: "day-add-line")
                    // Esc hands the keyboard back to the list.
                    #if os(macOS)
                    .onExitCommand(perform: leaveAddLine)
                    #else
                    .onKeyPress(.escape) {
                        leaveAddLine()
                        return .handled
                    }
                    #endif
                    .onSubmit {
                        submitAddLine()
                        // A link waiting for its title, or the next to-do: the line keeps the keyboard.
                        DispatchQueue.main.async { adding = true }
                    }
                    // ⌘N's ask, kept until the line, maybe just come in, has the keyboard.
                    .background { if wantsAddLine { Color.clear.takesKeyboard($adding) } }
            }
            if let hint = plan.addHint {
                Text(hint)
                    .textRole(.mono)
                    .foregroundStyle(Theme.text3)
            }
        }
        .padding(.vertical, 6)
    }

    private func leaveAddLine() {
        adding = false
        focus.askKeys()
    }

    /// Return on the add line: a pasted known link waits for its title, anything else plants on
    /// the shown day with the link it carries.
    private func submitAddLine() {
        guard addLine.hasText else { return }
        // The day is read as Return is pressed: today's page moves on at midnight. A past day
        // takes nothing, not even a link to wait.
        guard store.shownKind != .past else {
            store.toasts.show(Undoable(message: "Not added: that day has passed", systemImage: "exclamationmark.triangle"))
            return
        }
        guard let typed = addLine.take() else { return }
        if store.addOnShownDay(typed.title, link: typed.link) != nil { addLine.planted() }
    }

    /// The journal: today's lines with their times, then a line to write the next one at the time
    /// it is; a past day's lines, read only; on a future day, the line saying it opens on the day.
    private func journal(_ plan: DayPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Journal")
                .textRole(.cardTitle)
                .foregroundStyle(Theme.text2)
            switch plan.kind {
            case .today:
                ForEach(Self.keyed(store.journalOnShownDay), id: \.key) { _, line in
                    journalLine(line)
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button("Make a to-do") { store.makeTodo(from: line) }
                        }
                }
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(JournalLine.time(store.now))
                        .textRole(.mono)
                        .foregroundStyle(Theme.leaf)
                    TextField("Write a line", text: $newLine)
                        .textFieldStyle(.plain)
                        .textRole(.body)
                        .foregroundStyle(Theme.text)
                        .onSubmit {
                            store.addJournalLine(newLine)
                            newLine = ""
                        }
                }
            case .past:
                ForEach(Self.keyed(store.shownJournal), id: \.key) { _, line in journalLine(line) }
            case .future:
                Text(DayPlan.journalNotYet)
                    .textRole(.body)
                    .foregroundStyle(Theme.text3)
            }
        }
    }

    private func journalLine(_ line: JournalLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(line.time).textRole(.mono).foregroundStyle(Theme.text3)
            Text(line.text).textRole(.body).foregroundStyle(Theme.text)
            Spacer(minLength: 0)
        }
    }
}
#endif
