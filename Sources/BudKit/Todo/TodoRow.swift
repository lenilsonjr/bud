#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// One to-do in a list: checkbox, title, its marks and tags, and on the right its area, time and
/// deadline. A part with no value is not drawn. The same row serves every depth. A note, as a
/// capture in the Inbox is, keeps the box's room and draws none.
struct TodoRow: View {
    let parts: TodoRowParts
    var depth: Int = 0
    var unfolded: Bool = false
    var onCheck: () -> Void = {}
    var onOpen: () -> Void = {}
    var onCount: () -> Void = {}
    /// Opens what the to-do links to in the vault, `BudStore.open`.
    var onLink: (TimeFor) -> Void = { _ in }
    /// Whether the title is a field in the row, by ⌘E or for a to-do just made by a key.
    var editing = false
    /// The field is left: the name typed on Return or a click away, nil on Esc, then the
    /// title as the field held it.
    var onEdited: (String?, String) -> Void = { _, _ in }

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 10) {
            if parts.todo {
                TodoCheckbox(done: parts.done, action: onCheck)
            } else {
                Color.clear.frame(width: 18, height: 18)
            }
            HStack(spacing: 10) {
                if editing {
                    RowTitleField(title: parts.title, done: parts.done, onEdited: onEdited)
                } else {
                    Text(parts.title)
                        .textRole(.body)
                        .foregroundStyle(parts.done ? Theme.text3 : Theme.text)
                        .lineLimit(1)
                }
                if parts.hasNote {
                    Image(systemName: "doc.text")
                        .foregroundStyle(Theme.text3)
                        .accessibilityLabel("Has a note")
                }
                if let count = parts.count {
                    Button(action: onCount) {
                        HStack(spacing: 4) {
                            Image(systemName: "checklist")
                            Text(count).textRole(.mono)
                            Image(systemName: unfolded ? "chevron.down" : "chevron.right")
                                .imageScale(.small)
                        }
                        .foregroundStyle(Theme.text3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(count) to-dos inside")
                }
                if let vault = parts.vault {
                    VaultLinkButton(link: vault, open: onLink)
                }
                if let link = parts.link, let linked = parts.linked, let shown = linked.shown {
                    // Opens the item in the browser; nothing is asked of or sent to the service.
                    Button { openURL(link) } label: { LinkedItemChip(item: linked, shown: shown) }
                        .buttonStyle(.plain)
                } else if let link = parts.link, let host = parts.host {
                    Button { openURL(link) } label: {
                        Label(host, systemImage: "arrow.up.right")
                            .labelStyle(TodoMarkLabel())
                            .foregroundStyle(Theme.text3)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(parts.tags, id: \.self) { TodoTag(text: $0) }
            }
            .contentShape(Rectangle())
            .onTapGesture { if !editing { onOpen() } }
            Spacer(minLength: 12)
            TodoRowTrail(parts: parts)
        }
        .padding(.leading, CGFloat(depth) * 36)
        .padding(.vertical, 6)
        .budDraggable(parts.id)
    }
}

/// A row's title as a field, in the row's own type: Return or a click away keeps the name
/// typed, Esc the one it had. It says once that it is left, whichever way.
private struct RowTitleField: View {
    let title: String
    let done: Bool
    let onEdited: (String?, String) -> Void

    @State private var draft: String?
    @State private var left = false

    var body: some View {
        NameField(
            text: Binding(get: { draft ?? title }, set: { draft = $0 }), role: .body,
            color: done ? Theme.text3 : Theme.text,
            onCommit: { leave(draft ?? title) }, onCancel: { leave(nil) })
    }

    private func leave(_ name: String?) {
        guard !left else { return }
        left = true
        onEdited(name, draft ?? title)
    }
}

/// The right of a row: area, time and deadline.
struct TodoRowTrail: View {
    let parts: TodoRowParts

    var body: some View {
        HStack(spacing: 14) {
            if let area = parts.shownArea {
                HStack(spacing: 5) {
                    BudMarkView(mark: area.mark, tint: Theme.text3).imageScale(.small)
                    Text(area.name).lineLimit(1)
                }
                .textRole(.label)
                .foregroundStyle(Theme.text3)
                .accessibilityElement(children: .combine)
            }
            if let time = parts.time {
                Text(time).textRole(.mono).foregroundStyle(Theme.text2)
            }
            if let deadline = parts.deadline {
                Label(deadline.text, systemImage: "flag")
                    .labelStyle(TodoMarkLabel())
                    .foregroundStyle(TodoDeadlineInk.color(deadline.tone))
            }
        }
    }
}

enum TodoDeadlineInk {
    static func color(_ tone: DeadlineText.Tone) -> Color {
        switch tone {
        case .plain: return Theme.text2
        case .attention: return Theme.pistil
        case .danger: return Theme.rose
        }
    }
}

/// An icon and its text, close together, in the row's label type.
struct TodoMarkLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small)
            configuration.title.textRole(.label)
        }
    }
}

/// A linked item in a row: the service's mark and the item's id, "PR #482", on a soft chip.
struct LinkedItemChip: View {
    let item: LinkedItem
    let shown: String

    var body: some View {
        HStack(spacing: 5) {
            LinkedItemMark(service: item.service)
            Text(shown).textRole(.mono).foregroundStyle(Theme.text2)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.service.name) \(shown)")
    }
}

/// The stand-in for a service's mark, before a linked item or a saved list on that service.
struct LinkedItemMark: View {
    let service: LinkedItem.Service

    var body: some View {
        Image(systemName: service.symbol)
            .imageScale(.small)
            .foregroundStyle(Theme.text2)
            .accessibilityLabel(service.name)
    }
}

/// A to-do's link to something in the vault: the thing's emoji or kind symbol and its title, or
/// a file's name. A click opens it, `BudStore.open`; a link that leads nowhere is its path,
/// greyed, and does nothing.
struct VaultLinkButton: View {
    let link: TodoVaultLink
    let open: (TimeFor) -> Void
    /// The row's label type, or the card's body type for its link line.
    var role: TextRole = .label

    var body: some View {
        if let opens = link.opens {
            Button { open(opens) } label: { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 4) {
            if let emoji = link.emoji {
                Text(emoji).textRole(role)
            } else {
                Image(systemName: link.symbol).imageScale(.small)
            }
            Text(link.title).textRole(role).lineLimit(1)
        }
        .foregroundStyle(link.landing == nil ? Theme.text3 : Theme.text2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(link.title)
    }
}

/// The round-cornered box of a to-do; a click checks or unchecks it.
struct TodoCheckbox: View {
    let done: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Theme.leafFill.opacity(done ? 1 : 0))
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(done ? Theme.leafFill : Theme.lineStrong, lineWidth: 1.5)
                if done {
                    Image(systemName: "checkmark")
                        .font(Theme.font(TextStyle(typeface: .text, size: 10, weight: 700)))
                        .foregroundStyle(Theme.onLeaf)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(done ? "Done" : "Open")
    }
}

/// A tag as an outlined capsule.
struct TodoTag: View {
    let text: String

    var body: some View {
        Text(text)
            .textRole(.caption)
            .foregroundStyle(Theme.text2)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(Theme.lineStrong, lineWidth: 1))
    }
}

/// A to-do open in place: title, note and the to-dos inside, then the row of icons that carries
/// When, Deadline, tags, area, link and repeat. The to-dos inside are a list of their own: a
/// count unfolds one level down, a title goes inside, in this card's place. With a store, a
/// click on the title makes it a field, and so does Rename from the menu: Return or leaving it
/// renames, Escape leaves the name as it was. A click on the rest of the header closes the card.
struct TodoCard: View {
    let bud: Bud
    let lookup: TodoLookup
    let now: Date
    @ObservedObject var focus: TodoFocus
    var onCheck: (UUID) -> Void = { _ in }
    /// The store the row of icons and the title write to; without one the card only shows.
    var store: BudStore?

    /// The title as it is typed over, while it is a field; nil while it is not.
    @State private var draft: String?

    var body: some View {
        let row = TodoRowParts(bud, in: lookup, mixesAreas: false, now: now)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                // A note keeps the box's room, so its title stays where its row had it.
                if bud.isTodo {
                    TodoCheckbox(done: bud.isDone) { onCheck(bud.id) }
                } else {
                    Color.clear.frame(width: 18, height: 18)
                }
                title
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            // The rest of the header closes the card; the box and the title keep their own
            // clicks, and the field all of its own while the name is typed.
            .gesture(TapGesture().onEnded { focus.close() }, including: draft == nil ? .all : .subviews)
            Group {
                // A link alone on its line is drawn as the thing it opens, the rest as the note.
                if let vault = row.vault, vault.line != nil {
                    VaultLinkButton(link: vault, open: { _ = store?.open($0) }, role: .body)
                }
                if let note = TodoText.note(lookup.note(of: bud.id), without: row.vault?.line) {
                    RenderedBody(source: note, tree: lookup.tree) { _ = store?.open(.bud($0)) }
                }
                let lines = TodoLine.lines(lookup.inside(bud.id).map(\.id), under: bud.id, in: lookup, unfolded: focus.unfolded)
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            TodoRow(
                                parts: TodoRowParts(line.bud, in: lookup, mixesAreas: false, now: now),
                                depth: line.depth,
                                unfolded: line.unfolded,
                                onCheck: { onCheck(line.bud.id) },
                                onOpen: { focus.goInside(line.bud.id) },
                                onCount: { line.depth == 0 ? focus.toggleFold(line.id) : focus.goInside(line.bud.id) },
                                onLink: { _ = store?.open($0) }
                            )
                        }
                    }
                }
                TodoCardIcons(
                    parts: TodoCardPart.parts(for: bud, row: row, now: now, repeats: store?.repeatRule(of: bud.id)), bud: bud,
                    area: row.area?.id, store: store,
                    asked: focus.asking?.bud == bud.id ? focus.asking?.kind : nil, onAsked: { focus.asking = nil })
            }
            .padding(.leading, 28)
        }
        .padding(16)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
        .shadow(color: Theme.shadow, radius: 8, y: 2)
        .onAppear { take() }
        .onChange(of: focus.renaming) { _, _ in take() }
        // The card shows another to-do: a name typed for the one before is kept, on that one.
        .onChange(of: bud.id) { old, _ in commit(on: old) }
    }

    /// The title, or the field it becomes.
    @ViewBuilder private var title: some View {
        if draft != nil {
            // The to-do it was opened for, so a commit as the card goes away renames that one.
            let id = bud.id
            NameField(
                text: Binding(get: { draft ?? "" }, set: { draft = $0 }), role: .heading,
                onCommit: { commit(on: id) }, onCancel: { cancel(on: id) })
        } else {
            Text(AreaRow(bud).shown)
                .textRole(.heading)
                .foregroundStyle(bud.isDone ? Theme.text3 : Theme.text)
                .contentShape(Rectangle())
                .onTapGesture { if store != nil { draft = AreaRow(bud).shown } else { focus.close() } }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(store != nil ? "Renames it" : "")
        }
    }

    /// Opens the field when Rename asks for this card's to-do, and clears the ask.
    private func take() {
        guard store != nil, focus.renaming == bud.id else { return }
        focus.renaming = nil
        draft = AreaRow(bud).shown
    }

    /// Renames the to-do from the field: an empty name, or the one it shows, changes nothing.
    private func commit(on id: UUID? = nil) {
        guard let text = draft else { return }
        draft = nil
        let named = id ?? bud.id
        _ = focus.leave(named, name: text, draft: text)
        store?.rename(named, to: text)
    }

    /// Esc in the field: the name stays as it was. A to-do just made by a key and left so goes
    /// again: without a trace when its title was emptied, else to the Trash with Undo.
    private func cancel(on id: UUID) {
        let typed = draft ?? ""
        draft = nil
        guard let store else { return }
        switch focus.leave(id, name: nil, draft: typed) {
        case .keep:
            break
        case .remove:
            focus.close()
            store.remove(id)
        case .trash:
            focus.close()
            store.trash(id)
        }
    }
}

/// The one row of icons on an open to-do. A set part shows its value beside its icon, an unset
/// one only the icon; a click on either opens its picker.
struct TodoCardIcons: View {
    let parts: [TodoCardPart]
    var bud: Bud?
    var area: UUID?
    var store: BudStore?
    /// The picker a key asked for, ⌘S or ⇧⌘D: it opens once the card is up, and `onAsked`
    /// clears the ask.
    var asked: TodoCardPart.Kind? = nil
    var onAsked: () -> Void = {}
    /// The part whose picker is open; a picture sets it to light the part as it would be.
    @State var picking: TodoCardPart.Kind? = nil
    @Environment(\.stillPicture) private var still

    var body: some View {
        HStack(spacing: 12) {
            ForEach(parts) { part in
                if let bud, let store {
                    Button { picking = part.kind } label: { label(part) }
                        .buttonStyle(.plain)
                        .popover(isPresented: still ? .constant(false) : opened(part.kind), arrowEdge: .bottom) {
                            TodoCardPicker(kind: part.kind, bud: bud, area: area, store: store) { picking = nil }
                                .presentationCompactAdaptation(.popover)
                        }
                } else {
                    label(part)
                }
            }
        }
        .onAppear(perform: takeAsk)
        .onChange(of: asked) { _, _ in takeAsk() }
    }

    /// Opens the picker a key asked for, a beat after the card comes up so the popover has its
    /// part to stand on.
    private func takeAsk() {
        guard let asked, bud != nil, store != nil else { return }
        onAsked()
        DispatchQueue.main.async { picking = asked }
    }

    private func opened(_ kind: TodoCardPart.Kind) -> Binding<Bool> {
        Binding(get: { picking == kind }, set: { if !$0, picking == kind { picking = nil } })
    }

    private func label(_ part: TodoCardPart) -> some View {
        HStack(spacing: 5) {
            Image(systemName: Self.icon(part.kind)).imageScale(.small)
            if let value = part.value {
                Text(value).textRole(.label).lineLimit(1)
            }
        }
        .foregroundStyle(part.value == nil ? Theme.text3 : Theme.text)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(picking == part.kind ? Theme.leafSoft : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.name(part.kind) + (part.value.map { ": \($0)" } ?? ""))
    }

    static func icon(_ kind: TodoCardPart.Kind) -> String {
        switch kind {
        case .when: return "calendar"
        case .deadline: return "flag"
        case .tags: return "tag"
        case .area: return PageKind.area.symbol
        case .link: return "arrow.up.right"
        case .repeats: return "repeat"
        }
    }

    static func name(_ kind: TodoCardPart.Kind) -> String {
        switch kind {
        case .when: return "When"
        case .deadline: return "Deadline"
        case .tags: return "Tags"
        case .area: return "Area"
        case .link: return "Link"
        case .repeats: return "Repeat"
        }
    }
}

/// A line of a list that drags among the lines at the top of it, where the list reorders.
private struct LineReorder: ViewModifier {
    let on: Bool
    let id: UUID
    let section: [UUID]
    let store: BudStore
    let page: UUID?

    func body(content: Content) -> some View {
        if on {
            content.reorderDrop(id, in: section, store: store, page: page)
        } else {
            content
        }
    }
}

/// A list of to-dos wired to the store: a click on the box checks it (a linked to-do one level
/// down is its target, so the target is checked), a click on the title opens it in place, or as
/// its page when it has to-dos inside, and a
/// click on the count unfolds the to-dos inside one level down. The list takes the keyboard:
/// ↑ and ↓ move a ring over the lines, ↩ opens the ringed one, Esc closes its card, Space checks
/// it and ⌘⌫ trashes it; a right click brings the bud menu. A list with `ringKeys`, as every page's is,
/// answers the rest of the ring's keys too: Esc with no card lets the ring go, ⇧⌘N adds a to-do
/// inside, ⌘↑ and ⌘↓ move the line, ⌘T plans it for today, ⌘S and ⇧⌘D open its When and
/// Deadline, ⇧⌘M its Move to… and ⌘E makes its title a field; Left from's lines above it share
/// the ring. A key it has no use for goes on to the page around it.
struct TodoList: View {
    @ObservedObject var store: BudStore
    @ObservedObject var focus: TodoFocus
    let ids: [UUID]
    var mixesAreas: Bool = false
    /// Whether the list takes the keyboard as it shows, for a page whose list is its own.
    var takesKeys: Bool = false
    /// Whether the list leaves the keyboard alone, as while its page's title is typed: it takes
    /// no focus, from showing or from a line ringed outside, until this goes back to false.
    var paused: Bool = false
    /// Whether the list answers the ring's whole table of keys and offers a menu line for each.
    var ringKeys: Bool = false
    /// Whether the list orders its own top level, as Today's by time and age: ⌘↑ and ⌘↓ move
    /// only the lines under an unfolded to-do there.
    var sortedTop: Bool = false
    /// The Left from to-dos above the list, in their order, which the ring steps through first.
    var leftFrom: [UUID] = []
    /// What a key does on a ringed Left from line: its Today, File or Drop.
    var onLeftFrom: (DayKeys.LeftFromAction, UUID) -> Void = { _, _ in }
    /// Whether other lists on the page share this one's ring, as the To-dos view's groups do:
    /// only the list that holds the ringed line takes the keyboard then.
    var shared: Bool = false
    /// Whether ⇧⌘N on a to-do at the top that has none inside opens it as its project's page,
    /// the new one ringed there with its title a field, as an area's list does, where projects
    /// are listed apart.
    var opensNewProjects: Bool = false
    /// Whether a to-do checked done leaves the list, as on an area's page: Space moves the ring
    /// on first, as ⌘⌫ does.
    var leavesWhenDone: Bool = false
    /// ↑ or ↓ on the list's last or first line, handed to the page to step on past the list;
    /// nil holds the ring there. Its result says whether the page used the key.
    var onStepOut: ((Int) -> Bool)? = nil
    /// The bud whose to-dos at the top of the list drag among themselves, as on a folder's or a
    /// project's page, where the list keeps that bud's own order. A to-do linked there from
    /// elsewhere takes no drag. Nil: nothing drags into place.
    var reorderUnder: UUID? = nil
    /// Where a bud from outside the list dropped on one of its lines moves, where it reorders:
    /// the page's folder, as a drop on the page would. Nil turns it down.
    var page: UUID? = nil
    @Environment(\.keys) private var keys
    @FocusState private var hasKeys: Bool

    var body: some View {
        let (lookup, lines) = Self.lines(ids, store: store, focus: focus), now = store.now
        let order = DayKeys.ringOrder(leftFrom: leftFrom, lines: lines.map(\.id))
        let top = reorderUnder.map { holder in lines.filter { $0.depth == 0 && $0.bud.parent == holder }.map(\.bud.id) } ?? []
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                Group {
                    if focus.open == line.id, let shown = lookup.tree.bud(focus.card ?? line.bud.id) {
                        TodoCard(bud: shown, lookup: lookup, now: now, focus: focus, onCheck: { store.toggle($0) }, store: store)
                            .padding(.leading, CGFloat(line.depth) * 36)
                            .padding(.vertical, 6)
                    } else {
                        TodoRow(
                            parts: TodoRowParts(line.bud, in: lookup, mixesAreas: mixesAreas, now: now),
                            depth: line.depth,
                            unfolded: line.unfolded,
                            onCheck: { store.toggle(line.bud.id) },
                            onOpen: {
                                select(line)
                                open(line)
                            },
                            onCount: { line.depth == 0 ? focus.toggleFold(line.id) : focus.toggleOpen(line) },
                            onLink: { _ = store.open($0) },
                            editing: focus.editing == line.id,
                            onEdited: { edited(line, to: $0, draft: $1, in: lines) }
                        )
                        // A plain to-do renames in its card; a project on its page, as Rename… does
                        // without a field of its own. A list with the ring's keys renames in the row.
                        .budMenu(
                            line.bud.id, store: store, onRename: renamer(line),
                            ring: ringKeys ? ringMenu(line, in: lines) : nil)
                        // iPhone swipe actions: the day's list mixes areas, an area's list does not.
                        .rowSwipe(line.bud.id, store: store, dayList: mixesAreas)
                    }
                }
                .selectionRing(hasKeys && focus.selected == line.id)
                .modifier(LineReorder(on: line.depth == 0 && top.contains(line.bud.id), id: line.bud.id, section: top, store: store, page: page))
            }
        }
        .focusable(!paused)
        .focused($hasKeys)
        .focusEffectDisabled()
        // A title typed in a row or a card keeps its keys: Space is a space there.
        .onDayKeys({ focus.editing == nil && !Keys.typing ? DayKeys.listAction(for: $0, in: keys, ringKeys: ringKeys) : nil }) {
            perform($0, in: lines, order: order)
        }
        // As the list shows, and whenever the page asks for it back.
        .task(id: focus.keysAsked) { await takeKeys(focus.keysAsked == 0 ? .appearing : .asked, own: order) }
        // A line ringed from outside gives the list the keyboard; never while a title field of
        // its own has it or is coming, as for a to-do just made: the field hands it back.
        .onChange(of: focus.selected) { _, now in
            if takes(.ringed(now != nil), own: order) { hasKeys = true }
        }
        .onChange(of: hasKeys) { _, now in focus.listHasKeys = now }
        .onDisappear { focus.listHasKeys = false }
        // A sync or a write reloads the tree: the ring stays on its line while it is there, and
        // a ring on another list's line that shares this focus is not this list's to drop.
        .onChange(of: order) { old, now in focus.keep(was: old, now: now) }
    }

    /// The lines a list of `ids` draws, folded and opened as `focus` has them, with the lookup
    /// they were read through: the list itself and ⌘N on its page read them the one way.
    static func lines(_ ids: [UUID], store: BudStore, focus: TodoFocus) -> (TodoLookup, [TodoLine]) {
        let lookup = TodoLookup(store.tree, places: store.vaultPlaces, folders: store.madeFolders)
        return (lookup, TodoLine.lines(ids, in: lookup, unfolded: focus.unfolded, open: focus.open))
    }

    /// Gives the list the keyboard for `cause`, unless one of its title fields has it.
    private func takeKeys(_ cause: DayKeys.ListKeyCause, own: [String]) async {
        guard takes(cause, own: own) else { return }
        await takeKeyboard($hasKeys)
    }

    /// Whether the list takes the keyboard for `cause`, its ring order `own`; among lists that
    /// share the ring, only the one holding the ringed line does.
    private func takes(_ cause: DayKeys.ListKeyCause, own: [String]) -> Bool {
        let paused = paused || focus.holdsField
        guard shared else { return DayKeys.listTakesKeys(cause, takesKeys: takesKeys, paused: paused) }
        return DayKeys.sharedListTakesKeys(cause, ring: focus.selected, own: own, takesKeys: takesKeys, paused: paused)
    }

    private func select(_ line: TodoLine) {
        focus.selected = line.id
        hasKeys = true
    }

    /// A to-do with to-dos inside opens as its project's page; any other opens in place.
    private func open(_ line: TodoLine) {
        store.isProject(line.bud.id) ? store.openProject(line.bud.id) : focus.toggleOpen(line)
    }

    /// Rename… from the menu: in the row with the ring's keys, else in the card for a plain
    /// to-do and on its page for a project.
    private func renamer(_ line: TodoLine) -> (() -> Void)? {
        if ringKeys { return { focus.edit(line) } }
        return store.isProject(line.bud.id) ? nil : { focus.rename(line) }
    }

    /// The menu lines for the ring's keys on `line`. Move earlier and Move later move it as ⌘↑
    /// and ⌘↓ do, through the level shown, and show only where there is a line to trade with.
    private func ringMenu(_ line: TodoLine, in lines: [TodoLine]) -> RingMenu {
        let level = DayKeys.level(of: line.id, in: lines, sortedTop: sortedTop)
        let can = { (offset: Int) in level.map { store.tree.partner(of: line.bud.id, by: offset, in: $0) != nil } ?? false }
        return RingMenu(
            addAfter: { Self.add(after: line, store: store, focus: focus) },
            addInside: { addInside(line, in: lines) },
            pick: { pick($0, on: line) },
            moves: BudMenuPlace.RingMoves(earlier: can(-1), later: can(1)),
            move: { offset in
                if let level { _ = store.moveLine(line.bud.id, by: offset, in: level) }
            })
    }

    /// ⌘S or ⇧⌘D, or When… and Deadline… from the menu: the picker on the to-do's card. A
    /// project never opens in place: it opens its page, as ↩ does.
    private func pick(_ kind: TodoCardPart.Kind, on line: TodoLine) {
        if store.isProject(line.bud.id) { store.openProject(line.bud.id) } else { focus.ask(kind, on: line) }
    }

    /// ⌘N on a page: a to-do right after the ringed one of `lines` while the list has the
    /// keyboard (and `listHasKeys`, the page's own say, allows), as Today's does. False leaves
    /// ⌘N to the page's own way: its add line, or a to-do at its foot.
    static func addAfterRing(_ lines: [TodoLine], store: BudStore, focus: TodoFocus, listHasKeys: Bool = true) -> Bool {
        let place = DayKeys.newPlace(
            ring: focus.selected, listHasKeys: listHasKeys && (focus.listHasKeys || focus.editing != nil), lines: lines.map(\.id))
        guard case .after(let ring) = place, let line = lines.first(where: { $0.id == ring }) else { return false }
        add(after: line, store: store, focus: focus)
        return true
    }

    /// ⇧⌘N on `line`: a to-do first inside it, the line unfolded. A to-do that becomes a
    /// project by it on a list that opens those leaves the list: its page opens, the new one
    /// ringed there with its title a field.
    private func addInside(_ line: TodoLine, in lines: [TodoLine]) {
        let opens = DayKeys.insideOpensProject(depth: line.depth, wasProject: store.isProject(line.bud.id), listOpens: opensNewProjects)
        guard opens else { return Self.add(inside: line, store: store, focus: focus) }
        guard let made = store.addTodo(at: DayKeys.insertion(inside: line)) else { return }
        focus.letGo(line, in: lines)
        store.editOnOpen = made.id
        store.openProject(line.bud.id)
    }

    /// ⌘N on a ringed line: a to-do right after it, ringed, its title a field.
    static func add(after line: TodoLine, store: BudStore, focus: TodoFocus) {
        make(DayKeys.insertion(after: line, parent: store.tree.bud(line.bud.id)?.parent), from: line, store: store, focus: focus)
    }

    /// ⇧⌘N on a ringed line: a to-do first inside it, the line unfolded.
    static func add(inside line: TodoLine, store: BudStore, focus: TodoFocus) {
        make(DayKeys.insertion(inside: line), from: line, store: store, focus: focus)
    }

    private static func make(_ insertion: DayKeys.Insertion, from line: TodoLine, store: BudStore, focus: TodoFocus) {
        guard let bud = store.addTodo(at: insertion) else { return }
        focus.made(bud.id, at: insertion, from: line)
    }

    /// The title field in a row is left: the name typed lands, and Esc on a to-do just made
    /// takes it away again. The list takes the keyboard back unless another field took it.
    private func edited(_ line: TodoLine, to name: String?, draft: String, in lines: [TodoLine]) {
        switch focus.leave(line.bud.id, name: name, draft: draft) {
        case .keep(let rename):
            if let rename { _ = store.rename(line.bud.id, to: rename) }
        case .remove:
            focus.letGo(line, in: lines)
            store.remove(line.bud.id)
        case .trash:
            focus.letGo(line, in: lines)
            store.trash(line.bud.id)
        }
        guard focus.editing == line.id else { return }
        focus.endEditing()
        DispatchQueue.main.async { if !Keys.typing { focus.askKeys() } }
    }

    /// Runs a key's action; false leaves the key to the page around the list.
    private func perform(_ action: DayKeys.ListAction, in lines: [TodoLine], order: [String]) -> Bool {
        switch action {
        case .step(let offset):
            if let onStepOut, DayKeys.stepsOut(focus.selected, by: offset, in: order) { return onStepOut(offset) }
            focus.step(offset, through: order)
            return true
        case .close:
            if focus.open != nil {
                focus.close()
                return true
            }
            // Esc with no card lets the ring go.
            guard ringKeys, focus.selected != nil else { return false }
            focus.selected = nil
            return true
        case .closeProject:
            return false
        default:
            break
        }
        if let ring = focus.selected, let left = DayKeys.leftFrom(ring), leftFrom.contains(left) {
            guard let leftAction = DayKeys.leftFromAction(for: action) else { return false }
            if leftAction == .drop { focus.selected = DayKeys.after(removing: ring, in: order) }
            onLeftFrom(leftAction, left)
            return true
        }
        guard let line = focus.selectedLine(in: lines) else { return false }
        switch action {
        case .step, .close, .closeProject:
            return false
        case .open:
            open(line)
        case .check:
            // A list whose done lines leave it, as an area's does, rings the next line first.
            if leavesWhenDone, line.depth == 0, line.bud.isTodo, !line.bud.isDone { focus.letGo(line, in: lines) }
            store.toggle(line.bud.id)
        case .trash:
            focus.letGo(line, in: lines)
            store.trash(line.bud.id)
        case .addInside:
            addInside(line, in: lines)
        case .move(let offset):
            guard let level = DayKeys.level(of: line.id, in: lines, sortedTop: sortedTop) else { return false }
            return store.moveLine(line.bud.id, by: offset, in: level)
        case .today:
            _ = store.land(line.bud.id, on: .today)
        case .when:
            pick(.when, on: line)
        case .deadline:
            pick(.deadline, on: line)
        case .moveTo:
            store.modal = .moveTo(id: line.bud.id)
        case .rename:
            focus.edit(line)
        }
        return true
    }
}
#endif
