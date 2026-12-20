import Foundation

public struct FocusClock: Codable {
    public var duration: TimeInterval
    public private(set) var remaining: TimeInterval
    public private(set) var deadline: Date?
    public private(set) var completed = false

    /**
     * Creates a paused focus session using a positive duration.
     *
     * @param {Int} [minutes=25] - The session duration in minutes.
     * @example
     * var clock = FocusClock(minutes: 15)
     */
    public init(minutes: Int = 25) {
        self.init(seconds: minutes * 60)
    }

    /**
     * Creates a paused session for a custom countdown.
     *
     * Nonpositive durations are clamped to keep progress calculations defined.
     *
     * @param {Int} seconds - The requested countdown in seconds.
     * @example
     * let clock = FocusClock(seconds: 90)
     */
    public init(seconds: Int) {
        duration = Double(max(1, seconds))
        remaining = duration
    }

    public var running: Bool { deadline != nil }
    /**
     * Calculates the remaining time from a persisted wall-clock deadline.
     *
     * Paused sessions retain their saved duration, and overdue sessions return zero.
     *
     * @param {Date} now - The wall-clock time to evaluate.
     * @returns {TimeInterval} A nonnegative remaining duration in seconds.
     * @example
     * let seconds = clock.secondsLeft(at: Date())
     */
    public func secondsLeft(at now: Date) -> TimeInterval {
        max(0, deadline.map { $0.timeIntervalSince(now) } ?? remaining)
    }
    /**
     * Starts or resumes the session, restarting completed sessions at full duration.
     *
     * @param {Date} now - The time from which the deadline is calculated.
     * @returns {Void} No value.
     * @example
     * clock.start(at: Date())
     */
    public mutating func start(at now: Date) {
        if completed { remaining = duration; completed = false }
        deadline = now.addingTimeInterval(remaining)
    }
    /**
     * Freezes the current remainder and clears the active deadline.
     *
     * @param {Date} now - The time at which the session is paused.
     * @returns {Void} No value.
     * @example
     * clock.pause(at: Date())
     */
    public mutating func pause(at now: Date) {
        remaining = secondsLeft(at: now)
        deadline = nil
    }
    /**
     * Marks an overdue running session complete exactly once.
     *
     * @param {Date} now - The current wall-clock time.
     * @returns {Bool} True only when this call transitions the session to completion.
     * @example
     * let justFinished = clock.tick(at: Date())
     */
    @discardableResult public mutating func tick(at now: Date) -> Bool {
        guard running, secondsLeft(at: now) <= 0 else { return false }
        deadline = nil
        remaining = 0
        completed = true
        return true
    }
    /**
     * Resets the session and optionally replaces its preset duration.
     *
     * @param {Int?} [minutes=nil] - A new duration; nil preserves the existing one.
     * @returns {Void} No value.
     * @example
     * clock.reset(minutes: 50)
     */
    public mutating func reset(minutes: Int? = nil) {
        if let minutes { duration = Double(minutes) * 60 }
        remaining = duration
        deadline = nil
        completed = false
    }
}
