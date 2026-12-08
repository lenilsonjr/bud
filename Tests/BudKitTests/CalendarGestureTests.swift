import XCTest
@testable import BudKit

/// The swipe and the pinch on the calendar: one step per swipe whatever its momentum, one rung
/// per pinch, vertical scrolling left alone, and nothing while a bud is carried.
final class CalendarGestureTests: XCTestCase {
    typealias Event = (dx: Double, dy: Double, phase: CalendarGesture.Phase)

    /// A two-finger swipe to the left as a trackpad reports it: a short start, the fingers'
    /// travel, the lift, and a long momentum tail that runs far past the threshold again.
    private let swipeLeft: [Event] = [
        (-1, 0, .began), (-4, 0.5, .changed), (-9, 0, .changed), (-14, -1, .changed), (-18, 0, .changed),
        (-22, 0.5, .changed), (-16, 0, .changed), (-6, 0, .changed), (0, 0, .ended),
    ] + Array(repeating: (-25, 0, .momentum), count: 30) + [(-3, 0, .momentum), (0, 0, .momentum)]

    private func run(_ events: [Event], on gesture: inout CalendarGesture) -> [CalendarGesture.Swipe] {
        events.map { gesture.swipe(dx: $0.dx, dy: $0.dy, phase: $0.phase) }
    }

    func testOneSwipeIsOneStepHoweverLongTheMomentum() {
        var gesture = CalendarGesture()
        let out = run(swipeLeft, on: &gesture)
        XCTAssertEqual(out.map(\.step).filter { $0 != 0 }, [1])
        // The momentum of a swipe the calendar took is the calendar's too.
        XCTAssertTrue(out.suffix(32).allSatisfy { $0.consumes && $0.step == 0 })
    }

    func testSwipeRightStepsBack() {
        var gesture = CalendarGesture()
        let right = swipeLeft.map { (dx: -$0.dx, dy: $0.dy, phase: $0.phase) }
        XCTAssertEqual(run(right, on: &gesture).map(\.step).filter { $0 != 0 }, [-1])
    }

    func testTwoSwipesAreTwoSteps() {
        var gesture = CalendarGesture()
        let steps = run(swipeLeft + swipeLeft, on: &gesture).map(\.step).filter { $0 != 0 }
        XCTAssertEqual(steps, [1, 1])
    }

    func testAShortSwipeDoesNothing() {
        var gesture = CalendarGesture()
        let out = run([(-5, 0, .began), (-20, 0, .changed), (0, 0, .ended), (-40, 0, .momentum)], on: &gesture)
        XCTAssertEqual(out.map(\.step), [0, 0, 0, 0])
    }

    func testVerticalScrollingPassesThrough() {
        var gesture = CalendarGesture()
        let down: [Event] = [(0, -3, .began), (1, -12, .changed), (-30, -60, .changed), (-90, -40, .changed), (0, 0, .ended), (0, -30, .momentum)]
        let out = run(down, on: &gesture)
        XCTAssertEqual(out.map(\.step), [0, 0, 0, 0, 0, 0])
        XCTAssertFalse(out.contains { $0.consumes })
    }

    func testSlantedTravelIsNotHorizontal() {
        var gesture = CalendarGesture()
        // Wider than tall, but not clearly so: the view under it keeps the scroll.
        let out = run([(-8, -7, .began), (-80, -70, .changed), (0, 0, .ended)], on: &gesture)
        XCTAssertEqual(gesture.axis, nil)
        XCTAssertFalse(out.contains { $0.consumes || $0.step != 0 })
    }

    func testEventsBeforeTheAxisIsDecidedPass() {
        var gesture = CalendarGesture()
        XCTAssertEqual(gesture.swipe(dx: -2, dy: 0, phase: .began), CalendarGesture.Swipe(step: 0, consumes: false))
        XCTAssertEqual(gesture.swipe(dx: -5, dy: 0, phase: .changed), CalendarGesture.Swipe(step: 0, consumes: true))
    }

    func testNothingFiresWhileACarryIsInProgress() {
        var gesture = CalendarGesture()
        gesture.carrying = true
        let out = run(swipeLeft, on: &gesture)
        XCTAssertFalse(out.contains { $0.step != 0 || $0.consumes })
        XCTAssertEqual(gesture.pinch(by: 0.2, phase: .began), 0)
        XCTAssertEqual(gesture.pinch(by: 0.4, phase: .changed), 0)
    }

    func testACarryThatStartsMidSwipeSpoilsIt() {
        var gesture = CalendarGesture()
        _ = gesture.swipe(dx: -10, dy: 0, phase: .began)
        gesture.carrying = true
        XCTAssertEqual(gesture.swipe(dx: -80, dy: 0, phase: .changed).step, 0)
        gesture.carrying = false
        XCTAssertEqual(gesture.swipe(dx: -80, dy: 0, phase: .changed).step, 0)
        _ = gesture.swipe(dx: 0, dy: 0, phase: .ended)
        // The next swipe is clean again.
        XCTAssertEqual(run(swipeLeft, on: &gesture).map(\.step).filter { $0 != 0 }, [1])
    }

    // MARK: Touch

    func testATouchDragPagesOnceByItsTranslation() {
        var gesture = CalendarGesture()
        let steps = [-24.0, -40, -61, -90, -150, -300].map { gesture.drag(x: $0, y: 2) }
        XCTAssertEqual(steps, [0, 0, 1, 0, 0, 0])
        gesture.endDrag()
        XCTAssertEqual([30.0, 70].map { gesture.drag(x: $0, y: 0) }, [0, -1])
    }

    func testAVerticalTouchDragDoesNotPage() {
        var gesture = CalendarGesture()
        let steps = [(4.0, -24.0), (70, -120), (200, -140)].map { gesture.drag(x: $0.0, y: $0.1) }
        XCTAssertEqual(steps, [0, 0, 0])
    }

    func testATouchDragOverACarryDoesNotPage() {
        var gesture = CalendarGesture()
        gesture.carrying = true
        XCTAssertEqual([-24.0, -80, -200].map { gesture.drag(x: $0, y: 0) }, [0, 0, 0])
    }

    // MARK: Pinch

    func testOnePinchIsOneRung() {
        var gesture = CalendarGesture()
        let apart = [gesture.pinch(by: 0.05, phase: .began)] + [0.08, 0.1, 0.2, 0.3].map { gesture.pinch(by: $0, phase: .changed) }
        XCTAssertEqual(apart, [0, 0, 0, 1, 0])
        XCTAssertEqual(gesture.pinch(by: 0, phase: .ended), 0)
        let together = [gesture.pinch(by: -0.1, phase: .began)] + [-0.1, -0.1, -0.2].map { gesture.pinch(by: $0, phase: .changed) }
        XCTAssertEqual(together, [0, 0, -1, 0])
    }

    func testAPinchThatComesBackDoesNothing() {
        var gesture = CalendarGesture()
        let out = [gesture.pinch(by: 0.1, phase: .began), gesture.pinch(by: 0.1, phase: .changed), gesture.pinch(by: -0.2, phase: .changed)]
        XCTAssertEqual(out, [0, 0, 0])
    }

    func testATouchPinchByScale() {
        var gesture = CalendarGesture()
        XCTAssertEqual([1.05, 1.15, 1.3, 1.8].map { gesture.pinch(scale: $0) }, [0, 0, 1, 0])
        gesture.endPinch()
        XCTAssertEqual([0.9, 0.8, 0.7].map { gesture.pinch(scale: $0) }, [0, 0, -1])
    }

    // MARK: The ladder

    func testTheRangeLadder() {
        var range = CalendarRange.year
        var inward: [CalendarRange] = [range]
        while let next = range.zoomedIn { inward.append(next); range = next }
        XCTAssertEqual(inward, [.year, .quarter, .month, .week, .day])
        var outward: [CalendarRange] = [range]
        while let next = range.zoomedOut { outward.append(next); range = next }
        XCTAssertEqual(outward, [.day, .week, .month, .quarter, .year])
        XCTAssertEqual(CalendarRange.custom.zoomedIn, .month)
        XCTAssertEqual(CalendarRange.custom.zoomedOut, .year)
        XCTAssertNil(CalendarRange.day.zoomed(by: 1))
        XCTAssertNil(CalendarRange.year.zoomed(by: -1))
        XCTAssertEqual(CalendarRange.month.zoomed(by: 1), .week)
        XCTAssertEqual(CalendarRange.month.zoomed(by: -1), .quarter)
    }

    /// A pinch keeps the day the calendar looks at: each rung's span still holds it.
    func testAZoomKeepsTheFocusedDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        calendar.firstWeekday = 2
        let focus = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 9))!
        var state = CalendarState(range: .year)
        var gesture = CalendarGesture()
        for _ in 0..<5 {
            _ = gesture.pinch(by: 0, phase: .began)
            let rung = gesture.pinch(by: 0.5, phase: .changed)
            _ = gesture.pinch(by: 0, phase: .ended)
            if let next = state.range.zoomed(by: rung) { state.range = next }
            XCTAssertTrue(state.range.interval(containing: focus, calendar: calendar).contains(focus))
        }
        XCTAssertEqual(state.range, .day)
        XCTAssertEqual(state.range.title(for: focus, calendar: calendar), "Wednesday, 18 November 2026")
    }
}
