#if canImport(SwiftUI) && !os(tvOS)
import Combine
import SwiftUI
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import QuickLook
#endif

/// The whole app. On the Mac and the iPad, the sidebar and the page its row opens; on the
/// iPhone, the rows, each pushing its page; with `Flags.classic`, the bar across the top and the
/// view it switches to below it.
public struct BudRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store: BudStore
    @ObservedObject private var flags: Flags
    /// Whether captures made outside the window land in this store. Only a window with a store
    /// of its own asks for it; an app whose windows share one store listens once for it.
    private let listensForCaptures: Bool
    /// This window's place among the windows that listen for captures.
    @State private var listener: UUID?
    #if os(iOS)
    /// Whether the iPhone shows the rows rather than a page over them, kept here so a turn of the
    /// iPad that brings the iPhone's layout back finds the same page.
    @State private var phoneAtRows = true
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    #else
    @Environment(\.compact) private var compact
    #endif

    @MainActor public init(fileURL: URL? = BudStore.defaultFile) {
        _store = StateObject(wrappedValue: BudStore(fileURL: fileURL))
        flags = Flags.shared
        listensForCaptures = true
    }

    /// A store the caller already holds: the app's, over the vault on disk, or one for pictures.
    /// A picture brings choices of its own, so the person's appearance never reaches it.
    @MainActor public init(store: BudStore, flags: Flags = .shared, listensForCaptures: Bool = false) {
        _store = StateObject(wrappedValue: store)
        self.flags = flags
        self.listensForCaptures = listensForCaptures
    }

    public var body: some View {
        VStack(spacing: 0) {
            if dayFace {
                #if os(iOS)
                if compact { PhoneDayFace(store: store, atRows: $phoneAtRows) } else { DayFace(store: store) }
                #else
                // The window hides its title bar: the page bar and the sidebar's header take its
                // room, the window's controls inside the bar's height.
                DayFace(store: store).ignoresSafeArea(.container, edges: .top)
                #endif
            } else {
                TopBar(store: store, onAdd: { store.perform(.capture) }, onSearch: { store.openGoAnywhere() })
                surface
            }
        }
        .overlay { if store.searching && !compact { palette } }
        .sheet(isPresented: Binding(get: { store.searching && compact }, set: { store.searching = $0 })) { paletteSheet }
        .overlay(alignment: .bottomTrailing) { helpButton }
        .overlay { ModalHost(store: store) }
        #if os(iOS)
        // A file a to-do links to, opened from its row, its card or its block's Open.
        .quickLookPreview($store.previewing)
        #endif
        // Above the modal too, so a toast from a dialog shows while Settings still covers the window.
        .overlay(alignment: .bottom) {
            ToastView(center: store.toasts, keys: store.keys)
                .padding(12)
                .animation(.spring(duration: 0.4, bounce: 0.2), value: store.toasts.current?.id)
        }
        .background(Theme.window.ignoresSafeArea())
        .background {
            // The window's keys, drawn nowhere: Go anywhere, the switch between the views, and
            // the shortcuts sheet. They lose their keys while the sheet records one, so the
            // recorder hears it.
            Group {
                Button("") { store.perform(.goAnywhere) }
                    .keyboardShortcut(windowKey(.goAnywhere))
                // The views wait behind the flag; the sidebar has keys of its own.
                ForEach(Surface.allCases.filter { _ in !dayFace }, id: \.self) { view in
                    Button("") { store.perform(view.command) }
                        .keyboardShortcut(windowKey(view.command))
                }
                if dayFace {
                    ForEach(Self.dayKeys, id: \.self) { id in
                        Button("") { store.perform(id) }
                            .keyboardShortcut(windowKey(id))
                    }
                    // ⌘5 and the digits after it open the areas in order.
                    let count = store.tree.children(of: rootID).filter { !$0.isDone }.count
                    let areas = DayKeys.areaKeys(first: store.keys.key(for: .firstArea), count: count)
                    ForEach(Array(areas.enumerated()), id: \.offset) { index, key in
                        Button("") { store.showRow(number: DayKeys.firstAreaNumber + index) }
                            .keyboardShortcut(store.keys.recording == nil ? key.shortcut : nil)
                    }
                }
                Button("") { store.perform(.shortcuts) }
                    .keyboardShortcut(windowKey(.shortcuts))
            }
            .opacity(0)
        }
        .textRole(.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.leaf)
        .preferredColorScheme(flags.appearance.colorScheme)
        .environmentObject(flags)
        .environment(\.compact, compact)
        // Every keycap and key binding in the window reads the store's layout.
        .environment(\.keys, store.keys)
        // A button or a pull only ever opens Go anywhere: the key is what closes it again.
        .environment(\.goAnywhere, { store.openGoAnywhere() })
        // The devices start once for the window, whichever face it shows.
        .task { await store.devices.start() }
        .onAppear { store.dayFace = dayFace }
        .onChange(of: dayFace) { _, now in store.dayFace = now }
        .onAppear {
            guard listensForCaptures, listener == nil else { return }
            // The store itself, not this view, which may be gone by the time a line comes.
            let store = store
            listener = CaptureRelay.shared.listen { line in store.capture(line) }
        }
        .onDisappear {
            if let listener { CaptureRelay.shared.stopListening(listener) }
            listener = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: BudStore.freshStartRequested)) { note in
            store.freshStart(sample: note.userInfo?["sample"] as? Bool ?? false)
        }
        // The day moves on at midnight, edits or not: on the day's change, on waking, which
        // the day's change does not cover, and when the window comes back.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            store.dayChanged()
        }
        #if os(macOS)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).receive(on: RunLoop.main)) { _ in
            store.dayChanged()
        }
        #endif
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.dayChanged() }
        }
        #if os(iOS)
        // A widget's link. A link inside a document's text is that view's own and never
        // reaches here.
        .onOpenURL { url in
            if let link = DeepLink(url) { follow(link) }
        }
        #endif
    }

    #if os(iOS)
    /// Opens what a widget's link names: Today, the Inbox, the Inbox's add line with the
    /// keyboard up, as ⌘N there does, or a bud.
    private func follow(_ link: DeepLink) {
        store.modal = nil
        store.searching = false
        switch link {
        case .today: store.show(.today)
        case .inbox: store.show(.inbox)
        case .inboxAdd:
            store.show(.inbox)
            // The Inbox page hears ⌘N once it is up: on the iPhone it is pushed first.
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                if store.newTodoTarget == .inboxLine { store.perform(.newTodo) }
            }
        case .bud(let id): _ = store.open(.bud(id))
        }
    }
    #endif

    /// Whether the window is the sidebar's: on the Mac at a full width, and on the iPhone and the
    /// iPad, unless the classic views are asked for.
    private var dayFace: Bool {
        #if os(macOS)
        return !flags.classic && !compact
        #else
        return !flags.classic
        #endif
    }

    /// The sidebar's window keys: New to-do, the views, and on the iPad Capture, which the Mac
    /// registers system-wide instead. ⌥↑ and ⌥↓ are the day face's own, so a text field keeps them.
    private static var dayKeys: [Command.ID] {
        var ids: [Command.ID] = [.newTodo, .today, .inbox, .dayCalendar, .projects]
        #if os(iOS)
        ids.append(.capture)
        #endif
        return ids
    }

    /// A window key's shortcut, or none while the shortcuts sheet records a key.
    private func windowKey(_ id: Command.ID) -> KeyboardShortcut? {
        store.keys.recording == nil ? store.keys.key(for: id).shortcut : nil
    }

    /// The help button at the bottom right of the window, on the Mac only: the sheet under it
    /// still opens on its key anywhere a keyboard is. It goes while Go anywhere is up, since the
    /// palette's dim would leave it clickable.
    @ViewBuilder private var helpButton: some View {
        #if os(macOS)
        if !store.searching {
            HelpButton { store.perform(.shortcuts) }
                .padding(16)
        }
        #endif
    }

    @ViewBuilder private var surface: some View {
        switch store.surface {
        case .canvas:
            OrbitCanvas(store: store)
        case .files:
            FilesView(store: store)
        case .board:
            BoardView(store: store)
        case .calendar:
            CalendarView(store: store)
        }
    }

    /// Go anywhere on a phone: a sheet from the bottom with the keyboard up, half the screen or
    /// the whole of it, as the third iPhone frame; a pull down dismisses it.
    private var paletteSheet: some View {
        CommandPalette(store: store, inSheet: true) { store.searching = false }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Theme.raised)
    }

    /// Go anywhere over the whole view; a click on the dim closes it. Esc closes it whatever
    /// inside has the keyboard or none does, as the window's keys answer theirs, except while a
    /// sheet is over it: that Esc is the sheet's.
    private var palette: some View {
        ZStack(alignment: .top) {
            Theme.shadowStrong
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { store.searching = false }
            CommandPalette(store: store) { store.searching = false }
                .padding(.horizontal, compact ? 12 : 0)
                .padding(.top, compact ? 8 : 72)
        }
        .background {
            Button("") { store.searching = false }
                .keyboardShortcut(store.modal == nil ? windowKey(.close) : nil)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .transition(.opacity)
    }
}
#endif
