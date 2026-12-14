import Foundation
#if canImport(Combine)
import Combine
#endif

/// How the app is drawn: with the system, or always light or dark.
public enum Appearance: String, CaseIterable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
}

#if canImport(Combine)
/// The person's choices, kept in `UserDefaults` and read through the environment. Each has a
/// default, so a fresh install and an old one both work. A layout under test goes here as a flag
/// until one way is kept.
@MainActor
public final class Flags: ObservableObject {
    public static let shared = Flags()

    enum Key {
        static let appearance = "bud.appearance"
        static let classic = "bud.classic"
    }

    private let defaults: UserDefaults

    @Published public var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    /// The views from before the sidebar: the canvas, Board, the Files tree, the Inbox page and
    /// the lenses, under the bar that switches between them. Off, the Mac opens on the sidebar.
    @Published public var classic: Bool {
        didSet { defaults.set(classic, forKey: Key.classic) }
    }

    /// The hours the day and week grids show when nothing falls outside them.
    @Published public var dayHours: DayHours {
        didSet { dayHours.save(to: defaults) }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = defaults.string(forKey: Key.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
        classic = defaults.bool(forKey: Key.classic)
        dayHours = DayHours.read(from: defaults)
    }
}
#endif

#if canImport(SwiftUI)
import SwiftUI

extension Appearance {
    /// The scheme to prefer: nil leaves it to the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
#endif
