import CoreGraphics
import XCTest
@testable import YoboCore

final class OutsideClickGestureTests: XCTestCase {
    /**
     * Checks the first outside click after interacting with the island.
     *
     * Small pointer drift must not suppress dismissal. A real drag remains
     * protected even if the pointer returns or Finder identifies a file early.
     *
     * @returns {Void} No value. XCTest reports incorrectly classified gestures.
     * @example
     * swift test --filter testOutsideClickToleratesPointerDrift
     */
    func testOutsideClickToleratesPointerDrift() {
        var gesture = OutsideClickGesture()
        let start = CGPoint(x: -120, y: 300)
        gesture.begin(outside: false, enabled: true)
        XCTAssertFalse(gesture.end(outside: false))
        gesture.begin(outside: true, enabled: true, at: start)
        gesture.move(to: CGPoint(x: -119, y: 300))
        XCTAssertTrue(gesture.end(outside: true))
        gesture.begin(outside: true, enabled: true, at: start)
        for offset in 1...4 { gesture.move(to: CGPoint(x: -120 + offset, y: 300)) }
        gesture.move(to: start)
        XCTAssertFalse(gesture.end(outside: true))
        gesture.begin(outside: true, enabled: true, at: start)
        gesture.drag()
        XCTAssertFalse(gesture.end(outside: true))
    }

    /**
     * Verifies that an ordinary outside click closes once on release.
     *
     * @returns {Void} No value; XCTest reports an incorrect dismissal decision.
     * @example
     * swift test --filter testOrdinaryOutsideClick
     */
    func testOrdinaryOutsideClick() {
        var gesture = OutsideClickGesture()
        gesture.begin(outside: true, enabled: true)
        XCTAssertTrue(gesture.end(outside: true))
        XCTAssertFalse(gesture.end(outside: true))
    }

    /**
     * Verifies that dragging from Finder keeps the panel open through release.
     *
     * The next ordinary click must still dismiss normally, preventing a drag
     * cancellation from leaving outside-click handling permanently disabled.
     *
     * @returns {Void} No value; XCTest reports a panel-closing drag gesture.
     * @example
     * swift test --filter testExternalDragKeepsPanelOpen
     */
    func testExternalDragKeepsPanelOpen() {
        var gesture = OutsideClickGesture()
        gesture.begin(outside: true, enabled: true)
        gesture.drag()
        XCTAssertFalse(gesture.end(outside: true))
        XCTAssertFalse(gesture.end(outside: false))
        gesture.begin(outside: true, enabled: true)
        XCTAssertTrue(gesture.end(outside: true))
    }

    /**
     * Verifies inside interactions, native pickers, and explicit cancellation.
     *
     * @returns {Void} No value; XCTest reports dismissal of a protected interaction.
     * @example
     * swift test --filter testProtectedAndCancelledClicks
     */
    func testProtectedAndCancelledClicks() {
        var gesture = OutsideClickGesture()
        gesture.begin(outside: false, enabled: true)
        gesture.drag()
        XCTAssertFalse(gesture.end(outside: true))
        gesture.begin(outside: true, enabled: false)
        XCTAssertFalse(gesture.end(outside: true))
        gesture.begin(outside: true, enabled: true)
        XCTAssertFalse(gesture.end(outside: false))
        gesture.begin(outside: true, enabled: true)
        gesture.reset()
        XCTAssertFalse(gesture.end(outside: true))
    }
}
