#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
#if os(iOS)
import GameController
#endif

/// Every bud's page, the one Files opens whatever the bud holds: the page bar with its path and
/// the two sidebar toggles, the title, and the body as rendered Markdown. What is inside, the
/// properties and the links are the panels beside it, or under the words on a phone. The body
/// autosaves half a second after the last keystroke.
struct DocumentView: View {
    @Environment(\.keys) private var keys
    let id: UUID
    @ObservedObject var store: BudStore
    @State private var draft = ""
    @State private var editing = false
    @State private var dirty = false
    @State private var saver: Task<Void, Never>?
    /// The `[[` picker's highlighted row, and the open `[[` it was closed on with Esc.
    @State private var pick = 0
    @State private var closedAt: Int?
    /// Whether the last edit was typed at the open `[[`, so ↩, ⇥ and the arrows are the picker's.
    @State private var armed = false
    /// Whether the source editor has the keyboard; Done or a drag down the page gives it up.
    @State private var bodyFocused = false
    /// Whether the title is a field, its name being typed: its keys are the name's own then.
    @State private var naming = false
    /// Counts the times the page asks for the keyboard back, as after a pick from the picker.
    @State private var focusAsk = 0
    #if os(iOS)
    /// The bar above the keyboard's way into the source editor's text view.
    @State private var editHandle = SourceEditHandle()
    #endif
    @Environment(\.compact) private var compact
    @Environment(\.stillEditing) private var stillEditing
    @Environment(\.inPageBar) private var inPageBar

    /// Whether the editor is open: a click opened it, or a still picture asks for it.
    private var isEditing: Bool { editing || stillEditing }

    var body: some View {
        if let bud = store.tree.bud(id) {
            // Read once per render: the banner, the bar's end and the body all ask.
            let chapter = ClosedChapter(id: id, in: store.tree, calendar: store.calendar)
            MaybeScroll {
                VStack(alignment: .leading, spacing: 20) {
                    docBar(bud, chapter: chapter)
                    if let chapter { closedBanner(chapter) }
                    VStack(alignment: .leading, spacing: 10) {
                        let row = AreaRow(bud)
                        PageTitle(
                            name: row.name, emoji: row.emoji, role: .title, lineLimit: nil,
                            asked: store.naming == id, editing: $naming, onTaken: { store.naming = nil },
                            onRename: { store.rename(id, to: $0) }, onPickEmoji: { store.pickEmoji(id, $0) })
                        if let from = bud.from, SourceRowText.owns(.title, from: from) {
                            FromMark(from: from)
                        }
                    }
                    bodyEditor(chapter)
                    Backlinks(id: id, store: store)
                    // The words first, then the panels; on a phone there is no sidebar for them.
                    if compact { PhonePanelStack(store: store) }
                }
                .pageColumn()
                // Its full height, always: a page taller than a still picture's window is cut
                // at the bottom rather than squeezed over the panels.
                .fixedSize(horizontal: false, vertical: true)
            }
            #if os(iOS)
            // On iPhone the keyboard covers the page: Done, or a drag down the page, ends the edit.
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                if bodyFocused {
                    // The keyboard covers the page, so the [[ picker rides above it with the bar.
                    VStack(alignment: .leading, spacing: 6) {
                        if let picker = linkPicker { pickerList(picker) }
                        EditBar(perform: { editHandle.perform($0) }, done: { bodyFocused = false })
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Theme.surface)
                }
            }
            #endif
            .background {
                // Close or reopen this bud from its key, drawn nowhere.
                Button("") { store.perform(.closeOrReopen, on: id) }
                    .keyboardShortcut(keys.shortcut(.closeOrReopen))
                    // Not while the title is typed: the key is the name's then.
                    .disabled(naming)
                    .opacity(0)
            }
            .onChange(of: store.lastCommand) { _, now in
                // Read, from its key or the menu bar: the editor closes and keeps what it has.
                guard now?.command == .read, editing else { return }
                editing = false
                flush()
            }
            .onAppear { draft = bud.body }
            // The journal's days, for the lines under the body that link here.
            .task { await store.readPastJournal() }
            .onChange(of: bud.body) { _, now in if !dirty { draft = now } }
            .onChange(of: draft) { old, now in
                scheduleSave()
                let typed = LinkPicker(typing: now)
                armed = typed?.edited(from: old, to: now) ?? false
                if typed?.range.lowerBound != closedAt { closedAt = nil }
            }
            .onChange(of: editing) { _, _ in closedAt = nil; armed = false }
            .onDisappear { flush() }
        }
    }

    // MARK: page bar

    private func docBar(_ bud: Bud, chapter: ClosedChapter?) -> some View {
        HStack(spacing: 12) {
            if !compact && !store.dayFace { SidebarToggle(store: store, side: .left) }
            Text(store.tree.filePath(of: id))
                .textRole(.mono)
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(Theme.text3)
            Spacer()
            // Reading, how to write; writing, whether the words are on disk yet. Under the page
            // bar it goes in the bar's trailing slot.
            if !inPageBar, let state = barState(chapter) {
                Text(state)
                    .textRole(.label)
                    .foregroundStyle(Theme.text3)
                    .accessibilityIdentifier("page-bar-state")
            }
            // The canvas and the panels wait behind the classic views' flag.
            if !store.dayFace {
                Button {
                    flush()
                    withAnimation(.spring(duration: 0.8, bounce: 0.12)) { store.center = id }
                    store.surface = .canvas
                } label: {
                    Image(systemName: "circle.dotted")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.leaf)
                .help("Show on the canvas")
                if !compact { SidebarToggle(store: store, side: .right) }
            }
        }
        .pageBarNotes(barNotes(chapter))
    }

    /// Reading, how to write; writing, whether the words are on disk yet. A finished chapter
    /// says the day it closed: it opens to editing only once reopened. Nil when there is
    /// nothing to say.
    private func barState(_ chapter: ClosedChapter?) -> String? {
        let state: String
        if let chapter, !isEditing { state = chapter.barNote } else { state = isEditing ? (dirty ? "Saving…" : "Saved") : Self.editHint }
        return state.isEmpty ? nil : state
    }

    // MARK: finished chapter

    /// Above the title: the archive mark, the day it closed and the button that reopens it in the
    /// area it left, as the Archive row's menu does.
    private func closedBanner(_ chapter: ClosedChapter) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "archivebox")
                .foregroundStyle(Theme.text3)
            Text(chapter.line)
                .textRole(.body)
                .foregroundStyle(Theme.text2)
            Spacer(minLength: 8)
            Button {
                store.reopenFromArchive(id)
            } label: {
                Label(chapter.button, systemImage: "arrow.counterclockwise")
                    .textRole(.label)
                    .foregroundStyle(Theme.onLeaf)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Theme.leafFill, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("reopen-chapter")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    /// The state, in the page bar's trailing slot when the page is under one.
    private func barNotes(_ chapter: ClosedChapter?) -> [PageBarNote] {
        guard inPageBar, let state = barState(chapter) else { return [] }
        return [PageBarNote(text: state)]
    }

    // MARK: body

    /// Reading, the body is a page: headings, lists, tables, code, quotes, bold, links; a to-do
    /// box in it flips its mark in the source. A click elsewhere opens the source editor with the
    /// Markdown in its place, styled where it stands, and the page returns when the editor loses
    /// focus or Esc is pressed with no picker open.
    /// A finished chapter reads as it was: no editor, and an empty body invites nothing.
    @ViewBuilder private func bodyEditor(_ chapter: ClosedChapter?) -> some View {
        if isEditing {
            VStack(alignment: .leading, spacing: 8) {
                SourceEditor(
                    text: $draft, focused: $bodyFocused, tree: store.tree, treeVersion: store.treeGeneration,
                    focusRequest: focusAsk, onKey: editorKey)
                    #if os(iOS)
                    .editing(with: editHandle)
                    #endif
                    .frame(maxWidth: .infinity, minHeight: SourceEditor.minHeight, alignment: .topLeading)
                    .onAppear { bodyFocused = true }
                    .onChange(of: bodyFocused) { _, now in if !now { editing = false; flush() } }
                    .onChange(of: linkPicker?.query) { _, _ in pick = 0 }
                    #if os(iOS)
                    .scrollDismissesKeyboard(.never)
                    #endif
                #if !os(iOS)
                if let picker = linkPicker { pickerList(picker) }
                #endif
            }
        } else {
            Group {
                if draft.isEmpty {
                    if chapter == nil {
                        Text(Self.emptyBody)
                            .foregroundStyle(Theme.text3)
                            .simultaneousGesture(TapGesture().onEnded(startEditing))
                    }
                } else {
                    // The words open the editor themselves, beside their links; a to-do box
                    // keeps its tap to itself.
                    RenderedBody(
                        source: draft, tree: store.tree, open: { store.center = $0 },
                        toggle: chapter == nil ? tick : nil, edit: chapter == nil ? startEditing : nil)
                }
            }
            .textRole(.body)
            .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
            // The room around the words opens the editor too.
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { if chapter == nil { startEditing() } }
            }
        }
    }

    private func startEditing() {
        editing = true
    }

    /// Flips the to-do mark on a line of the body through the draft, so it saves as a typed
    /// edit does.
    private func tick(_ line: Int) {
        draft = MarkdownBlocks.toggleTask(in: draft, line: line)
    }

    static let emptyBody = "Nothing written yet."
    #if os(iOS)
    static let editHint = "Tap to edit"
    #else
    static let editHint = "Click to edit"
    #endif

    // MARK: link picker

    /// The link being typed while the editor is open, unless Esc closed the picker on it. A
    /// `[[` left open in the text from before does not open it: only typing does.
    private var linkPicker: LinkPicker? {
        guard editing, armed, let picker = LinkPicker(typing: draft), picker.range.lowerBound != closedAt else { return nil }
        return picker
    }

    private func pickerList(_ picker: LinkPicker) -> some View {
        LinkPickerList(
            rows: pickerRows(picker), pick: pick, tree: store.tree,
            here: store.tree.title(of: plantFolder),
            mark: { store.mark($0.id) ?? BudMark.of($0, kind: nil) }
        ) { row in choose(row, labelled: false) }
    }

    /// The buds the link could name, then planting one when no title is the query.
    private func pickerRows(_ picker: LinkPicker) -> [LinkPickerList.Row] {
        let found = picker.candidates(in: store.tree, excluding: id)
        let query = picker.query.trimmingCharacters(in: .whitespaces)
        let taken = store.tree.buds.contains { BudLinks.fold($0.text) == BudLinks.fold(query) }
        let plant = !query.isEmpty && LinkPicker.linkable(query) && !taken
        return found.map { .bud($0) } + (plant ? [.plant(query)] : [])
    }

    /// The keys the editor answers to: the link picker's rows, Choose, Link as typed, Close, and
    /// Read, which Close shares Esc with; the picker takes it while it is open.
    private var editorKeys: Set<KeyEquivalent> { [
        keys.equivalent(.rowUp), keys.equivalent(.rowDown), keys.equivalent(.choose), keys.equivalent(.linkAsTyped),
        keys.equivalent(.close), keys.equivalent(.read),
    ] }

    /// A bare key from the source editor, before it types: the picker's first, then Read.
    private func editorKey(_ key: KeyEquivalent) -> Bool {
        guard editorKeys.contains(key) else { return false }
        if pickerKey(key) { return true }
        guard key == keys.equivalent(.read) else { return false }
        return store.perform(.read)
    }

    /// ↑↓ move the pick, ↩ links, ⇥ links with the typed text as its label, Esc closes.
    private func pickerKey(_ key: KeyEquivalent) -> Bool {
        guard armed, let picker = linkPicker else { return false }
        let rows = pickerRows(picker)
        switch key {
        case keys.equivalent(.close): closedAt = picker.range.lowerBound
        case keys.equivalent(.rowUp): pick = max(0, pick - 1)
        case keys.equivalent(.rowDown): pick = max(0, min(rows.count - 1, pick + 1))
        default:
            guard rows.indices.contains(pick) else { return false }
            choose(rows[pick], labelled: key == keys.equivalent(.linkAsTyped))
        }
        return true
    }

    private func choose(_ row: LinkPickerList.Row, labelled: Bool) {
        guard let picker = linkPicker else { return }
        switch row {
        case .bud(let target):
            draft = picker.complete(draft, with: LinkPicker.target(for: target, in: store.tree), labelled: labelled)
        case .plant(let title):
            // Beside this page, in its folder, named after what was typed.
            guard let planted = store.add(title, todo: false, under: plantFolder) else { return }
            draft = picker.complete(draft, with: LinkPicker.target(for: planted, in: store.tree))
        }
        pick = 0
        focusAsk += 1
    }

    /// Where the plant row puts a new document: beside this page in its folder or area, else
    /// under this page.
    private var plantFolder: UUID {
        LinkPicker.folder(beside: id, in: store.tree) { store.pageKind($0) }
    }

    private func scheduleSave() {
        guard draft != store.tree.bud(id)?.body else { return }
        dirty = true
        saver?.cancel()
        saver = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            flush()
        }
    }

    private func flush() {
        saver?.cancel()
        guard dirty else { return }
        store.setBody(id, draft)
        dirty = false
    }
}

/// The `[[` picker under the editor: the buds the link could name with where each lives, then
/// planting the typed title under this bud, and the keys it answers to.
struct LinkPickerList: View {
    enum Row: Hashable {
        case bud(Bud)
        case plant(String)
    }

    let rows: [Row]
    let pick: Int
    let tree: Tree
    /// The title of the folder a planted document goes in, for the plant row.
    let here: String
    /// The mark a row's bud wears, as every row draws it.
    var mark: (Bud) -> BudMark = { BudMark.of($0, kind: nil) }
    let choose: (Row) -> Void
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if case .plant = row, index > 0 {
                    Divider().padding(.horizontal, 8).padding(.vertical, 2)
                }
                Button { choose(row) } label: {
                    line(row, picked: index == pick)
                }
                .buttonStyle(.plain)
            }
            if rows.isEmpty {
                Text("No bud has that title.")
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
                    .padding(8)
            }
            if hasKeys {
                Divider()
                Text("↑↓ choose · ↵ link · Esc close")
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
        }
        .padding(6)
        .frame(maxWidth: 420, alignment: .leading)
        .background(Theme.raised, in: shape)
        .overlay(shape.stroke(Theme.line, lineWidth: 1))
        .accessibilityIdentifier("link-picker")
    }

    /// Whether the keys in the hint work: always on the Mac; on iOS only on an iPad with a
    /// hardware keyboard attached.
    private var hasKeys: Bool {
        #if os(iOS)
        // The simulator reports a keyboard while the soft one is up, and an iPhone rarely has
        // one: the hints show on an iPad with a keyboard attached.
        sizeClass == .regular && GCKeyboard.coalesced != nil
        #else
        true
        #endif
    }

    @ViewBuilder private func line(_ row: Row, picked: Bool) -> some View {
        HStack(spacing: 10) {
            switch row {
            case .bud(let bud):
                let shown = mark(bud)
                BudMarkView(mark: shown)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(BudMark.title(of: bud, beside: shown))
                        .textRole(.label)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    let crumb = tree.breadcrumb(of: bud.id).joined(separator: " › ")
                    if !crumb.isEmpty {
                        Text(crumb)
                            .textRole(.mono)
                            .foregroundStyle(Theme.text3)
                            .lineLimit(1)
                    }
                }
            case .plant(let title):
                Image(systemName: "leaf")
                    .foregroundStyle(Theme.leaf)
                    .frame(width: 18)
                Text("Plant “\(title)” as a new document in \(here)")
                    .textRole(.label)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.leaf)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(picked ? Theme.leafSoft : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// The body as a page: each block from `MarkdownBlocks` drawn in the type scale, links in
/// amethyst and clickable, paragraphs with 1.55 line height. A `[[link]]` to a bud reads in leaf
/// with the link icon and a click opens that bud; one that names no bud reads grey, dotted, with
/// a dashed circle.
struct RenderedBody: View {
    let source: String
    var tree: Tree?
    var open: (UUID) -> Void = { _ in }
    /// Flips the task mark on a source line, counted from zero; nil where the page only reads.
    var toggle: ((Int) -> Void)?
    /// Opens the editor, from a tap on the words; nil where the page only reads.
    var edit: (() -> Void)?
    /// Opens the web links in the text, for the actions VoiceOver offers.
    @Environment(\.openURL) private var openURL

    var body: some View {
        blocks(MarkdownBlocks.parse(source), ink: Theme.text)
        .tint(Theme.amethyst)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == Self.scheme, let id = url.host().flatMap(UUID.init(uuidString:)) else { return .systemAction }
            open(id)
            return .handled
        })
    }

    private static let scheme = "bud"

    private func blocks(_ list: [MarkdownBlocks.Block], ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(list.enumerated()), id: \.offset) { _, block in
                self.block(block, ink: ink)
            }
        }
    }

    @ViewBuilder private func block(_ block: MarkdownBlocks.Block, ink: Color) -> some View {
        switch block {
        case .heading(let level, let text):
            tappable(readable(linked(text), text)
                .tint(tint(for: text))
                .textRole(SourceLook.headingRole(level: level))
                .foregroundStyle(ink))
                .padding(.top, level == 1 ? 4 : 2)
        case .list(let items, _):
            list(items, ink: ink)
        case .table(let header, let aligns, let rows):
            table(header: header, aligns: aligns, rows: rows, ink: ink)
        case .code(_, let lines):
            tappable(code(lines))
        case .quote(let inner):
            // The same switch inside; type-erased, as a view cannot hold its own kind.
            AnyView(blocks(inner, ink: Theme.text2))
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Theme.leaf.frame(width: 2) }
        case .rule:
            tappable(Theme.line
                .frame(height: 1)
                .padding(.vertical, 8))
        case .paragraph(let text):
            paragraph(text, ink: ink)
        }
    }

    // MARK: lists

    /// The items in reading order, each indented by its depth: a leaf dot, its number, or the
    /// to-do box, which flips the mark in the source.
    private func list(_ items: [MarkdownBlocks.Item], ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(MarkdownBlocks.flatten(items).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    marker(item)
                    paragraph(item.text, ink: item.task == .done ? Theme.text3 : ink)
                }
                .padding(.leading, 4 + CGFloat(item.depth) * 20)
            }
        }
    }

    @ViewBuilder private func marker(_ item: MarkdownBlocks.Item) -> some View {
        if let task = item.task {
            if let toggle {
                TodoCheckbox(done: task == .done) { toggle(item.line) }
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            } else {
                // Read only: the look without a button VoiceOver would offer to press.
                TodoCheckbox(done: task == .done) {}
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            }
        } else if let number = item.number {
            Text(verbatim: "\(number).")
                .textRole(.body)
                .monospacedDigit()
                .foregroundStyle(Theme.text3)
        } else {
            Circle()
                .fill(Theme.leaf)
                .frame(width: 5, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 3 }
        }
    }

    /// A tap on `view` opens the editor, beside whatever the view does with it: a link still
    /// opens its bud.
    private func tappable(_ view: some View) -> some View {
        view.simultaneousGesture(TapGesture().onEnded { edit?() }, including: edit == nil ? .subviews : .all)
    }

    // MARK: tables and code

    /// A grid: the header in the display face at the body size over a hairline, each column
    /// aligned as its divider says, sideways scrolling when wider than the page.
    private func table(header: [String], aligns: [MarkdownBlocks.Align], rows: [[String]], ink: Color) -> some View {
        var headerStyle = TextRole.display.style
        headerStyle.size = TextRole.body.style.size
        return SidewaysScroll {
            tappable(Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { column, text in
                        cell(text, ink: ink, style: headerStyle)
                            .gridColumnAlignment(Self.alignment(aligns[column]))
                    }
                }
                Theme.line
                    .frame(height: 1)
                    .gridCellUnsizedAxes(.horizontal)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, text in
                            cell(text, ink: ink, style: TextRole.body.style)
                        }
                    }
                }
            })
        }
    }

    private func cell(_ text: String, ink: Color, style: TextStyle) -> some View {
        readable(linked(text), text)
            .tint(tint(for: text))
            .textStyle(style)
            .foregroundStyle(ink)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
    }

    private static func alignment(_ align: MarkdownBlocks.Align) -> HorizontalAlignment {
        switch align {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    /// The lines as written, in the mono face on a raised card, sideways scrolling when long.
    private func code(_ lines: [String]) -> some View {
        SidewaysScroll {
            Text(verbatim: lines.joined(separator: "\n"))
                .textRole(.mono)
                .foregroundStyle(Theme.text)
                .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    /// Text draws every link in its tint: a line with a link to a bud tints its links leaf.
    private func tint(for text: String) -> Color {
        let toBud = BudLinks.runs(text).contains { run in
            if case .link(let link) = run { return tree?.resolve(link.target) != nil }
            return false
        }
        return toBud ? Theme.leaf : Theme.amethyst
    }

    /// One line of text with its `[[links]]` drawn as links to buds.
    private func linked(_ text: String) -> Text {
        var out = Text("")
        for run in BudLinks.runs(text) {
            switch run {
            case .text(let plain):
                out = out + Text(MarkdownBlocks.inline(plain))
            case .link(let link):
                var shown = AttributedString(link.shown)
                if let id = tree?.resolve(link.target) {
                    // The arrow is characters carrying the link too, not an image beside it: an
                    // image cannot carry the link, so a tap on it fell through to the editor.
                    // VoiceOver reads the words alone.
                    let url = URL(string: "\(Self.scheme)://\(id.uuidString)")
                    var arrow = AttributedString("\u{00A0}\u{2197}")
                    shown.link = url
                    arrow.link = url
                    shown.foregroundColor = Theme.leaf
                    arrow.foregroundColor = Theme.leaf
                    out = out + Text(shown).fontWeight(.semibold) + Text(arrow).fontWeight(.semibold).accessibilityLabel("")
                } else {
                    shown.foregroundColor = Theme.text3
                    shown.underlineStyle = Text.LineStyle(pattern: .dot, color: Theme.text3)
                    out = out + Text(shown) + Text("\u{00A0}") + Text(Image(systemName: "circle.dashed")).foregroundStyle(Theme.text3).accessibilityLabel(", no such bud")
                }
            }
        }
        return out
    }

    /// A line with an action to open each bud it links to.
    private func readable(_ line: Text, _ text: String) -> some View {
        var seen: Set<UUID> = []
        let targets: [(String, UUID)] = BudLinks.runs(text).compactMap { run in
            guard case .link(let link) = run, let id = tree?.resolve(link.target), seen.insert(id).inserted else { return nil }
            return (tree?.title(of: id) ?? link.shown, id)
        }
        let runs = BudLinks.runs(text)
        guard runs.contains(where: { if case .link = $0 { true } else { false } }) else { return AnyView(line) }
        // Web links in the line's Markdown, which the label hides too.
        let web: [(String, URL)] = runs.flatMap { run -> [(String, URL)] in
            guard case .text(let plain) = run else { return [] }
            let inline = MarkdownBlocks.inline(plain)
            return inline.runs.compactMap { part in
                part.link.map { (String(inline[part.range].characters), $0) }
            }
        }
        // A line with links reads as its words alone: VoiceOver gives a link that wraps to a
        // second line no element of its own, and reads the arrows in the line's text. Each bud
        // it links to is an Open action instead.
        return AnyView(line
            .accessibilityLabel(spoken(text))
            .accessibilityActions {
                ForEach(Array(targets.enumerated()), id: \.offset) { _, target in
                    Button("Open \(target.0)") { open(target.1) }
                }
                ForEach(Array(web.enumerated()), id: \.offset) { _, link in
                    Button("Open \(link.0)") { openURL(link.1) }
                }
            })
    }

    /// What VoiceOver says for a line: its words, each link as the words it shows, and a link
    /// to no bud followed by "no such bud".
    private func spoken(_ text: String) -> String {
        BudLinks.runs(text).map { run in
            switch run {
            case .text(let plain): return String(MarkdownBlocks.inline(plain).characters)
            case .link(let link): return tree?.resolve(link.target) != nil ? link.shown : link.shown + ", no such bud,"
            }
        }.joined()
    }

    private func paragraph(_ text: String, ink: Color) -> some View {
        tappable(readable(linked(text), text)
            .tint(tint(for: text))
            .textRole(.body)
            .lineSpacing(14 * 0.55)
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, alignment: .leading))
    }
}
/// Content that scrolls sideways when wider than the page. A still picture cannot draw a
/// scroll view's content, so there it is laid out at its width and cut at the page's edge.
private struct SidewaysScroll<Content: View>: View {
    @Environment(\.stillPicture) private var still
    @ViewBuilder let content: () -> Content

    var body: some View {
        if still {
            content()
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
        } else {
            ScrollView(.horizontal, showsIndicators: false) { content() }
        }
    }
}
#endif
