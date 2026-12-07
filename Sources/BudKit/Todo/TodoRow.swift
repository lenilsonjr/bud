#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// One to-do in a list: checkbox, title, its marks and tags, and on the right its area, time and
/// deadline. A part with no value is not drawn. The same row serves every depth.
struct TodoRow: View {
    let parts: TodoRowParts
    var depth: Int = 0
    var unfolded: Bool = false
    var onCheck: () -> Void = {}
    var onOpen: () -> Void = {}
    var onCount: () -> Void = {}
    /// Opens what the to-do links to in the vault, `BudStore.open`.
    var onLink: (TimeFor) -> Void = { _ in }

    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: 10) {
            TodoCheckbox(done: parts.done, action: onCheck)
            HStack(spacing: 10) {
                Text(parts.title)
                    .textRole(.body)
                    .foregroundStyle(parts.done ? Theme.text3 : Theme.text)
                    .lineLimit(1)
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
            .onTapGesture(perform: onOpen)
            Spacer(minLength: 12)
            TodoRowTrail(parts: parts)
        }
        .padding(.leading, CGFloat(depth) * 36)
        .padding(.vertical, 6)
        .budDraggable(parts.id)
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
                TodoCheckbox(done: bud.isDone) { onCheck(bud.id) }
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
                TodoCardIcons(parts: TodoCardPart.parts(for: bud, row: row, now: now, repeats: store?.repeatRule(of: bud.id)), bud: bud, area: row.area?.id, store: store)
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
                onCommit: { commit(on: id) }, onCancel: { draft = nil })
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
        store?.rename(id ?? bud.id, to: text)
    }
}

/// The one row of icons on an open to-do. A set part shows its value beside its icon, an unset
/// one only the icon; a click on either opens its picker.
struct TodoCardIcons: View {
    let parts: [TodoCardPart]
    var bud: Bud?
    var area: UUID?
    var store: BudStore?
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

/// A list of to-dos wired to the store: a click on the box checks it (a linked to-do one level
/// down is its target, so the target is checked), a click on the title opens it in place, or as
/// its page when it has to-dos inside, and a
/// click on the count unfolds the to-dos inside one level down. The list takes the keyboard:
/// ↑ and ↓ move a ring over the lines, ↩ opens the ringed one, Esc closes its card, Space checks
/// it and ⌘⌫ trashes it; a right click brings the bud menu. A key it has no use for goes on to
/// the page around it.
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
    @Environment(\.keys) private var keys
    @FocusState private var hasKeys: Bool

    var body: some View {
        let lookup = TodoLookup(store.tree, places: store.vaultPlaces), now = store.now
        let lines = TodoLine.lines(ids, in: lookup, unfolded: focus.unfolded, open: focus.open)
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
                            onLink: { _ = store.open($0) }
                        )
                        // A plain to-do renames in its card; a project on its page, as Rename… does
                        // without a field of its own.
                        .budMenu(line.bud.id, store: store, onRename: store.isProject(line.bud.id) ? nil : { focus.rename(line) })
                        // iPhone swipe actions: the day's list mixes areas, an area's list does not.
                        .rowSwipe(line.bud.id, store: store, dayList: mixesAreas)
                    }
                }
                .selectionRing(hasKeys && focus.selected == line.id)
            }
        }
        .focusable(!paused)
        .focused($hasKeys)
        .focusEffectDisabled()
        .onDayKeys({ DayKeys.listAction(for: $0, in: keys) }) { perform($0, in: lines) }
        .onAppear { if DayKeys.listTakesKeys(.appearing, takesKeys: takesKeys, paused: paused) { hasKeys = true } }
        // A line ringed from outside, as a to-do just made, gives the list the keyboard.
        .onChange(of: focus.selected) { _, now in
            if DayKeys.listTakesKeys(.ringed(now != nil), takesKeys: takesKeys, paused: paused) { hasKeys = true }
        }
    }

    private func select(_ line: TodoLine) {
        focus.selected = line.id
        hasKeys = true
    }

    /// A to-do with to-dos inside opens as its project's page; any other opens in place.
    private func open(_ line: TodoLine) {
        store.isProject(line.bud.id) ? store.openProject(line.bud.id) : focus.toggleOpen(line)
    }

    /// Runs a key's action; false leaves the key to the page around the list.
    private func perform(_ action: DayKeys.ListAction, in lines: [TodoLine]) -> Bool {
        switch action {
        case .step(let offset):
            focus.step(offset, in: lines)
            return true
        case .close:
            guard focus.open != nil else { return false }
            focus.close()
            return true
        case .closeProject:
            return false
        case .open, .check, .trash:
            guard let line = focus.selectedLine(in: lines) else { return false }
            if action == .open {
                open(line)
            } else if action == .check {
                store.toggle(line.bud.id)
            } else {
                focus.letGo(line, in: lines)
                store.trash(line.bud.id)
            }
            return true
        }
    }
}
#endif
