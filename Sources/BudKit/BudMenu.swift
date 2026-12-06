#if canImport(SwiftUI)
import SwiftUI

/// The one menu for a bud, the system's own: a long press on touch and TV, a right click or
/// control click on the Mac. Its items and their order are `BudMenuModel.items`: Open (and Open
/// as file on the classic face, away from Files), Rename…, Choose an emoji… and Remove the emoji
/// (the day face, for a bud with a page), Close or Reopen, Today, Unschedule, Make a to-do, Add
/// inside…, Move earlier and Move later where the surface shows every sibling (the canvas and
/// the TV row), Move to…, Tag… (not on TV), Keep as template, Archive, then Trash. The hub
/// (Everything) has no menu.
///
/// Add inside…, Open and Rename… take closures where the surface has its own way (the TV plants
/// through its own sheet, the canvas opens the card in place, a list of to-dos renames in the
/// card); without them Add inside… raises the quick add modal for the bud, Open opens the bud's
/// page (as a file on the classic face) and Rename… opens the page with its title a field.
struct BudMenu: ViewModifier {
    let id: UUID
    @ObservedObject var store: BudStore
    var onAdd: (() -> Void)? = nil
    var onOpen: (() -> Void)? = nil
    /// Offers Move earlier and Move later: only where every sibling is on screen.
    var reorder = false
    /// Renames the bud in place, where the surface has its own name field for it.
    var onRename: (() -> Void)? = nil
    /// Offers Keep as template: where the menu offered it before the day face's rows had one.
    var template = true

    #if !os(tvOS)
    @State private var moving: Bud? = nil
    @State private var tagging: Bud? = nil
    @State private var choosing: Bud? = nil
    #endif

    func body(content: Content) -> some View {
        if id == rootID {
            content
        } else if reorder {
            // VoiceOver offers the same moves as rotor actions, without opening the menu.
            attach(content).accessibilityActions { BudShiftItems(id: id, store: store) }
        } else {
            attach(content)
        }
    }

    #if os(tvOS)
    private func attach(_ content: Content) -> some View {
        content.contextMenu {
            if let onAdd { Button("Add inside…", systemImage: "plus", action: onAdd) }
            if let onOpen { Button("Open", systemImage: "arrow.up.left.and.arrow.down.right", action: onOpen) }
            stateItem
            if reorder { BudShiftItems(id: id, store: store) }
            Divider()
            trashItem
        }
    }
    #else
    private func attach(_ content: Content) -> some View {
        content
            .contextMenu {
                BudMenuItems(
                    id: id, store: store, onAdd: onAdd, onOpen: onOpen, reorder: reorder, onRename: onRename,
                    template: template, onMove: { moving = store.tree.bud(id) }, onTag: { tagging = store.tree.bud(id) },
                    onEmoji: { choosing = store.tree.bud(id) }
                )
            }
            .popover(item: $choosing) { bud in
                AreaEmojiPicker(current: AreaRow(bud).emoji) { picked in
                    store.pickEmoji(bud.id, picked)
                    choosing = nil
                }
                #if os(iOS)
                .presentationCompactAdaptation(.popover)
                #endif
            }
            .sheet(item: $moving) { bud in MoveToPicker(store: store, bud: bud) }
            .sheet(item: $tagging) { bud in
                TagPicker(carried: bud.allTags, counts: store.tree.tagCounts()) { tag in
                    store.addTag(bud.id, tag)
                    tagging = nil
                }
                .padding(10)
                #if os(iOS)
                .presentationDetents([.medium])
                #endif
            }
    }
    #endif

    /// Close or Reopen for a to-do; Make a to-do for a note.
    @ViewBuilder private var stateItem: some View {
        BudStateItem(id: id, store: store)
    }

    private var trashItem: some View {
        Button("Trash", systemImage: "trash", role: .destructive) { store.trash(id) }
    }
}

/// Close or Reopen for a to-do; Make a to-do for a note.
struct BudStateItem: View {
    let id: UUID
    @ObservedObject var store: BudStore

    var body: some View {
        if let bud = store.tree.bud(id) {
            if bud.isTodo {
                Button(bud.isDone ? "Reopen" : "Close", systemImage: bud.isDone ? "circle" : "checkmark.circle") {
                    store.tick(id)
                }
            } else {
                Button("Make a to-do", systemImage: "checkmark.square") { store.makeTodo(id) }
            }
        }
    }
}

/// Move earlier and Move later: trade places with the sibling before or after, the reorder that
/// needs no drag (Reduce Motion, VoiceOver, the TV remote). Each shows only when there is one.
struct BudShiftItems: View {
    let id: UUID
    @ObservedObject var store: BudStore

    var body: some View {
        if store.tree.sibling(of: id, offset: -1) != nil {
            Button("Move earlier", systemImage: "arrow.backward") { store.shift(id, by: -1) }
        }
        if store.tree.sibling(of: id, offset: 1) != nil {
            Button("Move later", systemImage: "arrow.forward") { store.shift(id, by: 1) }
        }
    }
}

#if !os(tvOS)
/// The items of the bud menu, the same from a long press, a right click or a row's ⋯ button,
/// drawn from `BudMenuModel.items` in its order.
struct BudMenuItems: View {
    let id: UUID
    @ObservedObject var store: BudStore
    var onAdd: (() -> Void)? = nil
    var onOpen: (() -> Void)? = nil
    var reorder = false
    var onRename: (() -> Void)? = nil
    var template = true
    let onMove: () -> Void
    var onTag: (() -> Void)? = nil
    var onEmoji: (() -> Void)? = nil

    var body: some View {
        let place = BudMenuPlace(
            dayFace: store.dayFace, inFiles: store.surface == .files, renamesInPlace: onRename != nil, reorder: reorder,
            tags: onTag != nil, template: template)
        let items = BudMenuModel.items(
            for: id, in: store.tree, kind: store.pageKind(id), at: place, today: store.today, calendar: store.calendar)
        // Archive and Trash sit apart, below a line.
        let parting = items.first { $0 == .archive || $0 == .trash }
        ForEach(items, id: \.self) { item in
            if item == parting { Divider() }
            button(item)
        }
    }

    @ViewBuilder private func button(_ item: BudMenuItem) -> some View {
        switch item {
        case .open:
            Button("Open", systemImage: "arrow.up.left.and.arrow.down.right") {
                if let onOpen { onOpen() } else if store.dayFace { store.openPage(id) } else { store.openAsFile(id) }
            }
        case .openAsFile:
            Button("Open as file", systemImage: "doc.text") { store.openAsFile(id) }
        case .rename:
            Button("Rename…", systemImage: "pencil") {
                if let onRename { onRename() } else { store.rename(page: id) }
            }
        case .chooseEmoji:
            Button("Choose an emoji…", systemImage: "face.smiling") { onEmoji?() }
        case .removeEmoji:
            Button("Remove the emoji", systemImage: "xmark.circle") { store.pickEmoji(id, nil) }
        case .close:
            Button("Close", systemImage: "checkmark.circle") { store.tick(id) }
        case .reopen:
            Button("Reopen", systemImage: "circle") { store.tick(id) }
        case .today:
            // What a drag on Today does, for a phone, where a list and Today are never on screen
            // together.
            Button("Today", systemImage: "sun.max") { store.land(id, on: .today) }
        case .unschedule:
            // What dragging a block off the hours does.
            Button("Unschedule", systemImage: "clock.badge.xmark") { store.unschedule(id) }
        case .makeTodo:
            Button("Make a to-do", systemImage: "checkmark.square") { store.makeTodo(id) }
        case .addInside:
            Button("Add inside…", systemImage: "plus") {
                if let onAdd { onAdd() } else { store.modal = .add(parent: id) }
            }
        case .moveEarlier:
            Button("Move earlier", systemImage: "arrow.backward") { store.shift(id, by: -1) }
        case .moveLater:
            Button("Move later", systemImage: "arrow.forward") { store.shift(id, by: 1) }
        case .moveTo:
            Button("Move to…", systemImage: "arrow.turn.down.right", action: onMove)
        case .tag:
            Button("Tag…", systemImage: "number") { onTag?() }
        case .keepAsTemplate:
            Button("Keep as template", systemImage: "square.on.square.dashed") { store.keepAsTemplate(id) }
        case .archive:
            // What a drop on the Archive row does, with its dialog and its Undo.
            Button("Archive", systemImage: "archivebox") { store.fileInArchive(id) }
        case .trash:
            Button("Trash", systemImage: "trash", role: .destructive) { store.trash(id) }
        }
    }
}
#endif

extension View {
    /// Attaches the bud menu for `id`. See `BudMenu`.
    func budMenu(
        _ id: UUID, store: BudStore, onAdd: (() -> Void)? = nil, onOpen: (() -> Void)? = nil, reorder: Bool = false,
        onRename: (() -> Void)? = nil, template: Bool = true
    ) -> some View {
        modifier(BudMenu(
            id: id, store: store, onAdd: onAdd, onOpen: onOpen, reorder: reorder, onRename: onRename, template: template))
    }

    /// The bud menu where a row may carry no bud, or a surface no store: a calendar's event, a
    /// picture's read-only column. Nothing is attached then.
    func budMenu(ifAny id: UUID?, store: BudStore?) -> some View {
        modifier(MaybeBudMenu(id: id, store: store))
    }
}
/// `budMenu(ifAny:store:)`: the day face's menu, without Keep as template, when there is a bud
/// and a store.
private struct MaybeBudMenu: ViewModifier {
    let id: UUID?
    let store: BudStore?

    func body(content: Content) -> some View {
        if let id, let store {
            content.budMenu(id, store: store, template: false)
        } else {
            content
        }
    }
}
#endif
