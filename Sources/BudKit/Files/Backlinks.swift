#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Under a page's body, after a rule: "Linked from" with the count, then each page and journal
/// line that links here. A row is the page's emoji or kind mark, its name, where it lives at the
/// right, and the line that holds the link with the link's text on a tint. A click opens that
/// page, or the day for a journal line. Nothing shows when nothing links here.
struct Backlinks: View {
    let id: UUID
    @ObservedObject var store: BudStore

    var body: some View {
        let rows = store.linkedFrom(id)
        Group {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Rectangle()
                        .fill(Theme.line)
                        .frame(height: 1)
                    HStack(spacing: 8) {
                        Image(systemName: "link")
                            .foregroundStyle(Theme.text3)
                        Text("Linked from")
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.text2)
                        Text("\(rows.count)")
                            .foregroundStyle(Theme.text3)
                    }
                    .textRole(.label)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            BacklinkRow(row: row, store: store)
                        }
                    }
                }
                .accessibilityIdentifier("linked-from")
            }
        }
        .task { await store.readPastJournal() }
    }
}

/// One page or journal line that links here.
private struct BacklinkRow: View {
    let row: LinkedLine
    @ObservedObject var store: BudStore
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    mark
                        .frame(width: 18)
                    Text(row.title(in: store.tree))
                        .textRole(.cardTitle)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Text(row.crumb(in: store.tree))
                        .textRole(.mono)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Text(Self.marked(row))
                    .textRole(.body)
                    .foregroundStyle(Theme.text2)
                    .lineLimit(3)
                    .padding(.leading, 28)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                hovering ? Theme.leafSoft : .clear,
                in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(row.title(in: store.tree))")
    }

    @ViewBuilder private var mark: some View {
        switch row.source {
        case .bud(let id):
            if let bud = store.tree.bud(id), let emoji = AreaRow(bud).emoji {
                Text(emoji).textRole(.label)
            } else {
                Image(systemName: PageKindMark.symbol(store.pageKind(id)))
                    .textRole(.label)
                    .foregroundStyle(Theme.text2)
            }
        case .journal:
            Image(systemName: PageKindMark.journal)
                .textRole(.label)
                .foregroundStyle(Theme.text2)
        }
    }

    private func open() {
        switch row.source {
        case .bud(let id): store.center = id
        // The day page shows today; a day before it waits for the day page to step back.
        case .journal: store.show(.today)
        }
    }

    /// The line with the link's text in leaf on its tint.
    static func marked(_ row: LinkedLine) -> AttributedString {
        var text = AttributedString(row.line)
        let chars = text.characters
        guard row.mark.lowerBound >= 0, row.mark.upperBound <= chars.count, !row.mark.isEmpty else { return text }
        let start = chars.index(chars.startIndex, offsetBy: row.mark.lowerBound)
        let end = chars.index(start, offsetBy: row.mark.count)
        text[start..<end].foregroundColor = Theme.leaf
        text[start..<end].backgroundColor = Theme.leafSoft
        return text
    }
}

/// The mark a page's kind wears in a row that has no emoji to show.
enum PageKindMark {
    static func symbol(_ kind: PageKind?) -> String {
        switch kind {
        case .area, .folder: return "folder"
        case .project: return "checklist"
        case .document, nil: return "doc.text"
        }
    }

    static let journal = "square.and.pencil"
}
#endif
