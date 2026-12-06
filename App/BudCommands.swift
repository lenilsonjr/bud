#if os(macOS)
import AppKit
import SwiftUI
import BudKit

/// The Commands menu: every row of the table under its scope, with the key it answers to now,
/// so the system lists them and System Settings › Keyboard can rebind each by name. A bare key
/// (N, Space, Esc, an arrow) is a letter in any text field, so only a modified key stands as a
/// menu key equivalent; the rest are named alone and run from the menu. A row outside its scope
/// is greyed out. Only the rows of the face that is on are listed. A key recorded on the sheet reaches here through the store, which passes the
/// layout's changes on as its own.
struct BudCommands: Commands {
    @ObservedObject var store: BudStore
    @ObservedObject var flags: Flags

    var body: some Commands {
        // The canvas, Board, the Files tree, the Inbox and the lenses, kept behind a switch.
        CommandGroup(after: .sidebar) {
            Toggle("Classic views", isOn: $flags.classic)
        }
        // On the sidebar's face ⌘N makes a to-do where the window is, in New Window's place.
        CommandGroup(replacing: .newItem) {
            if store.dayFace {
                ForEach(Command.fileMenu(dayFace: true)) { command in item(command) }
            } else {
                Button("New Window") { NSApp.sendAction(#selector(NSResponder.newWindowForTab(_:)), to: nil, from: nil) }
                    .keyboardShortcut("n")
            }
        }
        CommandMenu("Commands") {
            ForEach(Command.menuScopes(dayFace: store.dayFace), id: \.self) { scope in
                Section(scope.rawValue) {
                    ForEach(Command.menu(in: scope, dayFace: store.dayFace)) { command in
                        item(command)
                    }
                }
            }
        }
    }

    /// A row's item, with its key when a modified one, and with none while the sheet records a
    /// key: a menu key equivalent, greyed out or not, is answered before any view hears it.
    private func item(_ command: Command) -> some View {
        let key = Keys.key(for: command.id)
        return Button(command.name) {
            // The row only opens Go anywhere; its key, answered in the window, also closes it.
            if command.id == .goAnywhere { store.openGoAnywhere() } else { store.perform(command.id) }
        }
            .disabled(!store.allows(command.id))
            .keyboardShortcut(key.hasModifiers && Keys.layout.recording == nil ? key.shortcut : nil)
    }
}
#endif
