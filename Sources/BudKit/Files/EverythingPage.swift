import Foundation

/// One row of Everything's tree: an area, a folder, a project or a document, how deep it sits,
/// and the count beside it.
public struct EverythingRow: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case area, folder, project, document

        /// The page a row of this kind opens as.
        public var pageKind: PageKind {
            switch self {
            case .area: return .area
            case .folder: return .folder
            case .project: return .project
            case .document: return .document
            }
        }
    }

    public let id: UUID
    public let depth: Int
    public let kind: Kind
    public let name: String
    public let emoji: String?
    /// "48" beside an area or a folder, everything it holds, to-dos included; "6 to-dos" beside a
    /// project, its open to-dos. Nil for none.
    public let count: String?
    /// Whether the row has rows inside it, so a chevron opens it.
    public let opens: Bool
    public let isOpen: Bool

    /// The emoji, else the kind's symbol.
    public var mark: BudMark { BudMark.of(emoji: emoji, kind: kind.pageKind) }
}

/// The whole vault as one tree, told from the tree alone so it tests on any platform: each area
/// in the sidebar's order, and inside any open row its folders first, then its projects and
/// documents in their order, so every page is reachable, a page under a document or a project
/// too. A plain to-do is no page and is left to the To-dos view; a closed bud is in the Archive.
/// The count beside an area or a folder is everything held below it, to-dos included.
public enum EverythingTree {
    public static func rows(
        tree: Tree, isFolder: (UUID) -> Bool, isProject: (UUID) -> Bool, open: Set<UUID>
    ) -> [EverythingRow] {
        let index = tree.childIndex(), titles = tree.titles
        var held: [UUID: Int] = [:]
        // How many buds not closed sit anywhere below, worked out once per bud asked.
        func holds(_ id: UUID) -> Int {
            if let known = held[id] { return known }
            let count = (index[id] ?? []).filter { !$0.isDone }.reduce(0) { $0 + 1 + holds($1.id) }
            held[id] = count
            return count
        }
        func kind(_ bud: Bud) -> EverythingRow.Kind? {
            if bud.isTodo { return isProject(bud.id) ? .project : nil }
            return isFolder(bud.id) ? .folder : .document
        }
        func inside(_ id: UUID) -> [(Bud, EverythingRow.Kind)] {
            let rows = (index[id] ?? []).filter { !$0.isDone }.compactMap { bud in kind(bud).map { (bud, $0) } }
            return rows.filter { $0.1 == .folder } + rows.filter { $0.1 != .folder }
        }
        var out: [EverythingRow] = []
        func add(_ bud: Bud, _ kind: EverythingRow.Kind, depth: Int) {
            let named = AreaRow(bud)
            let below = inside(bud.id)
            let isOpen = !below.isEmpty && open.contains(bud.id)
            let count: String?
            switch kind {
            case .area, .folder:
                let n = holds(bud.id)
                count = n == 0 ? nil : "\(n)"
            case .project:
                // The titles are the tree's, read once, so a row reads only its own body.
                let n = tree.todosInside(bud.id, index: titles).filter { $0.state == .open }.count
                count = n == 0 ? nil : (n == 1 ? "1 to-do" : "\(n) to-dos")
            case .document:
                count = nil
            }
            out.append(EverythingRow(
                id: bud.id, depth: depth, kind: kind, name: named.name, emoji: named.emoji, count: count,
                opens: !below.isEmpty, isOpen: isOpen))
            if isOpen {
                for (child, childKind) in below { add(child, childKind, depth: depth + 1) }
            }
        }
        for area in tree.children(of: rootID) where !area.isDone {
            add(area, .area, depth: 0)
        }
        return out
    }
}

#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Everything's page: every area with what is inside it, as one tree. A chevron opens a row in
/// place, and the rows open stay open while the app runs; a click on a row opens its page.
struct EverythingPage: View {
    @ObservedObject var store: BudStore

    var body: some View {
        let rows = EverythingTree.rows(
            tree: store.tree, isFolder: { store.isFolder($0) }, isProject: { store.isProject($0) }, open: store.everythingOpen)
        ViewPageFrame(title: ViewText.everything.title, store: store) {
            ViewHead(ViewText.everything)
            MaybeLazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    EverythingLine(row: row, store: store)
                }
                if rows.isEmpty {
                    Text(ViewText.everythingEmpty)
                        .textRole(.body)
                        .foregroundStyle(Theme.text3)
                }
            }
        }
    }
}

/// One row of Everything: the chevron or a dot, the mark, the name and the count.
private struct EverythingLine: View {
    let row: EverythingRow
    @ObservedObject var store: BudStore
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if row.opens {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { store.toggleEverything(row.id) }
                    } label: {
                        Image(systemName: row.isOpen ? "chevron.down" : "chevron.right")
                            .imageScale(.small)
                            .foregroundStyle(Theme.text3)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(row.isOpen ? "Close \(row.name)" : "Open \(row.name)")
                } else {
                    Circle()
                        .fill(Theme.text3)
                        .frame(width: 3, height: 3)
                        .frame(width: 16, height: 16)
                }
            }
            BudMarkView(mark: row.mark)
                .frame(width: 20)
            Text(row.name)
                .textRole(row.kind == .area ? .heading : .body)
                .lineLimit(1)
                .foregroundStyle(Theme.text)
            if let count = row.count {
                Text(count)
                    .textRole(.mono)
                    .foregroundStyle(Theme.text3)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8 + CGFloat(row.depth) * 32)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        .background(hovering ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { store.openPage(row.id) }
        .budMenu(row.id, store: store)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
#endif
