#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Inbox (B3): the workbench. Captures grouped by day, newest first, each with its source
/// and time, a tag for raw or enriched, Enrich and Move to…. Nothing here gets sorted for you;
/// filing is the last step, by Move to… or by dragging a row onto a bud in the sidebar. A click
/// rings a row and the arrows move the ring; Move to…'s key files the ringed row. On the iPhone
/// a row swipes left to Move to….
struct InboxPage: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact
    @Environment(\.keys) private var keys
    /// A still picture draws no system list, so it shows the plain column instead.
    @Environment(\.stillPicture) private var still
    @State private var filter: InboxFilter = .all
    @State private var moving: Bud? = nil
    @State private var hovered: UUID?
    /// The ringed row: Move to…'s key files it.
    @State private var selected: UUID?
    @FocusState private var focused: Bool

    var body: some View {
        let count = store.tree.inbox().count
        let groups = store.tree.inboxGroups(filter, now: store.now)
        let shown = groups.flatMap(\.buds).map(\.id)
        Group {
            if compact && !still {
                phoneList(count: count, groups: groups)
            } else {
                PlacePage(title: "Inbox", store: store) {
                    PlaceHead(PlaceText.inbox(count: count, compact: compact)) {
                        if !compact { filterControl }
                    }
                    if compact { filterControl }
                    if groups.isEmpty {
                        empty(count: count)
                    } else {
                        ForEach(groups, id: \.day) { group in
                            VStack(alignment: .leading, spacing: 0) {
                                dayLabel(group)
                                ForEach(group.buds) { bud in
                                    row(bud)
                                }
                            }
                        }
                        if compact { hint }
                    }
                }
                .focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onKey(.rowDown) { _ in step(1, in: shown) }
                .onKey(.rowUp) { _ in step(-1, in: shown) }
            }
        }
        .onChange(of: shown) { _, now in if let selected, !now.contains(selected) { self.selected = nil } }
        .sheet(item: $moving) { bud in MoveToPicker(store: store, bud: bud) }
    }

    private var filterControl: some View {
        Segmented(selection: $filter, options: InboxFilter.allCases) { $0.rawValue }
            .fixedSize()
    }

    private var hint: some View {
        Text(PlaceText.inboxSwipeHint)
            .textRole(.caption)
            .foregroundStyle(Theme.text3)
    }

    /// The iPhone's list: the same rows in a system list, so a row swipes left to Move to….
    private func phoneList(count: Int, groups: [InboxGroup]) -> some View {
        List {
            VStack(alignment: .leading, spacing: 16) {
                PlaceHead(PlaceText.inbox(count: count, compact: true))
                filterControl
            }
            .padding(.vertical, 16)
            .plainListRow()
            if groups.isEmpty {
                empty(count: count)
                    .plainListRow()
            } else {
                ForEach(groups, id: \.day) { group in
                    Section {
                        ForEach(group.buds) { bud in
                            row(bud)
                                .plainListRow()
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button { moving = bud } label: {
                                        Label("Move to…", systemImage: "arrow.turn.down.right")
                                    }
                                    .tint(Theme.leafFill)
                                }
                        }
                    } header: {
                        dayLabel(group)
                    }
                }
                hint
                    .plainListRow()
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.canvas)
    }

    private func empty(count: Int) -> some View {
        Text(count == 0 ? "Nothing waiting. Capture a line and it lands here." : "Nothing \(filter.rawValue.lowercased()) right now.")
            .textRole(.body)
            .foregroundStyle(Theme.text3)
    }

    private func dayLabel(_ group: InboxGroup) -> some View {
        Text(group.label.uppercased())
            .textRole(.eyebrow)
            .foregroundStyle(Theme.text3)
            .padding(.bottom, 6)
    }

    private func row(_ bud: Bud) -> some View {
        let raw = store.tree.isRaw(bud.id)
        let lede = store.tree.lede(of: bud.id)
        let lit = hovered == bud.id
        let ringed = selected == bud.id
        // The row Move to…'s key files: the ringed one, else the one under the pointer.
        let keyed = Platform.mac && (selected ?? hovered) == bud.id
        return HStack(alignment: .top, spacing: 12) {
            mark(bud)
            VStack(alignment: .leading, spacing: 2) {
                Text(bud.text)
                    .textRole(.body)
                    .strikethrough(bud.isDone)
                    .foregroundStyle(bud.isDone ? Theme.text3 : Theme.text)
                if !lede.isEmpty {
                    Text(lede)
                        .textRole(.body)
                        .lineLimit(1)
                        .foregroundStyle(Theme.text3)
                }
                Text(caption(bud))
                    .textRole(.mono)
                    .foregroundStyle(Theme.text3)
            }
            Spacer(minLength: 8)
            CaptureTag(raw: raw)
            if !compact {
                // Always there, so the keyboard reaches them; on the Mac they show under the
                // pointer or on the ringed row.
                HStack(spacing: 8) {
                    Button { store.modal = .add(parent: bud.id) } label: {
                        BudButtonLabel(title: "Enrich", systemImage: "plus")
                    }
                    .buttonStyle(.budSecondary)
                    Button { moving = bud } label: {
                        HStack(spacing: 6) {
                            BudButtonLabel(title: "Move to…", systemImage: "arrow.turn.down.right")
                            if keyed {
                                Text(keys.key(for: .moveTo).label)
                                    .textRole(.caption)
                                    .foregroundStyle(Theme.text3)
                            }
                        }
                    }
                    .buttonStyle(.budSecondary)
                    .keyboardShortcut(keyed ? keys.shortcut(.moveTo) : nil)
                }
                .opacity(!Platform.mac || lit || ringed ? 1 : 0)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, compact ? 0 : 12)
        .background(lit || ringed ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay {
            if ringed {
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(Theme.leafLine, lineWidth: 1)
            }
        }
        .rowHairline()
        .contentShape(Rectangle())
        .onTapGesture {
            selected = bud.id
            focused = true
        }
        .onHover { inside in hovered = inside ? bud.id : (hovered == bud.id ? nil : hovered) }
        .accessibilityActions {
            Button("Enrich") { store.modal = .add(parent: bud.id) }
            Button("Move to…") { moving = bud }
        }
        .draggable(bud.id.uuidString)
    }

    /// Moves the ring through the rows shown, from the first when none is ringed.
    private func step(_ by: Int, in shown: [UUID]) -> KeyPress.Result {
        guard !shown.isEmpty else { return .ignored }
        guard let selected, let index = shown.firstIndex(of: selected) else {
            self.selected = by > 0 ? shown.first : shown.last
            return .handled
        }
        self.selected = shown[min(max(index + by, 0), shown.count - 1)]
        return .handled
    }

    /// A to-do's box (a click ticks it), a link's or a mail's mark, or a note's dot.
    @ViewBuilder private func mark(_ bud: Bud) -> some View {
        switch PlaceText.mark(of: bud) {
        case .todo, .note:
            RowMark(bud: bud, onTick: { store.tick(bud.id) })
        case .link:
            Image(systemName: "link")
                .textRole(.body)
                .foregroundStyle(Theme.text3)
                .frame(width: 16, height: 18)
        case .mail:
            Image(systemName: "envelope")
                .textRole(.body)
                .foregroundStyle(Theme.text3)
                .frame(width: 16, height: 18)
        }
    }

    /// "from iPhone · 09:14"; a capture made with no source shows the time alone.
    private func caption(_ bud: Bud) -> String {
        PlaceText.captureCaption(source: bud.source, time: bud.created.formatted(date: .omitted, time: .shortened))
    }
}

private extension View {
    /// A list row with no inset, separator or fill of its own: the row draws its own line.
    func plainListRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Theme.canvas)
    }
}
#endif
