#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Swiping a to-do's row to the left on iPhone: the row slides over and shows `RowSwipe`'s
/// actions behind it, the first in the accent and Trash in the danger tone. A tap on an action
/// runs it, a swipe back or a tap on the row closes them. The lists are no system list, so the
/// row draws its own; on the Mac and the iPad the bud menu does this work and nothing is added.
private struct RowSwipeActions: ViewModifier {
    let id: UUID
    @ObservedObject var store: BudStore
    let dayList: Bool
    @State private var offset: CGFloat = 0
    @State private var settled: CGFloat = 0
    /// The actions, read from the tree as a swipe starts rather than on every render.
    @State private var actions: [BudMenuItem] = []

    static let actionWidth: CGFloat = 78

    func body(content: Content) -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            swiping(content)
        } else {
            content
        }
        #else
        content
        #endif
    }

    #if os(iOS)
    private func swiping(_ content: Content) -> some View {
        let open = CGFloat(actions.count) * Self.actionWidth
        return content
            // The row is clear until it slides, so a drop highlight under it still shows.
            .background(offset < 0 ? Theme.canvas : Color.clear)
            // While the actions show, a tap on the row slides it back before the row sees it.
            .overlay {
                if settled != 0 {
                    Color.clear.contentShape(Rectangle()).onTapGesture { close() }
                }
            }
            .offset(x: offset)
            .background(alignment: .trailing) {
                if offset < 0 {
                    HStack(spacing: 0) {
                        ForEach(actions, id: \.self) { action in
                            button(action, first: action == actions.first)
                        }
                    }
                    .frame(width: open)
                }
            }
            .clipped()
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        if settled == 0, offset == 0 {
                            actions = RowSwipe.actions(
                                for: id, in: store.tree, dayList: dayList, today: store.today, calendar: store.calendar)
                        }
                        let open = CGFloat(actions.count) * Self.actionWidth
                        offset = min(0, max(-open - 24, settled + value.translation.width))
                    }
                    .onEnded { value in
                        let open = CGFloat(actions.count) * Self.actionWidth
                        let horizontal = abs(value.translation.width) > abs(value.translation.height)
                        let target: CGFloat = horizontal && settled + value.translation.width < -open / 2 ? -open : 0
                        withAnimation(.easeOut(duration: 0.2)) { offset = target }
                        settled = target
                    }
            )
            .accessibilityActions {
                // Named without walking the tree on each render; one that does not apply does nothing.
                ForEach(dayList ? [BudMenuItem.archive, .trash] : [.today, .trash], id: \.self) { action in
                    Button(action.label.title) { perform(action) }
                }
            }
    }

    private func button(_ action: BudMenuItem, first: Bool) -> some View {
        Button {
            perform(action)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: action.label.symbol)
                Text(action.label.title).textRole(.label)
            }
            .foregroundStyle(Theme.onLeaf)
            .frame(width: Self.actionWidth)
            .frame(maxHeight: .infinity)
            .background(action == .trash ? Theme.rose : Theme.leaf)
        }
        .buttonStyle(.plain)
    }

    private func perform(_ action: BudMenuItem) {
        close()
        switch action {
        // What a drop on the Archive row does, which turns down a to-do it would not file.
        case .archive: store.land(id, on: .archive)
        case .today: store.land(id, on: .today)
        case .trash: store.trash(id)
        default: break
        }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.2)) { offset = 0 }
        settled = 0
    }
    #endif
}

extension View {
    /// The row's swipe actions on iPhone; `dayList` says the row is in a day's list rather than
    /// an area's. See `RowSwipe`.
    func rowSwipe(_ id: UUID, store: BudStore, dayList: Bool) -> some View {
        modifier(RowSwipeActions(id: id, store: store, dayList: dayList))
    }
}
#endif
