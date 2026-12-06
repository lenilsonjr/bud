#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The head of a place page (the Inbox, the Trash, the Archive): the eyebrow in the accent, the
/// name, the count under it, and the page's own control at the right. The iPhone draws the name
/// and the count alone.
struct PlaceHead<Trailing: View>: View {
    let text: PlaceHeadText
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.compact) private var compact

    init(_ text: PlaceHeadText, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.text = text
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                if !compact {
                    Text(text.eyebrow)
                        .textRole(.eyebrow)
                        .foregroundStyle(Theme.leaf)
                }
                Text(text.title)
                    .textRole(.title)
                    .foregroundStyle(Theme.text)
                    .accessibilityAddTraits(.isHeader)
                if let line = text.line {
                    Text(line)
                        .textRole(.body)
                        .foregroundStyle(Theme.text3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
    }
}

extension PlaceHead where Trailing == EmptyView {
    init(_ text: PlaceHeadText) {
        self.init(text) { EmptyView() }
    }
}

/// The bar over a place page on the day face: the place's name on the left, the right end left
/// free. The iPhone has its navigation bar instead, and the classic face its own bar.
struct PlaceBar: View {
    let title: String
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact

    var body: some View {
        if store.dayFace && !compact {
            HStack {
                Text(title)
                    .textRole(.body)
                    .foregroundStyle(Theme.text2)
                Spacer()
            }
            .padding(.horizontal, 24)
            .frame(height: 40)
            .rowHairline()
        }
    }
}

/// A place page: the bar, then the page in the reading column.
struct PlacePage<Content: View>: View {
    let title: String
    @ObservedObject var store: BudStore
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            PlaceBar(title: title, store: store)
            MaybeScroll {
                VStack(alignment: .leading, spacing: 24) {
                    content()
                }
                .padding(.top, 20)
                .pageColumn()
            }
        }
    }
}

/// How many buds a finished chapter holds, in a small raised box.
struct CountBadge: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .textRole(.label)
            .foregroundStyle(Theme.text2)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
            .accessibilityLabel(count == 1 ? "1 inside" : "\(count) inside")
    }
}
#endif
