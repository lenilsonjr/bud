#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// A page's title, or the field it becomes on a click or a tap: Return (Done on the iPhone) or
/// leaving it renames through `BudStore.rename(_:to:)`, Escape leaves the name as it was. It
/// opens by itself when the store asks for it with `naming`: a new area or document, or Rename…
/// from a menu. Areas, folders, documents and projects all draw their title with it.
struct PageTitle: View {
    let id: UUID
    @ObservedObject var store: BudStore
    /// The name shown, and the text the field starts from.
    let name: String
    var role: TextRole = .display
    var color: Color = Theme.text
    var lineLimit: Int? = 1
    /// Whether the field is open, so the page keeps its own keys off while the name is typed.
    @Binding var editing: Bool

    /// The name as it is typed over, while the title is a field; nil while it is not.
    @State private var draft: String?
    @FocusState private var naming: Bool

    var body: some View {
        // A container, not a Group, so the modifiers below see the field come and go.
        VStack(alignment: .leading, spacing: 0) {
            if draft != nil {
                TextField("Name", text: Binding(get: { draft ?? "" }, set: { draft = $0 }))
                    .textFieldStyle(.plain)
                    .textRole(role)
                    .foregroundStyle(color)
                    .focused($naming)
                    .onSubmit { commit() }
                    #if os(macOS)
                    .onExitCommand { draft = nil }
                    #else
                    .submitLabel(.done)
                    .onKeyPress(.escape) {
                        draft = nil
                        return .handled
                    }
                    #endif
                    .onChange(of: naming) { _, now in
                        if now { selectAllText() } else { commit() }
                    }
                    .onAppear { naming = true }
            } else {
                Text(name)
                    .textRole(role)
                    .foregroundStyle(color)
                    .lineLimit(lineLimit)
                    .contentShape(Rectangle())
                    .onTapGesture { draft = name }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Renames it")
                    .accessibilityAction { draft = name }
            }
        }
        .onAppear { take() }
        .onChange(of: store.naming) { _, _ in take() }
        .onChange(of: draft != nil) { _, now in editing = now }
        .onDisappear { editing = false }
    }

    private func commit() {
        guard let text = draft else { return }
        draft = nil
        store.rename(id, to: text)
    }

    /// Opens the field when the store asks for it, and clears the ask.
    private func take() {
        guard store.naming == id else { return }
        store.naming = nil
        draft = name
    }

    /// Selects the whole name in the field that just took focus, so typing replaces it: on the
    /// Mac its field editor, once the window has made it the first responder.
    private func selectAllText() {
        #if os(macOS)
        DispatchQueue.main.async {
            (NSApp.keyWindow?.firstResponder as? NSTextView)?.selectAll(nil)
        }
        #elseif os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
        #endif
    }
}
#endif
