#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// A page's emoji and title. The title is a field on a click or a tap: Return (Done on the
/// iPhone) or leaving it renames, Escape leaves the name as it was. It opens by itself when the
/// page is asked for its name: a new area or document, or Rename… from a menu. The emoji sits
/// outside the field, so the field edits the name alone; the slot sets or clears it. Areas,
/// folders, documents and projects all draw their title with it.
struct PageTitle<Below: View>: View {
    /// How the emoji is drawn beside the name.
    enum Slot {
        /// An area's or a folder's: a wide slot, with `placeholder`'s symbol while it has none.
        case large(placeholder: String)
        /// A document's or a project's: the emoji in the title's own size, and none drawn while
        /// it has none; the title's menu chooses one then.
        case inline
    }

    let name: String
    let emoji: String?
    var slot: Slot = .inline
    var role: TextRole = .display
    var color: Color = Theme.text
    var lineLimit: Int? = 1
    /// Whether the page is asked to open the field now; `onTaken` clears the ask.
    let asked: Bool
    /// Whether the field is open, so the page keeps its own keys off while the name is typed.
    var editing: Binding<Bool>?
    let onTaken: () -> Void
    let onRename: (String) -> Void
    let onPickEmoji: (String?) -> Void
    /// What sits under the name, as an area's path.
    @ViewBuilder var below: () -> Below

    /// The name as it is typed over, while the title is a field; nil while it is not.
    @State private var draft: String?
    @State private var pickingEmoji = false

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            emojiSlot
            VStack(alignment: .leading, spacing: 2) {
                title
                below()
            }
        }
        .popover(isPresented: $pickingEmoji) {
            AreaEmojiPicker(current: emoji) { picked in
                onPickEmoji(picked)
                pickingEmoji = false
            }
            #if os(iOS)
            .presentationCompactAdaptation(.popover)
            #endif
        }
        .onAppear { take() }
        .onChange(of: asked) { _, _ in take() }
        .onChange(of: draft != nil) { _, now in editing?.wrappedValue = now }
        .onDisappear { editing?.wrappedValue = false }
    }

    private var spacing: CGFloat {
        if case .large = slot { return 18 }
        return 12
    }

    @ViewBuilder private var emojiSlot: some View {
        switch slot {
        case .large(let placeholder):
            Button { pickingEmoji = true } label: {
                Group {
                    if let emoji {
                        Text(emoji).font(Theme.font(TextStyle(typeface: .display, size: 44, weight: 400)))
                    } else {
                        Image(systemName: placeholder).font(Theme.font(TextStyle(typeface: .display, size: 36, weight: 400))).foregroundStyle(Theme.text2)
                    }
                }
                .frame(width: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Choose an emoji")
            .accessibilityLabel("Emoji")
        case .inline:
            if let emoji {
                Button { pickingEmoji = true } label: {
                    Text(emoji).textRole(role)
                }
                .buttonStyle(.plain)
                .help("Choose an emoji")
                .accessibilityLabel("Emoji")
            }
        }
    }

    /// The name, or the field it becomes.
    @ViewBuilder private var title: some View {
        if draft != nil {
            NameField(
                text: Binding(get: { draft ?? "" }, set: { draft = $0 }), role: role, color: color,
                onCommit: commit, onCancel: { draft = nil })
        } else {
            Text(name)
                .textRole(role)
                .foregroundStyle(color)
                .lineLimit(lineLimit)
                .contentShape(Rectangle())
                .onTapGesture { draft = name }
                .contextMenu {
                    Button("Rename") { draft = name }
                    Button("Choose an emoji…") { pickingEmoji = true }
                    if emoji != nil { Button("Remove the emoji") { onPickEmoji(nil) } }
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Renames it")
                .accessibilityAction { draft = name }
                .accessibilityAction(named: "Choose an emoji") { pickingEmoji = true }
        }
    }

    private func commit() {
        guard let text = draft else { return }
        draft = nil
        onRename(text)
    }

    /// Opens the field when the page is asked for it, and clears the ask.
    private func take() {
        guard asked else { return }
        onTaken()
        draft = name
    }
}

/// A name typed over in place: a page's title, a to-do's title on its card, a file's name in
/// its row. It takes the keyboard and selects the whole name as it shows. Return, leaving it, or
/// its going away commits; Escape cancels. `onCommit` and `onCancel` end the field, so a commit
/// after a cancel finds nothing to do.
struct NameField: View {
    @Binding var text: String
    var role: TextRole
    var color: Color = Theme.text
    let onCommit: () -> Void
    let onCancel: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        TextField("Name", text: $text)
            .textFieldStyle(.plain)
            .textRole(role)
            .foregroundStyle(color)
            .focused($focused)
            .onSubmit(onCommit)
            #if os(macOS)
            .onExitCommand(perform: onCancel)
            #else
            .submitLabel(.done)
            .onKeyPress(.escape) {
                onCancel()
                return .handled
            }
            #endif
            .onChange(of: focused) { _, now in
                if now { selectAllInFocusedField() } else { onCommit() }
            }
            .onAppear { focused = true }
            .onDisappear(perform: onCommit)
    }
}

/// Selects the whole name in the field that just took focus, so typing replaces it: on the Mac
/// its field editor, once the window has made it the first responder.
@MainActor
func selectAllInFocusedField() {
    #if os(macOS)
    DispatchQueue.main.async {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
    }
    #elseif os(iOS)
    UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
    #endif
}

extension PageTitle where Below == EmptyView {
    /// A title with nothing under it.
    init(
        name: String, emoji: String?, slot: Slot = .inline, role: TextRole = .display, color: Color = Theme.text,
        lineLimit: Int? = 1, asked: Bool, editing: Binding<Bool>? = nil, onTaken: @escaping () -> Void,
        onRename: @escaping (String) -> Void, onPickEmoji: @escaping (String?) -> Void
    ) {
        self.init(
            name: name, emoji: emoji, slot: slot, role: role, color: color, lineLimit: lineLimit, asked: asked,
            editing: editing, onTaken: onTaken, onRename: onRename, onPickEmoji: onPickEmoji, below: { EmptyView() })
    }
}
#endif
