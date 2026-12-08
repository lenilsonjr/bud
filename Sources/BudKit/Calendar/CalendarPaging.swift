#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Whether a bud is in hand on the calendar. The carries in the grid and the hours mark it, so a
/// swipe or a drag that runs alongside one never pages the calendar under it.
final class CalendarCarry {
    var active = false
}

struct CalendarCarryKey: EnvironmentKey {
    static let defaultValue: CalendarCarry? = nil
}

extension EnvironmentValues {
    var calendarCarry: CalendarCarry? {
        get { self[CalendarCarryKey.self] }
        set { self[CalendarCarryKey.self] = newValue }
    }
}

/// The calendar's swipe and pinch. On a Mac a two-finger swipe steps the range and a pinch
/// changes it, read from the trackpad's events under the grid so clicks, drags and menus still
/// reach it. On a touch screen a horizontal drag and a pinch do the same, alongside the grid's
/// own gestures. Neither runs while `isActive` is off, as when Go anywhere or a dialog covers
/// the calendar; a still picture has neither.
struct CalendarPaging: ViewModifier {
    let carry: CalendarCarry
    var isActive = true
    /// One step back, -1, or forward, +1.
    let onStep: (Int) -> Void
    let onZoom: (CalendarZoom) -> Void
    @Environment(\.stillPicture) private var still
    #if os(macOS)
    @State private var trackpad = TrackpadPaging()
    #else
    @State private var gesture = CalendarGesture()
    /// On while the drag or the pinch runs; they go off when it ends or is cancelled, which
    /// tells the reducer its gesture is over.
    @GestureState private var dragging = false
    @GestureState private var pinching = false
    #endif

    func body(content: Content) -> some View {
        if still {
            content
        } else {
            #if os(macOS)
            content.background(EventCatcher(matching: [.scrollWheel, .magnify], isActive: isActive) { event in
                trackpad.take(event, carrying: carry.active, onStep: onStep, onZoom: onZoom)
            })
            #else
            content
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .updating($dragging) { _, state, _ in state = true }
                        .onChanged { value in
                            guard isActive else { return }
                            gesture.carrying = carry.active
                            let step = gesture.drag(x: value.translation.width, y: value.translation.height)
                            if step != 0 { onStep(step) }
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($pinching) { _, state, _ in state = true }
                        .onChanged { value in
                            guard isActive else { return }
                            gesture.carrying = carry.active
                            if let zoom = gesture.pinch(scale: value.magnification) { onZoom(zoom) }
                        }
                )
                .onChange(of: dragging) { _, now in if !now { gesture.endDrag() } }
                .onChange(of: pinching) { _, now in if !now { gesture.endPinch() } }
            #endif
        }
    }
}

#if os(macOS)
/// The trackpad's side of the calendar's gestures: each scroll or magnify event over the grid
/// told to the reducer. Clearly horizontal swipes are kept; everything else passes on, and so
/// does the end of any gesture the view under the grid saw begin.
final class TrackpadPaging {
    private var gesture = CalendarGesture()

    func take(_ event: NSEvent, carrying: Bool, onStep: (Int) -> Void, onZoom: (CalendarZoom) -> Void) -> NSEvent? {
        gesture.carrying = carrying
        switch event.type {
        case .scrollWheel:
            // A wheel without phases is a mouse's: it scrolls as it always has.
            guard event.hasPreciseScrollingDeltas, let phase = Self.phase(of: event) else { return event }
            // The fingers' own direction, whichever way the system scrolls content.
            let dx = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
            let swipe = gesture.swipe(dx: Double(dx), dy: Double(event.scrollingDeltaY), phase: phase)
            if swipe.step != 0 { onStep(swipe.step) }
            return swipe.consumes ? nil : event
        case .magnify:
            guard let phase = Self.phase(of: event) else { return event }
            if let zoom = gesture.pinch(by: Double(event.magnification), phase: phase) { onZoom(zoom) }
            return carrying ? event : nil
        default:
            return event
        }
    }

    private static func phase(of event: NSEvent) -> CalendarGesture.Phase? {
        if !event.momentumPhase.isEmpty { return .momentum }
        let phase = event.phase
        if phase.contains(.began) { return .began }
        if phase.contains(.changed) || phase.contains(.stationary) { return .changed }
        if phase.contains(.ended) || phase.contains(.cancelled) { return .ended }
        return nil
    }
}
#endif
#endif
