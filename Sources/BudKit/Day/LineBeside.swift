#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

extension VerticalAlignment {
    /// The page bar's line: the baseline of the page's name among its crumbs, which the
    /// sidebar's mark sits on.
    static let pageBarLine = VerticalAlignment(PageBarLine.self)
    /// The calendar's title line: the baseline of the range's title, which the Threads eyebrow
    /// sits on.
    static let calendarTitleLine = VerticalAlignment(CalendarTitleLine.self)
}

private enum PageBarLine: AlignmentID {
    static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.top] }
}

private enum CalendarTitleLine: AlignmentID {
    static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.top] }
}

/// Two columns side by side, each the full height: the leading one `width` wide, the trailing
/// one the rest. The leading one moves down until its `line` lies on the trailing one's, and
/// gives up that much of its height at the bottom, so a line in a sidebar sits on a line in the
/// page beside it. Where either column sets no such line, the two simply start at the top. The
/// band the move leaves over the leading column is the caller's to fill, under the layout.
struct LineBeside: SwiftUI.Layout {
    var width: CGFloat
    var line: VerticalAlignment

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let column = ProposedViewSize(width: width, height: bounds.height)
        let rest = ProposedViewSize(width: max(bounds.width - width, 0), height: bounds.height)
        var drop: CGFloat = 0
        if let own = subviews[0].dimensions(in: column)[explicit: line],
           let beside = subviews[1].dimensions(in: rest)[explicit: line] {
            drop = beside - own
        }
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + drop),
            proposal: ProposedViewSize(width: width, height: max(bounds.height - drop, 0)))
        subviews[1].place(at: CGPoint(x: bounds.minX + width, y: bounds.minY), proposal: rest)
    }
}

#if os(macOS)
import AppKit

/// Reports how far the window's close, minimise and zoom buttons reach from the window's
/// leading edge, read from the zoom button's frame once the view is in a window, as the view or
/// the window changes size, and as the window enters or leaves full screen. Nil when the window
/// shows none: in full screen, or with the buttons hidden.
struct WindowControlsReader: NSViewRepresentable {
    let report: (CGFloat?) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.report = report
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.report = report
    }

    final class ReaderView: NSView {
        var report: ((CGFloat?) -> Void)?
        private var watching: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watching.forEach { NotificationCenter.default.removeObserver($0) }
            watching = []
            guard let window else { return }
            let names = [NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification]
            watching = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.measure() }
                }
            }
            measure()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            measure()
        }

        /// Reads the buttons' reach and hands it on after this pass of layout.
        private func measure() {
            guard let window else { return }
            var end: CGFloat?
            if !window.styleMask.contains(.fullScreen),
               let zoom = window.standardWindowButton(.zoomButton), !zoom.isHidden, let holder = zoom.superview {
                end = holder.convert(zoom.frame, to: nil).maxX
            }
            let report = report
            DispatchQueue.main.async { report?(end) }
        }
    }
}
#endif
#endif
