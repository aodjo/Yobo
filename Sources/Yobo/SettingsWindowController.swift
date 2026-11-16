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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 210),
                              styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Yobo 설정"
        window.identifier = NSUserInterfaceItemIdentifier("yobo.settings")
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: SettingsView(model: model)
            .padding(24)
            .frame(width: 560, height: 210)
            .background(Palette.background)
            .environment(\.colorScheme, .dark)
            .tint(Palette.accent))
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
