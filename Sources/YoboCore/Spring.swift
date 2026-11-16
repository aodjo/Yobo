import Foundation

/** An interruptible spring that preserves its position and velocity when retargeted. */
public struct Spring {
    public var value: Double
    public var velocity: Double = 0
    public var target: Double

    /**
     * Creates a stationary spring at its initial target.
     *
     * @param {Double} value - The starting position and target.
     * @example
     * var width = Spring(160)
     */
    public init(_ value: Double) { self.value = value; self.target = value }
    public var settled: Bool { abs(value - target) < 0.08 && abs(velocity) < 0.25 }

    /**
     * Advances a nearly critically damped spring with stable integration substeps.
     *
     * Large frame gaps are clamped to prevent jumps after a busy frame or sleep.
     * Settled values snap exactly to the target so the animation timer can stop.
     *
     * @param {Double} dt - Elapsed monotonic time in seconds.
     * @param {Double} [speed=1] - The user's motion-speed multiplier.
     * @returns {Void} No value.
     * @example
     * width.target = 432
     * width.step(dt: 1.0 / 120.0)
     */
    public mutating func step(dt: Double, speed: Double = 1) {
        let delta = min(max(dt, 0), 1.0 / 30.0)
        let frequency = 20.0 * speed
        for _ in 0..<4 {
            let h = delta / 4
            let acceleration = frequency * frequency * (target - value) - 1.88 * frequency * velocity
            velocity += acceleration * h
            value += velocity * h
        }
        if settled { value = target; velocity = 0 }
    }
}
