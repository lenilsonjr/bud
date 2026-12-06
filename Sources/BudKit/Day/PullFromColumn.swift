#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Pull from, beside the day page's list: Find at the top, then Due soon, then each area with its
/// next to-do and the web address saved on it. A linked item, and a saved list on GitHub, Linear or
/// ClickUp, carries the service's mark. Today on a row sets its `when` to the day the page shows;
/// the to-do stays where it lives.
struct PullFromColumn: View {
    @ObservedObject var store: BudStore
    @State private var query = ""

    static let width: CGFloat = 300

    var body: some View {
        let lookup = store.pullFromLookup
        VStack(alignment: .leading, spacing: 12) {
            Text("Pull from")
                .textRole(.cardTitle)
                .foregroundStyle(Theme.text2)
            findField
            MaybeScroll {
                VStack(alignment: .leading, spacing: 20) {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        let pull = store.pullFrom
                        if !pull.dueSoon.isEmpty {
                            group("Due soon") { rows(pull.dueSoon, lookup, mixesAreas: true) }
                        }
                        ForEach(pull.groups) { area in
                            group(area.area.shown, link: area.link) {
                                rows([area.next], lookup, mixesAreas: false)
                            }
                        }
                    } else {
                        let found = store.pullFromFind(query)
                        if found.isEmpty {
                            Text("No open to-dos match")
                                .textRole(.body)
                                .foregroundStyle(Theme.text3)
                        } else {
                            rows(found, lookup, mixesAreas: true)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 40)
        .background(Theme.canvas)
    }

    /// A line to search every open to-do, by words and `#tags`.
    private var findField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.text3)
            TextField("Find a to-do or #tag", text: $query)
                .textFieldStyle(.plain)
                .textRole(.body)
                .foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    /// A titled group, with the area's saved web address under its title when it has one.
    private func group(_ title: String, link: URL? = nil, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .textRole(.label)
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let link {
                    Link(destination: link) {
                        HStack(spacing: 6) {
                            // A list on GitHub, Linear or ClickUp carries the service's mark.
                            if let service = LinkParser.parse(link)?.service {
                                LinkedItemMark(service: service)
                            }
                            Label(TodoText.host(link) ?? link.absoluteString, systemImage: "arrow.up.right.square")
                                .textRole(.label)
                                .foregroundStyle(Theme.leaf)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            rows()
        }
    }

    /// The to-dos, each with Today on its right.
    private func rows(_ buds: [Bud], _ lookup: TodoLookup, mixesAreas: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(buds) { bud in
                let parts = TodoRowParts(bud, in: lookup, mixesAreas: mixesAreas, now: store.now, calendar: store.calendar)
                HStack(spacing: 8) {
                    if let service = parts.linked?.service {
                        LinkedItemMark(service: service)
                    }
                    TodoRow(
                        parts: parts,
                        onCheck: { store.toggle(bud.id) },
                        onOpen: { store.go(to: bud.id, inFiles: false) },
                        onCount: { store.go(to: bud.id, inFiles: false) }
                    )
                    // Into the day the page shows: Today, or the future day's weekday.
                    Button(store.shownKind == .future ? store.shownPage.weekday : "Today") { store.pull(bud.id) }
                        .buttonStyle(.plain)
                        .textRole(.label)
                        .foregroundStyle(Theme.leaf)
                        .disabled(bud.when.map { store.calendar.isDate($0, inSameDayAs: store.shownDay) } ?? false)
                }
                .budMenu(bud.id, store: store, template: false)
            }
        }
    }
}
#endif
