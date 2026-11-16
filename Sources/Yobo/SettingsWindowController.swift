import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController {
    /**
     * Creates a standard settings window sharing the island's live preferences.
     *
     * Closing the window retains its content and model so subsequent presentations
     * reuse the same window without resetting preferences or the selected utility.
     *
     * @param {YoboModel} model - The shared preferences and utility state.
     * @example
     * let settings = SettingsWindowController(model: model)
     */
    init(model: YoboModel) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Yobo 설정"
        window.identifier = NSUserInterfaceItemIdentifier("yobo.settings")
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.minSize = NSSize(width: 760, height: 500)
        window.backgroundColor = NSColor(red: 0.105, green: 0.105, blue: 0.115, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        let hosting = NSHostingView(rootView: SettingsView(model: model).ignoresSafeArea())
        hosting.sizingOptions = []
        window.contentView = hosting
        window.center()
        window.setFrameAutosaveName("Yobo.Settings")
        super.init(window: window)
    }

    /**
     * Rejects archived construction of the programmatic settings window.
     *
     * @param {NSCoder} coder - An unsupported archived representation.
     * @returns {SettingsWindowController?} Always nil.
     * @example
     * let settings = SettingsWindowController(model: model)
     */
    required init?(coder: NSCoder) { return nil }

    /**
     * Presents the existing settings window and gives its controls keyboard focus.
     *
     * A minimized or previously closed window is restored instead of creating a
     * duplicate. The island's current utility and dimensions are left untouched.
     *
     * @returns {Void} No value.
     * @example
     * settings.present()
     */
    func present() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
