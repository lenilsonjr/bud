import Foundation

/// Whether a text is one emoji: what a bud's `emoji` may hold. The same rule as the core's: a
/// pictograph with its presentation and skin tone marks, pictographs joined by zero-width
/// joiners, a flag of two regional indicators or of tag letters, or a keycap. Text around it, or
/// a second emoji, is not.
public enum BudEmoji {
    public static func isOne(_ text: String) -> Bool {
        let scalars = text.unicodeScalars.map(\.value)
        guard !scalars.isEmpty else { return false }
        if scalars.count == 2, scalars.allSatisfy(isRegional) { return true }
        if let key = scalars.first, "0123456789#*".unicodeScalars.contains(where: { $0.value == key }) {
            let rest = Array(scalars.dropFirst())
            return rest == [keycap] || rest == [emojiStyle, keycap]
        }
        if scalars.count > 2, scalars.first == blackFlag, scalars.last == cancelTag {
            return scalars.dropFirst().dropLast().allSatisfy { (0xE0020...0xE007E).contains($0) }
        }
        return joined(scalars[...])
    }

    private static let zwj: UInt32 = 0x200D
    private static let textStyle: UInt32 = 0xFE0E
    private static let emojiStyle: UInt32 = 0xFE0F
    private static let keycap: UInt32 = 0x20E3
    private static let blackFlag: UInt32 = 0x1F3F4
    private static let cancelTag: UInt32 = 0xE007F

    private static func isRegional(_ c: UInt32) -> Bool { (0x1F1E6...0x1F1FF).contains(c) }
    private static func isSkinTone(_ c: UInt32) -> Bool { (0x1F3FB...0x1F3FF).contains(c) }

    private static let pictographs: [ClosedRange<UInt32>] = [
        0x00A9...0x00A9, 0x00AE...0x00AE, 0x203C...0x203C, 0x2049...0x2049, 0x2122...0x2122,
        0x2139...0x2139, 0x2194...0x2199, 0x21A9...0x21AA, 0x231A...0x231B, 0x2328...0x2328,
        0x23CF...0x23CF, 0x23E9...0x23F3, 0x23F8...0x23FA, 0x24C2...0x24C2, 0x25AA...0x25AB,
        0x25B6...0x25B6, 0x25C0...0x25C0, 0x25FB...0x25FE, 0x2600...0x27BF, 0x2934...0x2935,
        0x2B05...0x2B07, 0x2B1B...0x2B1C, 0x2B50...0x2B50, 0x2B55...0x2B55, 0x3030...0x3030,
        0x303D...0x303D, 0x3297...0x3297, 0x3299...0x3299, 0x1F000...0x1FAFF,
    ]

    private static func isPictograph(_ c: UInt32) -> Bool {
        pictographs.contains { $0.contains(c) } && !isRegional(c) && !isSkinTone(c)
    }

    /// Pictographs, each with an optional style and skin tone, joined by zero-width joiners.
    private static func joined(_ scalars: ArraySlice<UInt32>) -> Bool {
        var rest = scalars
        while true {
            guard let first = rest.popFirst(), isPictograph(first) else { return false }
            if let mark = rest.first, mark == emojiStyle || mark == textStyle || isSkinTone(mark) { rest.removeFirst() }
            guard let next = rest.popFirst() else { return true }
            guard next == zwj else { return false }
        }
    }
}
