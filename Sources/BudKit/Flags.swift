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

    /// The first hour line the day and week grids draw, 0 to 23. Set past the last, it moves
    /// the last along so an hour stays between them.
    @Published public var dayStartsHour: Int {
        didSet {
            let hours = DayHours(starts: dayStartsHour, ends: max(dayEndsHour, dayStartsHour + 1))
            if dayStartsHour != hours.first { dayStartsHour = hours.first }
            if dayEndsHour != hours.last { dayEndsHour = hours.last }
            hours.save(to: defaults)
        }
    }

    /// The last hour line the day and week grids draw, 1 to 24. Set before the first, it moves
    /// the first along so an hour stays between them.
    @Published public var dayEndsHour: Int {
        didSet {
            let hours = DayHours(starts: min(dayStartsHour, dayEndsHour - 1), ends: dayEndsHour)
            if dayEndsHour != hours.last { dayEndsHour = hours.last }
            if dayStartsHour != hours.first { dayStartsHour = hours.first }
            hours.save(to: defaults)
        }
    }

    /// Both hours at once, as a preset sets them.
    public var dayHours: DayHours {
        get { DayHours(starts: dayStartsHour, ends: dayEndsHour) }
        set {
            dayStartsHour = newValue.first
            dayEndsHour = newValue.last
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        appearance = defaults.string(forKey: Key.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
        classic = defaults.bool(forKey: Key.classic)
        let hours = DayHours.read(from: defaults)
        dayStartsHour = hours.first
        dayEndsHour = hours.last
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
