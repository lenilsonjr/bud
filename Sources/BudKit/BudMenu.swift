#if canImport(SwiftUI)
import SwiftUI

/// The one menu for a bud, the system's own: a long press on touch and TV, a right click or
/// control click on the Mac. Its items and their order are `BudMenuModel.items`: Open (and Open
/// to-do on a block made for a thing, Open as file on the classic face, away from Files),
/// Rename…, Choose an emoji… and Remove the emoji
/// (the day face, for a bud with a page), Close or Reopen, Today, Unschedule, Move to tomorrow (a
/// to-do's block on the hours), Make a to-do, Add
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
    /// A to-do's block on the hours, which offers Move to tomorrow.
    var block = false
    /// A row of a list that answers the ring's keys: the lines for its keys.
    var ring: RingMenu? = nil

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
            // Move to…, Tag… and Choose an emoji… open on the window's one modal card, so a row
            // holds no presenter of its own.
            .contextMenu {
                BudMenuItems(
                    id: id, store: store, onAdd: onAdd, onOpen: onOpen, reorder: reorder, onRename: onRename,
                    template: template, block: block, onMove: { store.modal = .moveTo(id: id) }, onTag: { store.modal = .tag(id: id) },
                    onEmoji: { store.modal = .emoji(id: id) }, ring: ring
                )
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

/// What a row of a list that answers the ring's keys does from the menu lines for those keys:
/// the same as ⌘N, ⇧⌘N, ⌘S, ⇧⌘D, ⌘↑ and ⌘↓ on the ringed line.
struct RingMenu {
    let addAfter: () -> Void
    let addInside: () -> Void
    let pick: (TodoCardPart.Kind) -> Void
    /// Which way the line can move on its level, so the menu offers only those.
    let moves: BudMenuPlace.RingMoves
    /// Moves the line by an offset, as ⌘↑ and ⌘↓ do.
    let move: (Int) -> Void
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
    var block = false
    let onMove: () -> Void
    var onTag: (() -> Void)? = nil
    var onEmoji: (() -> Void)? = nil
    var ring: RingMenu? = nil

    var body: some View {
        let made = block ? store.tree.madeTime(for: id) : nil
        let place = BudMenuPlace(
            dayFace: store.dayFace, inFiles: store.surface == .files, renamesInPlace: onRename != nil, reorder: reorder,
            tags: onTag != nil, template: template, block: block, made: made, ringKeys: ring != nil,
            ringMoves: ring?.moves)
        let items = BudMenuModel.items(
            for: id, in: store.tree, kind: store.pageKind(id), at: place, today: store.today, calendar: store.calendar)
        MenuButtons(items: items, perform: { perform($0, made: made) }) { item in
            BudMenuModel.command(for: item, dayFace: store.dayFace, ringKeys: place.ringKeys).map { store.keys.key(for: $0) }
        }
    }

    /// The bud's own Open, which a block made for a thing calls Open to-do.
    private func openTodo() {
        if let onOpen { onOpen() } else if store.dayFace { store.openPage(id) } else { store.openAsFile(id) }
    }

    /// What an item does; the Archive's menu runs the bud menu's items through it too. `made`
    /// is what a block made for a thing links to, which its Open opens.
    func perform(_ item: BudMenuItem, made: TimeFor? = nil) {
        switch item {
        case .open:
            if let made { store.open(made) } else { openTodo() }
        case .openTodo: openTodo()
        case .openAsFile: store.openAsFile(id)
        case .rename:
            if let onRename { onRename() } else { store.rename(page: id) }
        case .chooseEmoji: onEmoji?()
        case .removeEmoji: store.pickEmoji(id, nil)
        case .close, .reopen: store.tick(id)
        // What a drag on Today does, for a phone, where a list and Today are never on screen
        // together.
        case .today: store.land(id, on: .today)
        // What dragging a block off the hours does.
        case .unschedule: store.unschedule(id)
        case .moveToTomorrow: store.moveToTomorrow(id)
        case .when: ring?.pick(.when)
        case .deadline: ring?.pick(.deadline)
        case .makeTodo: store.makeTodo(id)
        case .addAfter: ring?.addAfter()
        case .addInside:
            if let onAdd { onAdd() } else { store.modal = .add(parent: id) }
        case .addTodoInside:
            if let ring { ring.addInside() } else { store.modal = .add(parent: id) }
        case .newProject: store.addProject(under: id)
        case .moveEarlier:
            if let ring { ring.move(-1) } else { store.shift(id, by: -1) }
        case .moveLater:
            if let ring { ring.move(1) } else { store.shift(id, by: 1) }
        case .moveTo: onMove()
        case .tag: onTag?()
        case .keepAsTemplate: store.keepAsTemplate(id)
        // What a drop on the Archive row does, with its dialog and its Undo.
        case .archive: store.fileInArchive(id)
        case .trash: store.trash(id)
        }
    }
}
#endif

#if !os(tvOS)
/// A menu's buttons from the shared table: each item's words and symbol, Trash in the
/// destructive role, and a line before the group `MenuLayout` sets apart. The bud menu and a
/// file's menu both draw through it. On the Mac an item with a key shows it at the right; the
/// key works there only while the menu is open, as the list answers to it on its own.
struct MenuButtons<Item: MenuLabeled>: View {
    let rows: [MenuRow<Item>]
    let perform: (Item) -> Void
    /// The key an item shows beside it, where it has one.
    var shortcut: (Item) -> Key? = { _ in nil }

    init(items: [Item], perform: @escaping (Item) -> Void, shortcut: @escaping (Item) -> Key? = { _ in nil }) {
        self.init(rows: MenuLayout.rows(items), perform: perform, shortcut: shortcut)
    }

    /// Rows laid out by the menu's own rule.
    init(rows: [MenuRow<Item>], perform: @escaping (Item) -> Void, shortcut: @escaping (Item) -> Key? = { _ in nil }) {
        self.rows = rows
        self.perform = perform
        self.shortcut = shortcut
    }

    var body: some View {
        ForEach(rows, id: \.item) { row in
            if row.dividerBefore { Divider() }
            button(row.item)
        }
    }

    @ViewBuilder private func button(_ item: Item) -> some View {
        let plain = Button(item.label.title, systemImage: item.label.symbol, role: item.destructive ? .destructive : nil) {
            perform(item)
        }
        #if os(macOS)
        if let key = shortcut(item) {
            plain.keyboardShortcut(key.shortcut)
        } else {
            plain
        }
        #else
        plain
        #endif
    }
}
#endif

extension View {
    /// Attaches the bud menu for `id`. See `BudMenu`.
    func budMenu(
        _ id: UUID, store: BudStore, onAdd: (() -> Void)? = nil, onOpen: (() -> Void)? = nil, reorder: Bool = false,
        onRename: (() -> Void)? = nil, template: Bool = true, block: Bool = false, ring: RingMenu? = nil
    ) -> some View {
        modifier(BudMenu(
            id: id, store: store, onAdd: onAdd, onOpen: onOpen, reorder: reorder, onRename: onRename, template: template,
            block: block, ring: ring))
    }

    /// The bud menu where a row may carry no bud, or a surface no store: a calendar's event, a
    /// picture's read-only column. Nothing is attached then. `block` says the row is a to-do's
    /// block on the hours, which offers Move to tomorrow.
    func budMenu(ifAny id: UUID?, store: BudStore?, block: Bool = false) -> some View {
        modifier(MaybeBudMenu(id: id, store: store, block: block))
    }
}
/// `budMenu(ifAny:store:)`: the day face's menu, without Keep as template, when there is a bud
/// and a store.
private struct MaybeBudMenu: ViewModifier {
    let id: UUID?
    let store: BudStore?
    var block = false

    func body(content: Content) -> some View {
        if let id, let store {
            content.budMenu(id, store: store, template: false, block: block)
        } else {
            content
        }
    }
}
#endif
