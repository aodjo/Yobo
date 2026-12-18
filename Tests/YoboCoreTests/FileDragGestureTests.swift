import XCTest
@testable import YoboCore

final class FileDragGestureTests: XCTestCase {
    /**
     * Verifies that old file data and text selections never reveal a file tray.
     *
     * @returns {Void} No value; XCTest reports a false file-drag activation.
     * @example
     * swift test --filter testStaleAndTextDragsAreIgnored
     */
    func testStaleAndTextDragsAreIgnored() {
        var gesture = FileDragGesture()
        gesture.begin(changeCount: 10)
        XCTAssertNil(gesture.sample(changeCount: 10, buttonDown: true, containsFiles: true))
        XCTAssertNil(gesture.sample(changeCount: 11, buttonDown: true, containsFiles: false))
        XCTAssertNil(gesture.sample(changeCount: 11, buttonDown: false, containsFiles: false))
        XCTAssertFalse(gesture.active)
    }

    /**
     * Verifies one reveal for a fresh file generation and one end on release.
     *
     * A following ordinary drag must not reuse the previous file payload.
     *
     * @returns {Void} No value; XCTest reports repeated or stale transitions.
     * @example
     * swift test --filter testFreshFileDragStartsAndEndsOnce
     */
    func testFreshFileDragStartsAndEndsOnce() {
        var gesture = FileDragGesture()
        gesture.begin(changeCount: 10)
        XCTAssertEqual(gesture.sample(changeCount: 11, buttonDown: true, containsFiles: true), .began)
        XCTAssertNil(gesture.sample(changeCount: 12, buttonDown: true, containsFiles: true))
        XCTAssertEqual(gesture.sample(changeCount: 12, buttonDown: false, containsFiles: true), .ended)
        XCTAssertNil(gesture.sample(changeCount: 12, buttonDown: false, containsFiles: true))
        gesture.begin(changeCount: 12)
        XCTAssertNil(gesture.sample(changeCount: 12, buttonDown: true, containsFiles: true))
    }

    /**
     * Verifies that Escape or shutdown invalidates subsequent events from a drag.
     *
     * @returns {Void} No value; XCTest reports a preview resurrected after cancellation.
     * @example
     * swift test --filter testCancelledFileDragCannotRestartItself
     */
    func testCancelledFileDragCannotRestartItself() {
        var gesture = FileDragGesture()
        gesture.begin(changeCount: 20)
        _ = gesture.sample(changeCount: 21, buttonDown: true, containsFiles: true)
        XCTAssertTrue(gesture.cancel())
        XCTAssertNil(gesture.sample(changeCount: 22, buttonDown: true, containsFiles: true))
        XCTAssertFalse(gesture.cancel())
    }
}
