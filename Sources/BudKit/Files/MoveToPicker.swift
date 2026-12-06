#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Move to…: a search field over Everything and every bud. Return moves to the picked row, and so
/// does a click; the arrows move the pick, Esc cancels. Planting a source item from the iPhone's
/// soil uses it too, with the Inbox first.
struct MoveToPicker: View {
    @ObservedObject var store: BudStore
    /// The line under the heading: what is being moved or planted.
    let subject: String
    let heading: String
    let action: String
    let find: @MainActor (Tree, String) -> [SearchHit]
    let pick: @MainActor (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    /// How it goes away where it is no sheet, as on the window's modal card; nil dismisses.
    private var close: (() -> Void)?
    @State private var query = ""
    @State private var picked = 0
    @FocusState private var typing: Bool

    init(store: BudStore, bud: Bud) {
        self.store = store
        subject = bud.text
        heading = "Move to…"
        action = "move here"
        find = { tree, query in MoveTargets(tree: tree).matching(query, for: bud.id) }
        pick = { [store] parent in store.move(bud.id, under: parent) }
    }

    /// A file of an area's listing, by its path in the vault: it moves into the picked bud's
    /// folder on disk.
    init(store: BudStore, file name: String, at path: String) {
        self.store = store
        subject = name
        heading = "Move to…"
        action = "move here"
        // Only an area or a folder holds files; any other bud is a file of its own.
        find = { [store] tree, query in VaultFiles.targets(MoveTargets(tree: tree).matching(query, for: UUID()), isFolder: { store.isFolder($0) }) }
        pick = { [store] parent in store.moveFile(path, into: parent) }
    }

    /// File, from Left from: the areas only.
    init(store: BudStore, filing bud: Bud) {
        self.store = store
        subject = bud.text
        heading = "File in…"
        action = "file here"
        find = { tree, query in DayPlan.areas(in: tree, matching: query) }
        pick = { [store] area in store.move(bud.id, under: area) }
    }

    init(store: BudStore, planting item: SourceItem, from account: SourceAccount) {
        self.store = store
        subject = item.title
        heading = "Plant in…"
        action = "plant here"
        find = { tree, query in
            let inbox = SearchHit(id: inboxID, title: tree.title(of: inboxID), trail: [])
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let buds = MoveTargets(tree: tree).matching(query, for: UUID())
            return (needle.isEmpty || inbox.title.lowercased().contains(needle) ? [inbox] : []) + buds
        }
        pick = { [store] parent in _ = store.plant(item, from: account, at: parent == inboxID ? .inbox : .under(parent)) }
    }

    private var targets: [SearchHit] {
        find(store.tree, query)
    }

    var body: some View {
        let targets = targets
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(heading)
                    .textRole(.heading)
                    .foregroundStyle(Theme.text)
                Text(subject)
                    .textRole(.caption)
                    .lineLimit(1)
                    .foregroundStyle(Theme.text3)
            }
            .padding(.bottom, 12)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.text3)
                TextField("Search every bud", text: $query)
                    .textFieldStyle(.plain)
                    .textRole(.body)
                    .foregroundStyle(Theme.text)
                    .focused($typing)
                    .onSubmit { go(targets) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).stroke(typing ? Theme.leafLine : Theme.line, lineWidth: 1))
            .padding(.bottom, 8)
            ScrollViewReader { proxy in
                MaybeScroll {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(targets.enumerated()), id: \.offset) { index, hit in
                            line(hit, picked: index == picked)
                                .id(index)
                                .onTapGesture {
                                    picked = index
                                    go(targets)
                                }
                        }
                        if targets.isEmpty {
                            Text("Nothing matches.")
                                .textRole(.body)
                                .foregroundStyle(Theme.text3)
                                .padding(10)
                        }
                    }
                }
                .frame(height: 260)
                .onChange(of: picked) { _, now in proxy.scrollTo(now) }
            }
            HStack {
                Button("Cancel") { leave() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text("↵ \(action) · ↑↓ pick · esc cancel")
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
            }
            .padding(.top, 12)
        }
        .padding(20)
        .frame(minWidth: 420)
        .textRole(.body)
        .background(Theme.surface)
        .tint(Theme.leaf)
        .defaultFocus($typing, true)
        .takesKeyboard($typing)
        .onChange(of: query) { _, _ in picked = 0 }
        .onKey(.rowDown) { _ in step(1, in: targets.count); return .handled }
        .onKey(.rowUp) { _ in step(-1, in: targets.count); return .handled }
    }

    private func line(_ hit: SearchHit, picked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hit.title)
                .textRole(.body)
                .lineLimit(1)
                .foregroundStyle(Theme.text)
            if !hit.trail.isEmpty {
                Text(hit.trailText)
                    .textRole(.caption)
                    .lineLimit(1)
                    .foregroundStyle(Theme.text3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(picked ? Theme.leafSoft : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .contentShape(Rectangle())
    }

    private func step(_ by: Int, in count: Int) {
        guard count > 0 else { return }
        picked = (picked + by + count) % count
    }

    private func go(_ targets: [SearchHit]) {
        guard targets.indices.contains(picked) else { return }
        pick(targets[picked].id)
        leave()
    }

    private func leave() {
        if let close { close() } else { dismiss() }
    }

    /// The picker shown on the window's modal card, which `close` takes away.
    func closing(_ close: @escaping () -> Void) -> MoveToPicker {
        var picker = self
        picker.close = close
        return picker
    }
}
#endif
