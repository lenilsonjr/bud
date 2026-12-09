import Foundation

/// The colours an event draws in from its calendar's colour, which comes from the server and is
/// no token of the palette: a soft fill, the colour at low opacity as a thread's soft tone is;
/// and an ink for its line, its text and its calendar's dot that reads on that fill and on the
/// surfaces in light and dark, darkened or lightened from the colour as the palette's accents
/// are. Pure, so a test reads it on any platform; `Color` comes from it only in the views.
public struct CalendarTint: Equatable, Sendable {
    public let fill: Tone
    public let ink: Tone

    /// Each colour's tint, worked out once a run: the views ask for it every render.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: CalendarTint?] = [:]

    /// The tint of `hex`, from those already worked out when it was asked for before.
    public static func of(_ hex: String?) -> CalendarTint? {
        guard let hex else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let tint = known[hex] { return tint }
        let tint = CalendarTint(hex: hex)
        known[hex] = tint
        return tint
    }

    /// How opaque the fill is in each appearance, as the palette's soft tones are.
    static let fillAlpha = (light: 0.11, dark: 0.12)
    /// The contrast the ink keeps on its fill: what body text asks.
    static let inkContrast = 4.5

    /// The tint of a colour as a server writes it, `#RRGGBB` or `#RRGGBBAA`; nil for none or
    /// anything else, which draws in the neutral tone.
    public init?(hex: String?) {
        guard let hex = Swatch.hashed(hex), var base = Swatch(hex: hex) else { return nil }
        // A translucent colour on the server is still the calendar's colour: drawn solid.
        base.alpha = 1
        var softLight = base, softDark = base
        softLight.alpha = Self.fillAlpha.light
        softDark.alpha = Self.fillAlpha.dark
        fill = Tone(light: softLight, dark: softDark)
        let backdrop = Palette.surface
        ink = Tone(
            light: Self.ink(base, on: softLight.over(backdrop.light), towards: Swatch.black),
            dark: Self.ink(base, on: softDark.over(backdrop.dark), towards: Swatch.white))
    }

    /// The colour moved towards `end` a step at a time until it reads on `backdrop`; the first
    /// step that does, so a colour that reads already stays itself.
    static func ink(_ color: Swatch, on backdrop: Swatch, towards end: Swatch) -> Swatch {
        for step in 0...20 {
            let mixed = color.mixed(with: end, by: Double(step) / 20)
            if mixed.contrast(against: backdrop) >= inkContrast { return mixed }
        }
        return end
    }
}

extension Swatch {
    static let black = Swatch(hex: "#000000")!
    static let white = Swatch(hex: "#FFFFFF")!

    /// This colour moved towards another by `amount`, 0 itself and 1 the other.
    func mixed(with other: Swatch, by amount: Double) -> Swatch {
        var out = self
        out.red += (other.red - red) * amount
        out.green += (other.green - green) * amount
        out.blue += (other.blue - blue) * amount
        return out
    }
}

extension Tone {
    /// A tone from two swatches made at run time, as an event's tint is.
    init(light: Swatch, dark: Swatch) {
        self.light = light
        self.dark = dark
    }
}

#if canImport(SwiftUI)
import SwiftUI

extension CalendarTint {
    /// The fill and the ink as colours that follow the appearance.
    var fillColor: Color { Color(fill) }
    var inkColor: Color { Color(ink) }
}
#endif
