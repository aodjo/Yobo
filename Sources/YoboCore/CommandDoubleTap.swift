import Foundation

/** Detects complete, unmodified Command taps without consuming keyboard events. */
public struct CommandDoubleTap {
    public var interval: TimeInterval
    private var isDown = false
    private var pressTime: TimeInterval?
    private var previousRelease: TimeInterval?
    private var usedAsShortcut = false

    /**
     * Creates a detector with a configurable double-tap interval.
     *
     * Each press must also be released within 300 milliseconds to exclude holds.
     *
     * @param {TimeInterval} [interval=0.32] - The maximum gap between completed taps.
     * @example
     * var detector = CommandDoubleTap(interval: 0.4)
     */
    public init(interval: TimeInterval = 0.32) { self.interval = interval }

    /**
     * Discards partial gestures after interruptions such as system sleep.
     *
     * @returns {Void} No value.
     * @example
     * detector.reset()
     */
    public mutating func reset() {
        isDown = false
        pressTime = nil
        previousRelease = nil
        usedAsShortcut = false
    }

    /**
     * Invalidates a gesture when a normal key or mouse button is used.
     *
     * Calling this for key-down events excludes normal shortcuts such as Cmd+C.
     *
     * @returns {Void} No value.
     * @example
     * detector.keyPressed()
     */
    public mutating func keyPressed() {
        usedAsShortcut = true
        previousRelease = nil
    }

    /**
     * Processes a modifier transition and recognizes the second completed tap.
     *
     * Holds, modifier chords, and incomplete presses do not trigger a result.
     * A successful gesture clears its history to avoid triggering on a third tap.
     *
     * @param {Bool} command - Whether either Command key is currently held.
     * @param {Bool} otherModifiers - Whether Shift, Option, Control, or Function is held.
     * @param {TimeInterval} time - The monotonic timestamp of the event.
     * @returns {Bool} True exactly once for a valid pair of taps.
     * @example
     * let triggered = detector.flagsChanged(command: false, otherModifiers: false, time: 1.2)
     */
    public mutating func flagsChanged(command: Bool, otherModifiers: Bool, time: TimeInterval) -> Bool {
        if otherModifiers {
            usedAsShortcut = true
            previousRelease = nil
        }
        if command && !isDown {
            isDown = true
            pressTime = time
            usedAsShortcut = otherModifiers
            return false
        }
        guard !command && isDown else { return false }
        isDown = false
        defer { pressTime = nil; usedAsShortcut = false }
        guard !usedAsShortcut, !otherModifiers, let pressTime,
              time - pressTime < 0.30 else {
            previousRelease = nil
            return false
        }
        if let previousRelease, time - previousRelease <= interval {
            self.previousRelease = nil
            return true
        }
        previousRelease = time
        return false
    }
}
