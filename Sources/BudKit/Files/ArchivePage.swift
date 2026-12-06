#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Archive: finished chapters, the threads under Everything that are closed. Nothing is moved
/// here by hand: closing a thread files it, reopening it takes it back out. A tap opens it; its
/// menu opens it, reopens it, copies its link or moves it to the Trash.
struct ArchivePage: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact

    var body: some View {
        let threads = store.tree.archived()
        PlacePage(title: "Archive", store: store) {
            PlaceHead(PlaceText.archive(count: threads.count, compact: compact))
            // The Mac's head line already says how a chapter gets here.
            if threads.isEmpty && compact {
                Text("Close a thread and it lands here; reopen it and it goes back.")
                    .textRole(.body)
                    .foregroundStyle(Theme.text3)
            } else if !threads.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(threads) { thread in
                        row(thread)
                    }
                }
            }
        }
    }

    private func row(_ thread: Bud) -> some View {
        let inside = store.tree.descendants(of: thread.id).count
        let lede = store.tree.lede(of: thread.id)
        // Neither the area a chapter came from nor the day it closed is recorded yet; the line
        // and the menu name them once the tree keeps them.
        let caption = PlaceText.archiveCaption(area: nil, closed: nil, inside: inside, compact: compact)
        return HStack(alignment: .top, spacing: 12) {
            RowMark(bud: thread, onTick: { store.tick(thread.id) })
            VStack(alignment: .leading, spacing: 2) {
                Text(thread.text)
                    .textRole(.body)
                    .foregroundStyle(Theme.text2)
                if !compact, !lede.isEmpty {
                    Text(lede)
                        .textRole(.body)
                        .lineLimit(2)
                        .foregroundStyle(Theme.text3)
                }
                if !caption.isEmpty {
                    Text(caption)
                        .textRole(.mono)
                        .foregroundStyle(Theme.text3)
                }
            }
            Spacer(minLength: 8)
            if !compact, inside > 0 {
                CountBadge(count: inside)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 12)
        .rowHairline()
        .contentShape(Rectangle())
        .onTapGesture { store.openAsFile(thread.id) }
        .contextMenu { ArchiveMenuItems(id: thread.id, area: nil, store: store) }
    }
}

/// A finished chapter's menu, from `ArchiveMenuModel`: Open, Reopen in its area, Copy link,
/// then what the bud menu offers besides, then Move to Trash, each with its command's key.
struct ArchiveMenuItems: View {
    let id: UUID
    let area: String?
    @ObservedObject var store: BudStore
    @Environment(\.keys) private var keys

    var body: some View {
        let place = BudMenuPlace(dayFace: store.dayFace, inFiles: store.surface == .files)
        let budItems = BudMenuModel.items(
            for: id, in: store.tree, kind: store.pageKind(id), at: place, today: store.today, calendar: store.calendar)
        MenuButtons(
            rows: ArchiveMenuModel.rows(ArchiveMenuModel.items(area: area, budItems: budItems)), perform: perform,
            shortcut: { item in item.command.map { keys.key(for: $0) } })
    }

    /// The bud menu's own items, as every other row runs them.
    private var budMenu: BudMenuItems {
        BudMenuItems(
            id: id, store: store, onMove: { store.modal = .moveTo(id: id) }, onTag: { store.modal = .tag(id: id) },
            onEmoji: { store.modal = .emoji(id: id) })
    }

    private func perform(_ item: ArchiveMenuItem) {
        switch item {
        // Under the Archive's row, the chapter's page, as a tap opens it.
        case .open: store.openAsFile(id)
        case .reopen: store.tick(id)
        case .copyLink:
            if let bud = store.tree.bud(id) { Platform.copy(PlaceText.link(to: bud, in: store.tree)) }
        case .bud(let item): budMenu.perform(item)
        case .trash: store.trash(id)
        }
    }
}
#endif
