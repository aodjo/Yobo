import XCTest
@testable import YoboCore

final class YoboCoreTests: XCTestCase {
    /**
     * Verifies that two pure taps trigger once and a third tap does not retrigger.
     *
     * @returns {Void} No value; assertions report failures to XCTest.
     * @example
     * swift test --filter testTwoCleanCommandPresses
     */
    func testTwoCleanCommandPresses() {
        var detector = CommandDoubleTap()
        XCTAssertFalse(detector.flagsChanged(command: true, otherModifiers: false, time: 0))
        XCTAssertFalse(detector.flagsChanged(command: false, otherModifiers: false, time: 0.05))
        XCTAssertFalse(detector.flagsChanged(command: true, otherModifiers: false, time: 0.15))
        XCTAssertTrue(detector.flagsChanged(command: false, otherModifiers: false, time: 0.20))
        XCTAssertFalse(detector.flagsChanged(command: true, otherModifiers: false, time: 0.25))
        XCTAssertFalse(detector.flagsChanged(command: false, otherModifiers: false, time: 0.30))
    }

    /**
     * Verifies that keyboard shortcuts and modifier chords cannot invoke Yobo.
     *
     * @returns {Void} No value; assertions report failures to XCTest.
     * @example
     * swift test --filter testCommandShortcutAndModifiedPressDoNotTrigger
     */
    func testCommandShortcutAndModifiedPressDoNotTrigger() {
        var detector = CommandDoubleTap()
        _ = detector.flagsChanged(command: true, otherModifiers: false, time: 0)
        detector.keyPressed()
        XCTAssertFalse(detector.flagsChanged(command: false, otherModifiers: false, time: 0.05))
        _ = detector.flagsChanged(command: true, otherModifiers: false, time: 0.1)
        XCTAssertFalse(detector.flagsChanged(command: false, otherModifiers: false, time: 0.15))
        _ = detector.flagsChanged(command: true, otherModifiers: true, time: 0.2)
        XCTAssertFalse(detector.flagsChanged(command: false, otherModifiers: false, time: 0.25))
    }

    /**
     * Verifies that slow taps and a held Command key are rejected.
     *
     * @returns {Void} No value; assertions report failures to XCTest.
     * @example
     * swift test --filter testSlowAndHeldCommandDoNotTrigger
     */
    func testSlowAndHeldCommandDoNotTrigger() {
        var detector = CommandDoubleTap()
        _ = detector.flagsChanged(command: true, otherModifiers: false, time: 0)
        _ = detector.flagsChanged(command: false, otherModifiers: false, time: 0.05)
        _ = detector.flagsChanged(command: true, otherModifiers: false, time: 0.6)
        XCTAssertFalse(detector.flagsChanged(command: false, otherModifiers: false, time: 0.65))
        _ = detector.flagsChanged(command: true, otherModifiers: false, time: 0.7)
        XCTAssertFalse(detector.flagsChanged(command: false, otherModifiers: false, time: 1.4))
    }

    /**
     * Verifies that an interrupted expansion reverses without jumping and settles.
     *
     * @returns {Void} No value; assertions report failures to XCTest.
     * @example
     * swift test --filter testSpringReversalStaysContinuousAndSettles
     */
    func testSpringReversalStaysContinuousAndSettles() {
        var spring = Spring(150)
        spring.target = 440
        for _ in 0..<12 { spring.step(dt: 1 / 120) }
        let midValue = spring.value
        XCTAssertGreaterThan(midValue, 150)
        XCTAssertLessThan(midValue, 440)
        spring.target = 150
        XCTAssertEqual(spring.value, midValue)
        for _ in 0..<240 { spring.step(dt: 1 / 120) }
        XCTAssertTrue(spring.settled)
        XCTAssertEqual(spring.value, 150)
    }

    /**
     * Verifies persisted deadlines, paused time, and one-shot completion behavior.
     *
     * @returns {Void} No value; assertions report failures to XCTest.
     * @throws {Error} Encoding or decoding the focus clock unexpectedly fails.
     * @example
     * swift test --filter testFocusClockSurvivesElapsedTimeAndPause
     */
    func testFocusClockSurvivesElapsedTimeAndPause() throws {
        let now = Date(timeIntervalSince1970: 1000)
        var clock = FocusClock(minutes: 5)
        clock.start(at: now)
        let restored = try JSONDecoder().decode(FocusClock.self, from: JSONEncoder().encode(clock))
        XCTAssertEqual(restored.secondsLeft(at: now.addingTimeInterval(90)), 210)
        clock.pause(at: now.addingTimeInterval(90))
        XCTAssertEqual(clock.secondsLeft(at: now.addingTimeInterval(500)), 210)
        clock.start(at: now.addingTimeInterval(500))
        XCTAssertTrue(clock.tick(at: now.addingTimeInterval(711)))
        XCTAssertFalse(clock.tick(at: now.addingTimeInterval(712)))
        clock.reset()
        XCTAssertEqual(clock.remaining, 300)
    }
}
