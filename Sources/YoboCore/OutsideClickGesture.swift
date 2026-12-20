import CoreGraphics
import Foundation

public struct OutsideClickGesture {
    private var pressOrigin: CGPoint?
    private static let dragThreshold: CGFloat = 4 /** Ignore minor trackpad drift during a click. */

    /**
     * Creates a gesture with no pending outside click.
     *
     * @example
     * var gesture = OutsideClickGesture()
     */
    public init() {}

    /**
     * Records a possible outside click without dismissing before drag recognition.
     *
     * Starting a new press clears an earlier incomplete gesture. Disabled presses
     * include those made while the island is closed or a native picker is active.
     *
     * @param {Bool} outside - Whether the press starts outside the painted island.
     * @param {Bool} enabled - Whether outside-click dismissal is currently allowed.
     * @param {CGPoint} [at=.zero] - Screen position of the initial press.
     * @returns {Void} No value.
     * @example
     * gesture.begin(outside: true, enabled: true)
     */
    public mutating func begin(outside: Bool, enabled: Bool, at point: CGPoint = .zero) {
        pressOrigin = outside && enabled ? point : nil
    }

    /**
     * Distinguishes small movements during a click from an intentional drag.
     *
     * Distance is measured from the original press. Once a drag is recognized,
     * returning to the starting point cannot turn it back into a click.
     *
     * @param {CGPoint} point - Current screen position in points.
     * @returns {Void} No value. Confirmed file drags bypass this threshold.
     * @example
     * gesture.move(to: CGPoint(x: 2, y: 1))
     */
    public mutating func move(to point: CGPoint) {
        guard let origin = pressOrigin else { return }
        if hypot(point.x - origin.x, point.y - origin.y) >= Self.dragThreshold { drag() }
    }

    /**
     * Cancels dismissal when the press becomes a drag or enters a file-drop target.
     *
     * Cancellation persists through mouse release so Finder can complete the drop
     * even if its drag session intercepts later mouse events.
     *
     * @returns {Void} No value.
     * @example
     * gesture.drag()
     */
    public mutating func drag() { reset() }

    /**
     * Resolves an ordinary outside click on release and clears the pending gesture.
     *
     * @param {Bool} outside - Whether the release is outside the painted island.
     * @returns {Bool} True for an outside press and release with no intervening drag.
     * @example
     * let shouldClose = gesture.end(outside: true)
     */
    public mutating func end(outside: Bool) -> Bool {
        let result = pressOrigin != nil && outside
        reset()
        return result
    }

    /**
     * Clears a pending press when another action opens or closes the island.
     *
     * @returns {Void} No value.
     * @example
     * gesture.reset()
     */
    public mutating func reset() { pressOrigin = nil }
}
