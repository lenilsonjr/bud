#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The Inbox's row on the sidebar's face: what sits right in the Inbox, open, with no day yet,
/// newest first, `Tree.inboxWaiting`, in the day page's list, and the line that adds a to-do
/// here with no day. A captured note is a row with no box; the bud menu makes it a to-do. Today,
/// When, Move to…, Done and the Trash take a row away. Empty, the add line stands alone.
struct InboxDayPage: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact
    @StateObject private var focus = TodoFocus()
    @State private var addLine = LinkLine()
    /// Whether the add line has the keyboard: ⌘N puts it there.
    @FocusState private var adding: Bool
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
                TodoList(store: store, focus: focus, ids: store.inboxList.map(\.id), takesKeys: true)
                addRow
            }
            .padding(.horizontal, compact ? 20 : 48)
            .padding(.top, compact ? 20 : 40)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: store.lastCommand) { _, now in
            guard now?.command == .newTodo, now?.bud == nil, store.newTodoTarget == .inboxLine else { return }
            wantsAddLine = true
        }
        .onChange(of: adding) { _, now in if now { wantsAddLine = false } }
    }

    /// The last line of the list: a to-do typed here stays in the Inbox, with no day.
    private var addRow: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Theme.lineStrong, lineWidth: 1.5)
                .frame(width: 18, height: 18)
            LinkLineField(line: $addLine, placeholder: "Add a to-do", focus: $adding, id: "inbox-add-line")
                .onSubmit {
                    submit()
                    // A link waiting for its title, or the next to-do: the line keeps the keyboard.
                    DispatchQueue.main.async { adding = true }
                }
                // ⌘N's ask, kept until the line, maybe just come in, has the keyboard.
                .background { if wantsAddLine { Color.clear.takesKeyboard($adding) } }
        }
        .padding(.vertical, 6)
    }

    /// Return on the add line: a pasted known link waits for its title, anything else lands in
    /// the Inbox with the link it carries.
    private func submit() {
        guard addLine.hasText, let typed = addLine.take() else { return }
        if store.addToInbox(typed.title, link: typed.link) != nil { addLine.planted() }
    }
}
#endif
