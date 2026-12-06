#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Inbox (B3): the workbench. Captures grouped by day, newest first, each with its source
/// and time, a tag for raw or enriched, Enrich and Move to…. Nothing here gets sorted for you;
/// filing is the last step, by Move to… or by dragging a row onto a bud in the sidebar. On the
/// iPhone a row swipes left to Move to….
struct InboxPage: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact
    /// A still picture draws no system list, so it shows the plain column instead.
    @Environment(\.stillPicture) private var still
    @State private var filter: InboxFilter = .all
    @State private var moving: Bud? = nil
    @State private var hovered: UUID?

    var body: some View {
        let count = store.tree.inbox().count
        let groups = store.tree.inboxGroups(filter, now: store.now)
        Group {
            if compact && !still {
                phoneList(count: count, groups: groups)
            } else {
                PlacePage(title: "Inbox", store: store) {
                    PlaceHead(PlaceText.inbox(count: count, compact: compact)) {
                        if !compact {
                            Segmented(selection: $filter, options: InboxFilter.allCases) { $0.rawValue }
                                .fixedSize()
                        }
                    }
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
                        if compact {
                            Text(PlaceText.inboxSwipeHint)
                                .textRole(.caption)
                                .foregroundStyle(Theme.text3)
                        }
                    }
                }
            }
        }
        .sheet(item: $moving) { bud in MoveToPicker(store: store, bud: bud) }
    }

    /// The iPhone's list: the same rows in a system list, so a row swipes left to Move to….
    private func phoneList(count: Int, groups: [InboxGroup]) -> some View {
        List {
            PlaceHead(PlaceText.inbox(count: count, compact: true))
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
                Text(PlaceText.inboxSwipeHint)
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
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
        let shows = !compact && (lit || !Self.hovers)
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
            if !compact {
                CaptureTag(raw: raw)
            }
            if shows {
                Button { store.modal = .add(parent: bud.id) } label: {
                    BudButtonLabel(title: "Enrich", systemImage: "plus")
                }
                .buttonStyle(.budSecondary)
                Button { moving = bud } label: {
                    HStack(spacing: 6) {
                        BudButtonLabel(title: "Move to…", systemImage: "arrow.turn.down.right")
                        Text("⇧⌘M")
                            .textRole(.caption)
                            .foregroundStyle(Theme.text3)
                    }
                }
                .buttonStyle(.budSecondary)
                .keyboardShortcut(lit ? KeyboardShortcut("m", modifiers: [.command, .shift]) : nil)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, compact ? 0 : 12)
        .background(lit ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .rowHairline()
        .contentShape(Rectangle())
        .onHover { inside in hovered = inside ? bud.id : (hovered == bud.id ? nil : hovered) }
        .draggable(bud.id.uuidString)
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

    /// Whether the row's buttons wait for the pointer: the Mac. The iPad shows them always.
    private static var hovers: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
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
