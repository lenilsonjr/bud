#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Inbox's row on the sidebar's face: what sits right in the Inbox, every note and the open
/// to-dos with no day yet, newest first, `Tree.inboxWaiting`, in the day page's list, and the line that adds a to-do
/// here with no day. A captured note is a row with no box; the bud menu makes it a to-do. Today,
/// When, Move to…, Done and the Trash take a row away. Empty, the add line stands alone.
struct InboxDayPage: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact
    @StateObject private var focus = TodoFocus()
    /// Whether ⌘N asked for the add line, which may only just be coming in: the ask holds until
    /// the line has the keyboard.
    @State private var wantsAddLine = false

    var body: some View {
        MaybeScroll {
            VStack(alignment: .leading, spacing: 0) {
                Text("Inbox")
                    .textRole(.display)
                    .foregroundStyle(Theme.text)
                    .padding(.bottom, 28)
                // The ring's whole table of keys, as on Today; newest first is the list's own
                // order, so ⌘↑ and ⌘↓ move only the lines under an unfolded to-do.
                TodoList(store: store, focus: focus, ids: ids, takesKeys: true, ringKeys: true, sortedTop: true)
                // A to-do typed here stays in the Inbox, with no day; Esc hands the keyboard back
                // to the list.
                TodoAddLine(
                    placeholder: "Add a to-do", id: "inbox-add-line", wantsKeys: $wantsAddLine, onLeave: { focus.askKeys() }
                ) { title, link in
                    store.addToInbox(title, link: link)
                }
                .padding(.vertical, 6)
            }
            .padding(.horizontal, compact ? 20 : 48)
            .padding(.top, compact ? 20 : 40)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background { emptyRoom }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { emptyRoom }
        .onChange(of: store.lastCommand) { _, now in
            guard now?.command == .newTodo, now?.bud == nil, store.newTodoTarget == .inboxLine else { return }
            // A ringed line in the list that has the keyboard: the new to-do goes right after it,
            // in the Inbox with no day, as Today's ⌘N does.
            let lines = TodoList.lines(ids, store: store, focus: focus).1
            let place = DayKeys.newPlace(
                ring: focus.selected, listHasKeys: focus.listHasKeys || focus.editing != nil, lines: lines.map(\.id))
            if case .after(let ring) = place, let line = lines.first(where: { $0.id == ring }) {
                TodoList.add(after: line, store: store, focus: focus)
            } else {
                wantsAddLine = true
            }
        }
    }

    private var ids: [UUID] { store.inboxList.map(\.id) }

    /// The page's empty room: a click there gives the list the keyboard back.
    private var emptyRoom: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture { focus.askKeys() }
    }
}
#endif
