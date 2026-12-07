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
        /// An area's or a folder's: a wide slot, with the kind's symbol while it has none.
        case large(kind: PageKind)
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
    /// Whether the picker just closed through a pick or Escape, so the name field takes the
    /// keyboard back with its insertion point where it was. A click elsewhere leaves it false.
    @State private var returnFocus = false

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            emojiSlot
            VStack(alignment: .leading, spacing: 2) {
                title
                below()
            }
        }
        .popover(isPresented: $pickingEmoji) {
            AreaEmojiPicker(current: emoji, fallback: largeKind, choose: { picked in
                onPickEmoji(picked)
                closePicker()
            }, cancel: { closePicker() })
            #if os(iOS)
            .presentationCompactAdaptation(.popover)
            #endif
        }
        .onAppear { take() }
        .onChange(of: asked) { _, _ in take() }
        .onChange(of: draft != nil) { _, now in editing?.wrappedValue = now }
        .onDisappear { editing?.wrappedValue = false }
    }

    private var spacing: CGFloat { isLarge ? 18 : 12 }

    /// An area's or a folder's slot, which falls back to the kind's icon.
    private var isLarge: Bool { largeKind != nil }

    private var largeKind: PageKind? {
        if case .large(let kind) = slot { return kind }
        return nil
    }

    /// Closes the picker after a pick or Escape, giving the name field the keyboard back.
    private func closePicker() {
        returnFocus = draft != nil
        pickingEmoji = false
    }

    @ViewBuilder private var emojiSlot: some View {
        switch slot {
        case .large(let kind):
            Button { pickingEmoji = true } label: {
                Group {
                    let mark = BudMark.of(emoji: emoji, kind: kind)
                    if let emoji = mark.emoji {
                        Text(emoji).font(Theme.font(TextStyle(typeface: .display, size: 44, weight: 400)))
                    } else {
                        Image(systemName: mark.symbol ?? kind.symbol).font(Theme.font(TextStyle(typeface: .display, size: 36, weight: 400))).foregroundStyle(Theme.text2)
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
                // The name stays in edit while the emoji is picked beside it.
                holdsOnBlur: pickingEmoji, refocus: $returnFocus,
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
    /// While true, losing the keyboard keeps the field open, as while a picker beside it is up;
    /// when it turns false with the field still unfocused and no `refocus` asked, it commits.
    var holdsOnBlur = false
    /// Set to ask the field to take the keyboard back with the insertion point where it was;
    /// the field clears it once it has the keyboard, whichever happens first.
    var refocus: Binding<Bool>? = nil
    let onCommit: () -> Void
    let onCancel: () -> Void

    @FocusState private var focused: Bool
    /// The name as the field opened, so a return to a name already typed over keeps it.
    @State private var original: String?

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
                if now {
                    if refocus?.wrappedValue == true {
                        refocus?.wrappedValue = false
                    } else if text == original {
                        selectAllInFocusedField()
                    }
                } else if !holdsOnBlur {
                    onCommit()
                }
            }
            .onChange(of: refocus?.wrappedValue ?? false) { _, now in
                guard now else { return }
                if focused { refocus?.wrappedValue = false } else { focused = true }
            }
            .onChange(of: holdsOnBlur) { _, now in
                // Let go by a click elsewhere: leaving the field renames.
                if !now, !focused, refocus?.wrappedValue != true { onCommit() }
            }
            .onAppear {
                original = text
                focused = true
            }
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
