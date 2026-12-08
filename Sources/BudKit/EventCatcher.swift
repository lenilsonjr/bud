#if canImport(SwiftUI) && os(macOS)
import AppKit
import SwiftUI

/// The events SwiftUI does not hand out, a trackpad's scrolls and pinches, read inside a view's
/// frame through a local monitor. The view never takes a hit test, so clicks, drags and menus
/// reach what is drawn over it. `handle` returns the event to pass it on, or nil to keep it;
/// while `isActive` is off every event passes untouched.
struct EventCatcher: NSViewRepresentable {
    var matching: NSEvent.EventTypeMask
    var isActive = true
    var handle: (NSEvent) -> NSEvent?

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView(matching: matching)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.isActive = isActive
        view.handle = handle
    }

    final class CatcherView: NSView {
        let matching: NSEvent.EventTypeMask
        var isActive = true
        var handle: (NSEvent) -> NSEvent? = { $0 }
        private var monitor: Any?

        init(matching: NSEvent.EventTypeMask) {
            self.matching = matching
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                stop()
            } else if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: matching) { [weak self] event in
                    guard let self else { return event }
                    return self.take(event)
                }
            }
        }

        private func take(_ event: NSEvent) -> NSEvent? {
            guard isActive, let window, event.window === window, !isHiddenOrHasHiddenAncestor,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return event }
            return handle(event)
        }

        private func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}
#endif
