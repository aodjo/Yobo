import Foundation

public struct FileDragGesture {
    public enum Transition: Equatable { case began, ended }
    public private(set) var active = false
    private var initialChangeCount: Int?

    /**
     * Creates an inactive detector without accessing a system pasteboard.
     *
     * @example
     * var gesture = FileDragGesture()
     */
    public init() {}

    /**
     * Records the drag pasteboard generation at the start of a mouse press.
     *
     * Existing file data from an earlier drag cannot activate this gesture.
     *
     * @param {Int} changeCount - The pasteboard generation before the drag starts.
     * @returns {Void} No value; the next fresh file generation may activate it.
     * @example
     * gesture.begin(changeCount: 10)
     */
    public mutating func begin(changeCount: Int) {
        initialChangeCount = changeCount
        active = false
    }

    /**
     * Detects a fresh file drag and its eventual release.
     *
     * Text drags, stale file data, and ordinary clicks never activate a preview.
     * Release ends an active drag even if the source app intercepts mouse-up events.
     *
     * @param {Int} changeCount - The current drag pasteboard generation.
     * @param {Bool} buttonDown - Whether the primary mouse button is still held.
     * @param {Bool} containsFiles - Whether fresh pasteboard data advertises file URLs.
     * @returns {Transition?} A single start or end event, or nil for no change.
     * @example
     * let event = gesture.sample(changeCount: 11, buttonDown: true, containsFiles: true)
     */
    public mutating func sample(changeCount: Int, buttonDown: Bool, containsFiles: Bool) -> Transition? {
        guard let initialChangeCount else { return nil }
        if !buttonDown { return cancel() ? .ended : nil }
        if !active && changeCount != initialChangeCount && containsFiles {
            active = true
            return .began
        }
        return nil
    }

    /**
     * Clears a press or drag after cancellation or monitor shutdown.
     *
     * @returns {Bool} Whether an active preview needs to be dismissed.
     * @example
     * let wasActive = gesture.cancel()
     */
    @discardableResult public mutating func cancel() -> Bool {
        let previous = active
        active = false
        initialChangeCount = nil
        return previous
    }
}
