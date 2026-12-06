#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Today: the date and the weekday, Left from when anything is, the to-dos whose `when` is
/// today with a line to add one, the journal below, Pull from when shown, and the day's calendar
/// on the right. A narrow page gives the list its room first: Pull from takes the calendar's
/// place, or the calendar goes; at a compact width, an iPhone, neither shows beside the list and
/// the calendar has its own row.
struct DayPage: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact
    @StateObject private var focus = TodoFocus()
    @State private var newTodo = ""
    @State private var newLine = ""
    @State private var filing: Bud?
    @State private var width: CGFloat = .infinity
    /// Whether a bud hovers over the list, or over the page around it.
    @State private var overList = false
    @State private var overPage = false
    /// Whether the add line has the keyboard: ⌘N puts it there.
    @FocusState private var adding: Bool

    var body: some View {
        let plan = store.todayPage
        HStack(spacing: 0) {
            MaybeScroll {
                VStack(alignment: .leading, spacing: 0) {
                    header(plan)
                    if !plan.leftFrom.isEmpty {
                        leftFrom(plan).padding(.bottom, 20)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        TodoList(store: store, focus: focus, ids: plan.list.map(\.id), mixesAreas: true, takesKeys: true)
                        addRow
                    }
                    .background { DropHighlight(on: overList || overPage, cornerRadius: Radius.md).padding(-8) }
                    .budDrop(onTarget: { overList = $0 }) { store.land($0, on: .today) }
                    Theme.line.frame(height: 1).padding(.vertical, 24)
                    journal
                }
                .padding(.horizontal, compact ? 20 : 48)
                .padding(.top, compact ? 20 : 40)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The page around the list takes a bud too, and lights the list.
            .budDrop(onTarget: { overPage = $0 }) { store.land($0, on: .today) }
            if showsPullFrom {
                PullFromColumn(store: store)
                    .frame(width: PullFromColumn.width)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .leading) { Theme.line.frame(width: 1) }
            }
            if showsCalendar {
                calendarColumn
                    .frame(width: Self.calendarWidth)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .overlay(alignment: .leading) { Theme.line.frame(width: 1) }
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, now in width = now }
            }
        }
        // Read again on another day, and at midnight with the page open.
        .task(id: JournalLine.day(store.now)) { await store.reloadJournal() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { @MainActor in await store.reloadJournal() }
        }
        .sheet(item: $filing) { bud in MoveToPicker(store: store, filing: bud) }
        .onChange(of: store.lastCommand) { _, now in
            if now?.command == .newTodo, now?.bud == nil { adding = true }
        }
    }

    static let calendarWidth: CGFloat = 320
    static let listMinWidth: CGFloat = 520

    /// Pull from beside the list when asked for, at any width but a compact one.
    private var showsPullFrom: Bool { !compact && store.pullFromShown }

    /// The calendar beside the list where the list keeps its room: beside Pull from on a wide
    /// page, in its place on a narrower one, and gone below that.
    private var showsCalendar: Bool {
        guard !compact else { return false }
        let beside = Self.listMinWidth + Self.calendarWidth + (showsPullFrom ? PullFromColumn.width : 0)
        return width >= beside
    }

    /// The day's calendar: today's timed to-dos and events by the hour.
    private var calendarColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Calendar")
                    .textRole(.cardTitle)
                    .foregroundStyle(Theme.text2)
                Spacer(minLength: 8)
                if let day = store.todayDayColumn.day { NewTodoButton(store: store, day: day) }
            }
            MaybeScroll {
                DayColumnView(column: store.todayDayColumn, store: store, showsHead: false)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 40)
        .background(Theme.canvas)
    }

    /// Each journal line with a key that stays with it: its place in the day as written, its
    /// time and its text.
    static func keyed(_ lines: [JournalLine]) -> [(key: String, line: JournalLine)] {
        lines.enumerated().map { ("\($0.offset) \($0.element.time) \($0.element.text)", $0.element) }
    }

    /// The date in small capitals, the weekday large, and Pull from on the right.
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
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func leftFromAction(_ title: String, ink: Color, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .textRole(.label)
            .foregroundStyle(ink)
    }

    /// The last line of the list: a to-do typed here lands in the Inbox with `when` today.
    private var addRow: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Theme.lineStrong, lineWidth: 1.5)
                .frame(width: 18, height: 18)
            TextField("Add a to-do", text: $newTodo)
                .focused($adding)
                .textFieldStyle(.plain)
                .textRole(.body)
                .foregroundStyle(Theme.text)
                .onSubmit {
                    store.addToday(newTodo)
                    newTodo = ""
                }
        }
        .padding(.vertical, 6)
    }

    /// The journal: each line with its time, then a line to write the next one at the time it is.
    private var journal: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Journal")
                .textRole(.cardTitle)
                .foregroundStyle(Theme.text2)
            ForEach(Self.keyed(store.journal), id: \.key) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(line.time).textRole(.mono).foregroundStyle(Theme.text3)
                    Text(line.text).textRole(.body).foregroundStyle(Theme.text)
                    Spacer(minLength: 0)
                }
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
        }
    }
}
#endif
