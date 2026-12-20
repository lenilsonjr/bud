#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Archive: finished chapters, the threads under Everything that are closed, then the
/// archived areas, what the Archive place holds, in name order. Closing a thread files it,
/// reopening it takes it back out; Archive on an area moves it into the place, Restore takes it
/// back to the top level. A tap opens either; a chapter's menu opens it, reopens it, copies its
/// link or moves it to the Trash, an area's opens it, restores it, copies its link or moves it
/// to the Trash.
struct ArchivePage: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact

    var body: some View {
        let threads = store.tree.archived()
        let areas = store.tree.archivedAreas()
        // One walk for every row's count, as a vault of thousands of buds needs.
        let inside = store.tree.insideCounts(of: threads.map(\.id) + areas.map(\.id))
        PlacePage(title: "Archive", store: store) {
            PlaceHead(PlaceText.archive(chapters: threads.count, areas: areas.count))
            if threads.isEmpty, areas.isEmpty {
                Text(PlaceText.archiveEmpty)
                    .textRole(.body)
                    .foregroundStyle(Theme.text3)
            }
            if !threads.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(threads) { thread in
                        row(thread, inside: inside[thread.id] ?? 0)
                    }
                }
            }
            if !areas.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text(PlaceText.archivedAreas.uppercased())
                        .textRole(.eyebrow)
                        .foregroundStyle(Theme.text3)
                        .padding(.horizontal, 12)
                        .padding(.top, threads.isEmpty ? 0 : 12)
                        .padding(.bottom, 6)
                    ForEach(areas) { area in
                        areaRow(area, inside: inside[area.id] ?? 0)
                    }
                }
            }
        }
    }

    /// An archived area: its emoji or the area's glyph, its name, and on the Mac how much is
    /// inside. A tap opens its page, as a folder's.
    private func areaRow(_ area: Bud, inside: Int) -> some View {
        let row = AreaRow(area)
        return HStack(alignment: .center, spacing: 12) {
            BudMarkView(mark: BudMark.of(emoji: row.emoji, kind: .area))
                .frame(width: 16, height: 18)
            Text(row.name)
                .textRole(.body)
                .foregroundStyle(Theme.text2)
            Spacer(minLength: 8)
            if !compact, inside > 0 {
                CountBadge(count: inside)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 12)
        .rowHairline()
        .contentShape(Rectangle())
        .onTapGesture { _ = store.openPage(area.id) }
        .contextMenu { ArchivedAreaMenuItems(id: area.id, store: store) }
    }

    private func row(_ thread: Bud, inside: Int) -> some View {
        let lede = store.tree.lede(of: thread.id)
        let facts = PlaceText.archiveFacts(of: thread, in: store.tree, calendar: store.calendar)
        let caption = PlaceText.archiveCaption(area: facts.area, closed: facts.closed, inside: inside, compact: compact)
        return HStack(alignment: .top, spacing: 12) {
            let mark = store.mark(thread.id) ?? BudMark.of(thread, kind: nil)
            Group {
                if thread.isTodo {
                    // The box reopens the chapter, as a click on any to-do's box does.
                    Button { store.tick(thread.id) } label: { BudMarkView(mark: mark).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                } else {
                    BudMarkView(mark: mark)
                }
            }
            .frame(width: 16, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(BudMark.title(of: thread, beside: mark))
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
        .contextMenu { ArchiveMenuItems(id: thread.id, area: facts.area, store: store) }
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
        case .reopen: store.reopenFromArchive(id)
        case .restore: store.restoreFromArchive(id)
        case .copyLink:
            if let bud = store.tree.bud(id) { Platform.copy(PlaceText.link(to: bud, in: store.tree)) }
        case .bud(let item): budMenu.perform(item)
        case .trash: store.trash(id)
        }
    }
}
/// An archived area's menu, `ArchiveMenuModel.areaItems`: Open, Restore, Copy link, then Move to
/// Trash, each with its command's key.
struct ArchivedAreaMenuItems: View {
    let id: UUID
    @ObservedObject var store: BudStore
    @Environment(\.keys) private var keys

    var body: some View {
        MenuButtons(
            rows: ArchiveMenuModel.rows(ArchiveMenuModel.areaItems), perform: perform,
            shortcut: { item in item.command.map { keys.key(for: $0) } })
    }

    private func perform(_ item: ArchiveMenuItem) {
        switch item {
        case .open: store.openPage(id)
        case .restore: store.restoreFromArchive(id)
        case .copyLink:
            if let bud = store.tree.bud(id) { Platform.copy(PlaceText.link(to: bud, in: store.tree)) }
        case .trash: store.trash(id)
        case .reopen, .bud: break
        }
    }
}
#endif
