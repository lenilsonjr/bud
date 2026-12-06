#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// What a view asks of the platform it runs on.
enum Platform {
    /// Whether this is the Mac: a pointer to hover with, and Finder to reveal in. Touch shows a
    /// row's buttons always.
    #if os(macOS)
    static let mac = true
    #else
    static let mac = false
    #endif

    /// Puts a line on the system pasteboard.
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
#endif
