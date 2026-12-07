#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Trash: every branch trashed and not yet restored or deleted, newest first. Restore puts a
/// branch back where it was at once; Delete… and Empty Trash… ask once, since nothing undoes
/// them. What asks is `TrashAction.asks`.
struct TrashPage: View {
    @ObservedObject var store: BudStore
    @State private var hovered: UUID?

    var body: some View {
        let branches = Array(store.tree.trashed.reversed())
        PlacePage(title: "Trash", store: store) {
            PlaceHead(PlaceText.trash(count: branches.count)) {
                if !branches.isEmpty {
                    Button { perform(.emptyTrash) } label: {
                        BudButtonLabel(title: TrashAction.emptyTrash.title, systemImage: "trash")
                    }
                    .buttonStyle(.budDangerSecondary)
                }
            }
            if branches.isEmpty {
                Text(PlaceText.trashEmpty)
                    .textRole(.body)
                    .foregroundStyle(Theme.text3)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(branches) { branch in
                        row(branch)
                    }
                }
            }
        }
    }

    /// An action that asks raises the delete dialog for its branch, or for the whole Trash;
    /// the one that does not is Restore, done at once with its Undo.
    private func perform(_ action: TrashAction) {
        if action.asks {
            store.modal = .deleteForever(id: action.branch)
        } else if let id = action.branch {
            store.restore(id)
        }
    }

    private func row(_ branch: TrashedBranch) -> some View {
        let shows = hovered == branch.id || !Platform.mac
        return HStack(alignment: .top, spacing: 12) {
            BudMarkView(mark: Self.mark(branch), tint: Theme.text3)
                .textRole(.body)
                .frame(width: 18, height: 20)
            VStack(alignment: .leading, spacing: 2) {
                if let crumb = PlaceText.trashCrumb(branch, in: store.tree) {
                    Text(crumb)
                        .textRole(.caption)
                        .foregroundStyle(Theme.text3)
                }
                Text(AreaRow(branch.head).name)
                    .textRole(.body)
                    .foregroundStyle(Theme.text)
                Text(Self.caption(branch, now: store.now))
                    .textRole(.mono)
                    .foregroundStyle(Theme.text3)
            }
            Spacer(minLength: 8)
            // Always there, so the keyboard reaches them; on the Mac they show under the pointer.
            HStack(spacing: 8) {
                Button { perform(.restore(branch.id)) } label: {
                    BudButtonLabel(title: TrashAction.restore(branch.id).title, systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.budSecondary)
                Button { perform(.delete(branch.id)) } label: {
                    BudButtonLabel(title: TrashAction.delete(branch.id).title, systemImage: "xmark")
                }
                .buttonStyle(.budDangerSecondary)
            }
            .opacity(shows ? 1 : 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 12)
        .background(hovered == branch.id ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .rowHairline()
        .contentShape(Rectangle())
        .onHover { inside in hovered = inside ? branch.id : (hovered == branch.id ? nil : hovered) }
        .accessibilityActions {
            Button(TrashAction.restore(branch.id).title) { perform(.restore(branch.id)) }
            Button(TrashAction.delete(branch.id).title) { perform(.delete(branch.id)) }
        }
    }

    /// The branch's kind: a to-do's box, a folder for one with buds inside, a page otherwise.
    /// The trashed bud's mark: its emoji, else a to-do's square, a folder for a note with buds
    /// inside, a page for one without.
    static func mark(_ branch: TrashedBranch) -> BudMark {
        let kind: PageKind = branch.head.isTodo ? .document : branch.inside > 0 ? .folder : .document
        return BudMark.of(branch.head, kind: kind)
    }

    /// "Trashed Today · 09:14 · 3 inside"; a lone bud has no count.
    static func caption(_ branch: TrashedBranch, now: Date = Date()) -> String {
        let day = Tree.dayLabel(for: branch.at, now: now)
        let time = branch.at.formatted(date: .omitted, time: .shortened)
        var parts = ["Trashed \(day) · \(time)"]
        if branch.inside > 0 { parts.append(branch.inside == 1 ? "1 inside" : "\(branch.inside) inside") }
        return parts.joined(separator: " · ")
    }
}

/// Delete for good: one branch, or the whole Trash. Esc keeps it, Return deletes.
struct DeleteForeverDialog: View {
    @ObservedObject var store: BudStore
    /// The branch, or nil for everything in the Trash.
    let id: UUID?

    private static let title = TextStyle(typeface: .display, size: 24, weight: 500)
    private static let body = TextStyle(typeface: .text, size: 13, weight: 400)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(heading)
                .textStyle(Self.title)
                .foregroundStyle(Theme.text)
            Text(explanation)
                .textStyle(Self.body)
                .lineSpacing(13 * 0.5)
                .foregroundStyle(Theme.text2)
            HStack(spacing: 8) {
                Spacer()
                Button { store.modal = nil } label: { BudButtonLabel(title: "Keep") }
                    .buttonStyle(.budSecondary)
                    .keyboardShortcut(.cancelAction)
                Button(action: delete) { BudButtonLabel(title: id == nil ? "Empty Trash" : "Delete") }
                    .buttonStyle(.budDestructive)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .textRole(.body)
        .tint(Theme.leaf)
    }

    private var branch: TrashedBranch? { id.flatMap { id in store.tree.trashed.first { $0.id == id } } }

    private var heading: String {
        if let branch { return "Delete \(branch.head.text)?" }
        return "Empty the trash?"
    }

    private var explanation: String {
        if let branch {
            let inside = branch.inside
            return inside == 0
                ? "It goes for good. Nothing brings it back."
                : "It and the \(inside) \(inside == 1 ? "bud" : "buds") inside go for good. Nothing brings them back."
        }
        let count = store.tree.trashed.count
        return "\(count == 1 ? "1 branch goes" : "\(count) branches go") for good. Nothing brings them back."
    }

    private func delete() {
        if let id { store.deleteForever(id) } else { store.emptyTrash() }
        store.modal = nil
    }
}
#endif
