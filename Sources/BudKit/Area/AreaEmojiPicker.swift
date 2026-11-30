#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The emoji an area or a folder wears before its name: one typed or pasted, or one of a few
/// to pick from, and Remove emoji when it has one. Anything that is not one emoji is ignored.
struct AreaEmojiPicker: View {
    let current: String?
    let choose: (String?) -> Void

    @State private var typed = ""

    static let offered = [
        "🌱", "🌿", "🌳", "🌻", "🏡", "💼", "📚", "📝", "🎨", "🎵", "🎬", "📷",
        "✈️", "🏃", "🍳", "💡", "🔧", "💻", "📈", "💰", "❤️", "⭐️", "🎯", "📦",
    ]

    var body: some View {
        TodoPickerPanel(title: "Emoji") {
            TextField("Type or paste one emoji", text: $typed)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
                .onSubmit { if BudEmoji.isOne(typed) { choose(typed) } }
                .onChange(of: typed) { _, now in if BudEmoji.isOne(now) { choose(now) } }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 2), count: 7), spacing: 2) {
                ForEach(Self.offered, id: \.self) { emoji in
                    Button { choose(emoji) } label: {
                        Text(emoji)
                            .font(Theme.font(TextStyle(typeface: .display, size: 20, weight: 400)))
                            .frame(width: 30, height: 30)
                            .background(emoji == current ? Theme.leafFill : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(emoji)
                }
            }
            .padding(.horizontal, 4)
            if current != nil {
                TodoPickerLine(icon: "xmark", title: "Remove emoji") { choose(nil) }
                    .padding(.top, 4)
            }
        }
    }
}
#endif
