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
/// own gestures. A still picture has neither.
struct CalendarPaging: ViewModifier {
    let carry: CalendarCarry
    /// One step back, -1, or forward, +1.
    let onStep: (Int) -> Void
    /// One rung in, +1, or out, -1.
    let onZoom: (Int) -> Void
    @Environment(\.stillPicture) private var still
    #if !os(macOS)
    @State private var gesture = CalendarGesture()
    #endif

    func body(content: Content) -> some View {
        if still {
            content
        } else {
            #if os(macOS)
            content.background(CalendarGestureCatcher(carrying: { carry.active }, onStep: onStep, onZoom: onZoom))
            #else
            content
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { value in
                            gesture.carrying = carry.active
                            let step = gesture.drag(x: value.translation.width, y: value.translation.height)
                            if step != 0 { onStep(step) }
                        }
                        .onEnded { _ in
                            gesture.endDrag()
                            carry.active = false
                        }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            gesture.carrying = carry.active
                            let rung = gesture.pinch(scale: value.magnification)
                            if rung != 0 { onZoom(rung) }
                        }
                        .onEnded { _ in gesture.endPinch() }
                )
            #endif
        }
    }
}

#if os(macOS)
/// Reads the trackpad's scroll and magnify events over the calendar through a local monitor, so
/// the view never takes a click and the scroll views inside still get what they scroll. Clearly
/// horizontal swipes, and their momentum, are kept; everything else passes on.
struct CalendarGestureCatcher: NSViewRepresentable {
    var carrying: () -> Bool
    var onStep: (Int) -> Void
    var onZoom: (Int) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.carrying = carrying
        view.onStep = onStep
        view.onZoom = onZoom
    }

    final class CatcherView: NSView {
        var carrying: () -> Bool = { false }
        var onStep: (Int) -> Void = { _ in }
        var onZoom: (Int) -> Void = { _ in }
        private var gesture = CalendarGesture()
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                stop()
            } else if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                    guard let self else { return event }
                    return self.handle(event)
                }
            }
        }

        private func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return event }
            gesture.carrying = carrying()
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
                let rung = gesture.pinch(by: Double(event.magnification), phase: phase)
                if rung != 0 { onZoom(rung) }
                return gesture.carrying ? event : nil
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
}
#endif
#endif
