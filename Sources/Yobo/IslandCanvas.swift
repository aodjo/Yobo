import AppKit
import QuartzCore

@MainActor
final class IslandCanvas: NSView {
    let surface: IslandSurface
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /**
     * Creates a stationary transparent canvas containing the animated island.
     *
     * The window and this canvas keep their size throughout a transition. Only the
     * child surface changes size, so the compositor never relocates the top edge.
     *
     * @param {YoboModel} model - The utility state rendered inside the island.
     * @example
     * panel.contentView = IslandCanvas(model: model)
     */
    init(model: YoboModel) {
        surface = IslandSurface(model: model)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.masksToBounds = true
        addSubview(surface)
    }

    /**
     * Rejects archived construction of the programmatic animation canvas.
     *
     * @param {NSCoder} coder - An unsupported archived representation.
     * @returns {IslandCanvas?} Always nil.
     * @example
     * let canvas = IslandCanvas(model: model)
     */
    required init?(coder: NSCoder) { return nil }

    /**
     * Resizes the visible island while keeping its top edge at the canvas origin.
     *
     * Coordinates are snapped to backing pixels. Disabling implicit Core Animation
     * actions keeps the model spring as the only source of spatial movement.
     *
     * @param {CGSize} size - The spring's current width and height.
     * @returns {Void} No value; the enclosing window frame remains unchanged.
     * @example
     * canvas.setIslandSize(CGSize(width: 317, height: 35))
     */
    func setIslandSize(_ size: CGSize) {
        let scale = window?.backingScaleFactor ?? 1
        let snapped = CGSize(width: (size.width * scale).rounded() / scale,
                             height: (size.height * scale).rounded() / scale)
        let x = ((bounds.width - snapped.width) * scale / 2).rounded() / scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.frame = CGRect(origin: CGPoint(x: x, y: 0), size: snapped)
        surface.updateGeometry()
        surface.layoutSubtreeIfNeeded()
        CATransaction.commit()
    }

    /**
     * Tests the painted island rather than the larger transparent canvas.
     *
     * @param {NSPoint} screenPoint - A global AppKit pointer coordinate.
     * @returns {Bool} True only inside the island's visible outline.
     * @example
     * panel.ignoresMouseEvents = !canvas.containsIsland(at: NSEvent.mouseLocation)
     */
    func containsIsland(at screenPoint: NSPoint) -> Bool {
        guard let window else { return false }
        let local = surface.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        return IslandShape().path(in: surface.bounds).contains(local)
    }

    /**
     * Forwards input only to visible utility controls inside the island.
     *
     * Window-level mouse transparency separately allows clicks in empty margins
     * to reach the application underneath the canvas.
     *
     * @param {NSPoint} point - The hit-test location in the parent view's coordinates.
     * @returns {NSView?} The utility control under the point, or nil outside the island.
     * @example
     * let control = canvas.hitTest(pointer)
     */
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard surface.frame.contains(local) else { return nil }
        return super.hitTest(point)
    }
}
