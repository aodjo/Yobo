import AppKit
import SwiftUI
import QuartzCore

@MainActor
final class IslandSurface: NSView {
    private let backplate = CAShapeLayer()
    private let hosting: NSHostingView<IslandView>
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /**
     * Creates a native backplate and a transparent, top-aligned SwiftUI content layer.
     *
     * The backplate follows the child surface synchronously rather than waiting
     * for published SwiftUI state. The enclosing canvas and window stay stationary.
     *
     * @param {YoboModel} model - The utility state shared with the hosted interface.
     * @example
     * panel.contentView = IslandSurface(model: model)
     */
    init(model: YoboModel) {
        hosting = NSHostingView(rootView: IslandView(model: model))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        backplate.fillColor = NSColor(Palette.background).cgColor
        backplate.zPosition = -1
        layer?.addSublayer(backplate)
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        addSubview(hosting)
    }

    /**
     * Disables storyboard decoding for this programmatically constructed surface.
     *
     * @param {NSCoder} coder - The unsupported archived representation.
     * @returns {IslandSurface?} Always nil; Yobo constructs its panel in code.
     * @example
     * let surface = IslandSurface(model: model)
     */
    required init?(coder: NSCoder) { return nil }

    /**
     * Keeps the backplate and hosted controls aligned with the child surface bounds.
     *
     * Shape size and hosting bounds are committed in the same native animation
     * transaction, including when the child surface's active spring reverses.
     *
     * @returns {Void} No value.
     * @example
     * surface.updateGeometry()
     */
    func updateGeometry() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backplate.frame = bounds
        backplate.path = IslandShape().path(in: bounds).cgPath
        hosting.frame = bounds
        CATransaction.commit()
    }

    /**
     * Synchronizes the native shape after AppKit-driven bounds changes.
     *
     * @returns {Void} No value.
     * @example
     * surface.needsLayout = true
     */
    override func layout() {
        super.layout()
        updateGeometry()
    }
}
