#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The last line of a list of to-dos, an empty box and the field: Return adds what is typed
/// through `add`, a pasted known link first waiting for its title, and the line keeps the
/// keyboard for the next one. ⌘N's ask, `wantsKeys`, holds until the line, maybe just come in,
/// has the keyboard. `refuses` is read as Return is pressed, before anything is taken: true
/// leaves the line as it is, the page saying why. Esc leaves the line and runs `onLeave`, which
/// hands the keyboard back to the list.
struct TodoAddLine: View {
    let placeholder: String
    let id: String
    @Binding var wantsKeys: Bool
    var refuses: () -> Bool = { false }
    var onLeave: () -> Void = {}
    /// Adds the title with the link it carries; nil when nothing was added, and the line keeps it.
    let add: (_ title: String, _ link: URL?) -> Bud?

    @State private var line = LinkLine()
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Theme.lineStrong, lineWidth: 1.5)
                .frame(width: 18, height: 18)
            LinkLineField(line: $line, placeholder: placeholder, focus: $focused, id: id)
                #if os(macOS)
                .onExitCommand(perform: leave)
                #else
                .onKeyPress(.escape) {
                    leave()
                    return .handled
                }
                #endif
                .onSubmit {
                    submit()
                    // A link waiting for its title, or the next to-do: the line keeps the keyboard.
                    DispatchQueue.main.async { focused = true }
                }
                .background { if wantsKeys { Color.clear.takesKeyboard($focused) } }
        }
        .onChange(of: focused) { _, now in if now { wantsKeys = false } }
    }

    private func leave() {
        focused = false
        onLeave()
    }

    private func submit() {
        guard line.hasText, !refuses(), let typed = line.take() else { return }
        if add(typed.title, typed.link) != nil { line.planted() }
    }
}
#endif
