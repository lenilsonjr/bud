#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The ring around the line or row the keyboard is on.
struct SelectionRing: View {
    var body: some View {
        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            .strokeBorder(Theme.leaf, lineWidth: 2)
            .padding(.horizontal, -8)
            .allowsHitTesting(false)
    }
}

extension View {
    /// Rings the view while `on`.
    func selectionRing(_ on: Bool) -> some View {
        overlay { if on { SelectionRing() } }
    }

    /// The day face's keys on a view that has the keyboard: each press as the table names it,
    /// read into an action by `read`, run by `perform`, which says whether it used the key. A
    /// held key repeats only an action that `DayKeyAction.repeats`; any other runs once a press.
    func onDayKeys<Action: DayKeyAction>(
        _ read: @escaping (Key) -> Action?, perform: @escaping (Action) -> Bool
    ) -> some View {
        onKeyPress(phases: [.down, .repeat]) { press in
            guard let key = Key(press), let action = read(key), press.phase == .down || action.repeats else { return .ignored }
            return perform(action) ? .handled : .ignored
        }
    }
}
#endif
