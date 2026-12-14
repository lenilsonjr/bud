import SwiftUI

/// Bud's colours on the watch, which links no BudKit: the same values as `Theme`'s tokens in
/// `Palette`, dark only, since the watch draws on black.
/// Black itself is the system's background. No colour of its own.
enum WatchTheme {
    /// ui-text, dark.
    static let text = Color(hex: 0xEDEDEB)
    /// ui-text-2, dark.
    static let text2 = Color(hex: 0xB5B5B0)
    /// ui-text-3, dark.
    static let text3 = Color(hex: 0x85857F)
    /// ui-leaf, dark: actions, the hint, and the mark of a line the iPhone has.
    static let leaf = Color(hex: 0x7FCB86)
    /// ui-raised, dark: the pill that opens the text entry.
    static let raised = Color(hex: 0x242424)
    /// ui-line-strong, dark: the hairline under each sent line.
    static let line = Color(hex: 0xFFFFFF, opacity: Double(0x26) / 255)
}

private extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}
