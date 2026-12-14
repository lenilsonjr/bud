import SwiftUI

/// Bud's colours on the watch, which links no BudKit: the same values as `Theme`'s tokens in
/// `Palette`, dark only, since the watch draws on black. No colour of its own.
enum WatchTheme {
    /// ui-text, dark.
    static let text = Color(hex: 0xEDEDEB)
    /// ui-text-2, dark.
    static let text2 = Color(hex: 0xB5B5B0)
    /// ui-text-3, dark.
    static let text3 = Color(hex: 0x85857F)
    /// ui-leaf, dark: actions and the mark of a line the iPhone has.
    static let leaf = Color(hex: 0x7FCB86)
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
