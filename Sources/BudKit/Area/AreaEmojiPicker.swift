#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The emoji a page wears before its name: a search by name and keyword, the last twelve chosen,
/// and the grid by group. An area clears it with "Use the area icon", a folder with "Use the folder
/// icon", a document or a project with "Remove the emoji". Return in the search picks the first match, and one emoji
/// typed or pasted there is picked at once; Escape closes the picker.
struct AreaEmojiPicker: View {
    let current: String?
    /// The kind whose icon the page falls back to with no emoji: an area or a folder; nil for a
    /// page that then draws none.
    var fallback: PageKind? = nil
    let choose: (String?) -> Void
    /// Closes the picker with nothing chosen: Escape.
    var cancel: () -> Void = {}

    @State private var query = ""
    @State private var recent = RecentEmoji().list
    @FocusState private var searching: Bool

    private static let columns = Array(repeating: GridItem(.fixed(32), spacing: 2), count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            search
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if !recent.isEmpty { section("Recent", recent.map(EmojiTable.entry)) }
                        ForEach(EmojiTable.byGroup) { group in
                            section(group.group, group.entries)
                        }
                    } else {
                        let found = EmojiTable.search(query)
                        if found.isEmpty {
                            Text("No emoji found")
                                .textRole(.body)
                                .foregroundStyle(Theme.text3)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 8)
                        } else {
                            grid(found)
                        }
                    }
                }
            }
            .frame(height: 240)
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 8) {
                if current != nil {
                    if let fallback {
                        TodoPickerLine(icon: fallback.symbol, title: fallback == .area ? "Use the area icon" : "Use the folder icon") {
                            pick(nil)
                        }
                            .fixedSize()
                    } else {
                        TodoPickerLine(icon: "xmark", title: "Remove the emoji") { pick(nil) }
                            .fixedSize()
                    }
                }
                Spacer(minLength: 4)
                Text("↵ save").textRole(.mono).foregroundStyle(Theme.text3)
                Text("Esc cancel").textRole(.mono).foregroundStyle(Theme.text3)
            }
            .frame(minHeight: 30)
        }
        .padding(10)
        .frame(width: 8 * 34 + 20, alignment: .leading)
        .onAppear { searching = true }
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.text3)
            TextField("Search emoji", text: $query)
                .textFieldStyle(.plain)
                .textRole(.body)
                .focused($searching)
                .onSubmit { if let emoji = EmojiTable.pick(for: query) { pick(emoji) } }
                .onChange(of: query) { _, now in
                    // One emoji typed or pasted is the pick, as the emoji keyboard gives it.
                    let typed = now.trimmingCharacters(in: .whitespacesAndNewlines)
                    if BudEmoji.isOne(typed) { pick(typed) }
                }
                #if os(macOS)
                .onExitCommand { cancel() }
                #else
                .onKeyPress(.escape) {
                    cancel()
                    return .handled
                }
                #endif
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Theme.line))
    }

    private func section(_ title: String, _ entries: [EmojiTable.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .textRole(.eyebrow)
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 2)
            grid(entries)
        }
    }

    private func grid(_ entries: [EmojiTable.Entry]) -> some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 2) {
            ForEach(entries, id: \.emoji) { entry in
                Button { pick(entry.emoji) } label: {
                    Text(entry.emoji)
                        .font(Theme.font(TextStyle(typeface: .display, size: 20, weight: 400)))
                        .frame(width: 32, height: 32)
                        .background(entry.emoji == current ? Theme.leafFill : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.name)
            }
        }
    }

    /// Chooses an emoji, noting it among the recent ones, or nil for no emoji.
    private func pick(_ emoji: String?) {
        if let emoji { RecentEmoji().note(emoji) }
        choose(emoji)
    }
}
#endif
