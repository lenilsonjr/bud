import Foundation

/// Turns a trackpad's or a touch screen's raw travel into calendar steps: a horizontal swipe
/// steps the range back or forward once, a pinch moves the range one rung along its ladder once.
/// It reads only numbers and phases, so the Mac's scroll events and the touch screen's drags
/// share one set of thresholds.
public struct CalendarGesture: Equatable, Sendable {
    /// Where an event sits in its gesture. A momentum event is the glide after the fingers lift.
    public enum Phase: Equatable, Sendable {
        case began, changed, ended, momentum
    }

    public enum Axis: Equatable, Sendable {
        case horizontal, vertical
    }

    /// What one scroll event does: the step to take, -1, 0 or +1, and whether the calendar
    /// keeps the event or lets the view under it scroll.
    public struct Swipe: Equatable, Sendable {
        public var step: Int
        public var consumes: Bool

        public init(step: Int, consumes: Bool) {
            self.step = step
            self.consumes = consumes
        }

        static let pass = Swipe(step: 0, consumes: false)
        static let keep = Swipe(step: 0, consumes: true)
    }

    /// The horizontal travel, in points, that makes one step.
    public static let travel: Double = 60
    /// The travel after which the gesture's axis is decided; before it every event passes.
    public static let lock: Double = 6
    /// How much wider than tall the travel must be to count as horizontal.
    public static let slant: Double = 1.5
    /// The magnification, summed over a pinch, that moves the range one rung.
    public static let squeeze: Double = 0.25
    /// How far a touch drag reads when it has just begun: its minimum distance and a little.
    public static let fresh: Double = 32

    /// Whether a bud is being carried. A gesture that sees a carry gives nothing until it ends.
    public var carrying = false

    /// The axis of the gesture under way, or of the last one while its momentum runs.
    public private(set) var axis: Axis? = nil
    private var x = 0.0
    private var y = 0.0
    private var swiping = false
    private var stepped = false
    private var spoiled = false
    /// Whether an event of this swipe went on to the view under it. A gesture the view saw
    /// begin, it sees end, momentum included, so it is never left half scrolled.
    private var leaked = false
    /// Whether the momentum after the last swipe is the calendar's.
    private var keepsMomentum = false
    /// The touch screen's last translation, for the drag that reports where it is, not how far
    /// it moved; nil between drags.
    private var dragAt: Point? = nil

    private var zoom = 0.0
    private var pinching = false
    private var zoomed = false
    private var pinchSpoiled = false
    /// The touch screen's last scale, which starts at 1; nil between pinches.
    private var scaleAt: Double? = nil

    public init() {}

    private struct Point: Equatable, Sendable {
        var x: Double
        var y: Double
        var length: Double { (x * x + y * y).squareRoot() }
    }

    // MARK: Swipe

    /// One scroll event of `dx`, `dy` points of finger travel; positive `dx` is the fingers
    /// moving right. Fingers moving left step forward, as a page turns in a book. One step per
    /// gesture; the momentum after it never steps. The calendar keeps a clearly horizontal
    /// gesture's events once its axis is known; the end and the momentum of one whose first
    /// events went on to the view under it go on there too. A pinch under way spoils the swipe.
    public mutating func swipe(dx: Double, dy: Double, phase: Phase) -> Swipe {
        switch phase {
        case .began:
            reset()
            return travel(dx: dx, dy: dy)
        case .changed:
            return travel(dx: dx, dy: dy)
        case .ended:
            let keeps = axis == .horizontal && !spoiled && !leaked
            let kept = axis
            reset()
            keepsMomentum = keeps
            axis = keeps ? kept : nil
            return keeps ? .keep : .pass
        case .momentum:
            return keepsMomentum ? .keep : .pass
        }
    }

    /// The touch screen's drag at `x`, `y` points from where it began: the same swipe, told
    /// as a translation. A short translation after a long one is a new drag whose end was
    /// never told, as when the last one was cancelled.
    public mutating func drag(x: Double, y: Double) -> Int {
        let now = Point(x: x, y: y)
        let last = dragAt
        dragAt = now
        guard let last, !(now.length <= Self.fresh && last.length >= Self.fresh + Self.travel) else {
            return swipe(dx: x, dy: y, phase: .began).step
        }
        return swipe(dx: x - last.x, dy: y - last.y, phase: .changed).step
    }

    /// The touch screen's drag lifts or is cancelled.
    public mutating func endDrag() {
        _ = swipe(dx: 0, dy: 0, phase: .ended)
        axis = nil
        keepsMomentum = false
        dragAt = nil
    }

    private mutating func travel(dx: Double, dy: Double) -> Swipe {
        swiping = true
        if carrying || pinching { spoiled = true }
        x += dx
        y += dy
        if axis == nil, abs(x) + abs(y) >= Self.lock {
            axis = abs(x) >= Self.slant * abs(y) ? .horizontal : .vertical
        }
        guard axis == .horizontal, !spoiled else {
            leaked = true
            return .pass
        }
        guard !stepped, abs(x) >= Self.travel else { return .keep }
        stepped = true
        return Swipe(step: x < 0 ? 1 : -1, consumes: true)
    }

    private mutating func reset() {
        axis = nil
        x = 0
        y = 0
        swiping = false
        stepped = false
        spoiled = false
        leaked = false
        keepsMomentum = false
    }

    // MARK: Pinch

    /// One magnification event of `delta`; positive is the fingers moving apart. Gives a zoom
    /// in or out once per pinch, when the pinch has gone far enough; nothing while a carry is
    /// in hand or after a swipe under way has stepped.
    public mutating func pinch(by delta: Double, phase: Phase) -> CalendarZoom? {
        switch phase {
        case .began:
            resetPinch()
        case .changed:
            break
        case .ended, .momentum:
            resetPinch()
            return nil
        }
        pinching = true
        if carrying || (swiping && stepped) { pinchSpoiled = true }
        zoom += delta
        guard !pinchSpoiled, !zoomed, abs(zoom) >= Self.squeeze else { return nil }
        zoomed = true
        return zoom > 0 ? .inward : .outward
    }

    /// The touch screen's pinch at `scale`, 1 where it began: the same pinch, told as a scale.
    /// A scale back near 1 after a far one is a new pinch whose end was never told.
    public mutating func pinch(scale: Double) -> CalendarZoom? {
        let last = scaleAt
        scaleAt = scale
        guard let last, !(abs(scale - 1) <= Self.squeeze / 5 && abs(last - 1) >= Self.squeeze) else {
            return pinch(by: scale - 1, phase: .began)
        }
        return pinch(by: scale - last, phase: .changed)
    }

    /// The touch screen's pinch lifts or is cancelled.
    public mutating func endPinch() {
        resetPinch()
        scaleAt = nil
    }

    private mutating func resetPinch() {
        zoom = 0
        pinching = false
        zoomed = false
        pinchSpoiled = false
    }
}

/// Which way a pinch moves the range along its ladder: in towards the day, out towards the year.
public enum CalendarZoom: Equatable, Sendable {
    case inward, outward
}

extension CalendarRange {
    /// The next range in, around the same day: year, quarter, month, week, day. Custom goes to
    /// the month; nil past the day.
    public var zoomedIn: CalendarRange? {
        switch self {
        case .year: return .quarter
        case .quarter: return .month
        case .month: return .week
        case .week: return .day
        case .day: return nil
        case .custom: return .month
        }
    }

    /// The next range out: day, week, month, quarter, year. Custom goes to the year; nil past
    /// the year.
    public var zoomedOut: CalendarRange? {
        switch self {
        case .day: return .week
        case .week: return .month
        case .month: return .quarter
        case .quarter: return .year
        case .year: return nil
        case .custom: return .year
        }
    }

    /// The next range the way `zoom` goes; nil at that end of the ladder.
    public func zoomed(_ zoom: CalendarZoom) -> CalendarRange? {
        switch zoom {
        case .inward: return zoomedIn
        case .outward: return zoomedOut
        }
    }
}
