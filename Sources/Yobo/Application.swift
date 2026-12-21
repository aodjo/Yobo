import AppKit
import SwiftUI
import YoboCore

@main
enum Yobo {
    /**
     * Starts the native utility application and its top-anchored panel.
     *
     * @returns {Void} Runs until the user quits Yobo.
     * @example
     * open build/Yobo.app
     */
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class IslandPanel: NSPanel {
    weak var typingReceiver: AIComposerTextView?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /**
     * Restores direct typing after music content has taken keyboard focus.
     *
     * The original printable event continues through AppKit and the native input
     * method after restoring the mounted composer. Shortcuts, navigation keys,
     * other text editors, closed islands, and file previews retain their routing.
     *
     * @param {NSEvent} event - The native event addressed to this island window.
     * @returns {Void} No value; each event is dispatched exactly once.
     * @example
     * panel.sendEvent(keyEvent)
     */
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, isKeyWindow,
           let editor = typingReceiver, editor.window === self, editor.wantsFocus,
           firstResponder !== editor, (firstResponder as? NSTextView)?.isEditable != true,
           event.modifierFlags.intersection([.command, .control, .function]).isEmpty,
           let characters = event.characters, !characters.isEmpty,
           characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            makeFirstResponder(editor)
        }
        super.sendEvent(event)
    }

    /**
     * Allows the borderless panel to reach the physical display edge above the menu bar.
     *
     * AppKit's default visible-frame constraint can leave a gap under the menu bar.
     * Yobo computes its own display-relative frame, including the physical notch.
     *
     * @param {NSRect} frameRect - The requested top-attached window frame.
     * @param {NSScreen?} screen - The display proposed by AppKit.
     * @returns {NSRect} The unmodified frame with no menu-bar inset.
     * @example
     * panel.setFrame(topAttachedFrame, display: true)
     */
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /**
     * Routes Escape to the island's collapse action instead of closing its window.
     *
     * @param {Any?} sender - The responder issuing the cancel command.
     * @returns {Void} No value.
     * @example
     * panel.cancelOperation(nil)
     */
    override func cancelOperation(_ sender: Any?) { (NSApp.delegate as? AppDelegate)?.collapse() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = YoboModel()
    private var panel: IslandPanel!
    private lazy var accessSetup = AccessSetupController(model: model)
    private var settingsController: SettingsWindowController?
    private var screen: NSScreen?
    private var previousApp: NSRunningApplication?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var springTimer: Timer?
    private var lastFrameTime = ProcessInfo.processInfo.systemUptime
    private var width = Spring(160)
    private var height = Spring(34)
    private var detector = CommandDoubleTap()
    private var outsideClick = OutsideClickGesture()
    private let fileDragMonitor = FileDragMonitor()
    private var suspendCollapse = false
    private var isFirstLaunch = false

    /**
     * Constructs the island, restores local state, and installs passive input monitors.
     *
     * First launch offers optional system access setup when permission is missing.
     * Subsequent launches retain the last utility and remain compact.
     *
     * @param {Notification} notification - AppKit's application launch notification.
     * @returns {Void} No value.
     * @example
     * NSApplication.shared.delegate = AppDelegate()
     */
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "dev.aodjo.Yobo")
            .filter({ $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }).isEmpty else {
            NSApp.terminate(nil)
            return
        }
        isFirstLaunch = !UserDefaults.standard.bool(forKey: "hasLaunched")
        model.onToggle = { [weak self] in self?.toggle() }
        model.onRevealForDrop = { [weak self] in
            self?.outsideClick.drag()
            self?.expand(activate: false)
        }
        model.onResize = { [weak self] in self?.retarget() }
        model.onOpenAccessSetup = { [weak self] in self?.accessSetup.present(openSettings: true) }
        model.onOpenSettings = { [weak self] in self?.openSettings() }
        model.onSuspendCollapse = { [weak self] suspended in self?.suspendCollapse = suspended }
        fileDragMonitor.onBegin = { [weak self] in self?.model.beginFileDragPreview() }
        fileDragMonitor.onEnd = { [weak self] in self?.model.endFileDragPreview() }
        fileDragMonitor.onUpdate = { [weak self] in self?.updatePointerTracking() }
        fileDragMonitor.onRelease = { [weak self] in self?.finishOutsideClick() }
        configureScreen()
        panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Yobo"
        panel.identifier = NSUserInterfaceItemIdentifier("yobo.island")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.contentView = IslandCanvas(model: model)
        width = Spring(model.compactPresentationSize.width)
        height = Spring(model.compactPresentationSize.height)
        positionCanvas()
        applyFrame()
        panel.orderFrontRegardless()
        model.updates.start()
        installMenu()
        installMonitors()
        let focusObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                    object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackFocusTransfer() }
        }
        observers.append(focusObserver)
        let displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.configureScreen()
                self?.positionCanvas()
                self?.retarget()
            }
        }
        observers.append(displayObserver)
        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.detector.reset()
                self?.configureScreen()
                self?.positionCanvas()
                self?.retarget()
            }
        }
        observers.append(wakeObserver)
        UserDefaults.standard.set(true, forKey: "hasLaunched")
        if CommandLine.arguments.contains("--access-setup") {
            accessSetup.present(openSettings: true)
        } else if isFirstLaunch && !model.trusted {
            accessSetup.present(openSettings: false)
        } else if isFirstLaunch || CommandLine.arguments.contains("--expanded") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.expand() }
        }
    }

    /**
     * Cleans up event observers, active file scopes, and persisted utility state.
     *
     * @param {Notification} notification - AppKit's termination notification.
     * @returns {Void} No value.
     * @example
     * NSApp.terminate(nil)
     */
    func applicationWillTerminate(_ notification: Notification) {
        monitors.forEach { NSEvent.removeMonitor($0) }
        observers.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
        springTimer?.invalidate()
        fileDragMonitor.stop(notify: false)
        model.shutdown()
    }

    /**
     * Reopens the existing island when the application is launched again.
     *
     * @param {NSApplication} sender - The running application.
     * @param {Bool} flag - Whether AppKit considers a window visible.
     * @returns {Bool} False because Yobo handles reopening itself.
     * @example
     * open build/Yobo.app
     */
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        expand()
        return false
    }

    /**
     * Gives explicit application activation a visible, keyboard-ready destination.
     *
     * A borderless accessory panel does not automatically become key when macOS
     * activates its application. Opening it here enables normal keyboard input
     * after an external launch or accessibility-driven activation.
     * A visible settings window takes precedence so its controls retain focus.
     *
     * @param {Notification} notification - The application activation notification.
     * @returns {Void} No value.
     * @example
     * NSApp.activate(ignoringOtherApps: true)
     */
    func applicationDidBecomeActive(_ notification: Notification) {
        if let settings = settingsController?.window, settings.isVisible,
           settings.isKeyWindow || !model.expanded {
            settings.makeKeyAndOrderFront(nil)
            return
        }
        guard panel != nil else { return }
        if !model.expanded { expand() }
        panel.makeKeyAndOrderFront(nil)
    }

    /**
     * Computes the panel's physical notch clearance and display attachment point.
     *
     * An active built-in display takes priority, including after the laptop lid
     * reopens. Otherwise the previous active external display is retained so
     * application focus changes cannot move the island between monitors.
     *
     * @returns {Void} No value.
     * @example
     * configureScreen()
     */
    private func configureScreen() {
        screen = IslandScreenSelection.preferredScreen(in: NSScreen.screens, retaining: screen, main: NSScreen.main)
        guard let screen else { return }
        let inset = screen.safeAreaInsets.top
        let notch = max(0, screen.frame.width - (screen.auxiliaryTopLeftArea?.width ?? screen.frame.width) - (screen.auxiliaryTopRightArea?.width ?? 0))
        model.notchWidth = inset > 0 ? notch : 0
        model.compactSize = inset > 0 && notch > 0 ? CGSize(width: notch, height: inset) : YoboModel.minimalCompactSize
    }

    /**
     * Toggles the panel without replacing its view or losing utility state.
     *
     * @returns {Void} No value.
     * @example
     * toggle()
     */
    @objc private func toggle() { model.expanded ? collapse() : expand() }

    /**
     * Expands the island, optionally granting it keyboard focus.
     *
     * The previously active app is remembered so collapse can restore its focus.
     * Repeated calls while open preserve that original application reference.
     * File-drop reveals retain the source application's focus and drag session.
     *
     * @param {Bool} [activate=true] - Whether to activate Yobo and take keyboard focus.
     * @param {Bool} [revealUnread=true] - Whether an unread reply can replace the previous Home surface.
     * @returns {Void} No value.
     * @example
     * expand()
     */
    private func expand(activate: Bool = true, revealUnread: Bool = true) {
        guard !model.expanded else { return }
        outsideClick.reset()
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = frontmost }
        model.contextApp = previousApp
        model.resumeIsland(revealUnread: activate && revealUnread)
        model.hovered = false
        retarget()
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    /**
     * Collapses the panel while retaining every utility's contents and active timer.
     *
     * @param {Bool} [restoreFocus=true] - Restore the previous app only for keyboard or explicit dismissal.
     * @returns {Void} No value. Outside clicks retain their chosen destination.
     * @example
     * collapse()
     */
    func collapse(restoreFocus: Bool = true) {
        guard model.expanded, !suspendCollapse, !model.fileDragActive else { return }
        outsideClick.reset()
        let shouldRestore = NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        model.expanded = false
        model.hovered = false
        panel.resignKey()
        retarget()
        if restoreFocus && shouldRestore { previousApp?.activate(options: []) }
    }

    /**
     * Retargets the existing spring so rapid toggles remain position-continuous.
     *
     * System and app motion-reduction preferences bypass spatial animation.
     *
     * @returns {Void} No value.
     * @example
     * retarget()
     */
    private func retarget() {
        let target = model.expanded ? model.expandedSize : CGSize(width: model.compactPresentationSize.width + (model.hovered ? 6 : 0), height: model.compactPresentationSize.height)
        width.target = target.width
        height.target = target.height
        guard panel != nil else { return }
        if model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            width = Spring(target.width)
            height = Spring(target.height)
            springTimer?.invalidate()
            springTimer = nil
            applyFrame()
            return
        }
        guard springTimer == nil else { return }
        lastFrameTime = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.animateFrame() }
        }
        springTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /**
     * Advances both panel dimensions using the elapsed monotonic frame time.
     *
     * The timer stops entirely after settling and restarts on the next interaction.
     *
     * @returns {Void} No value.
     * @example
     * animateFrame()
     */
    private func animateFrame() {
        let time = ProcessInfo.processInfo.systemUptime
        let dt = time - lastFrameTime
        lastFrameTime = time
        width.step(dt: dt, speed: model.speed)
        height.step(dt: dt, speed: model.speed)
        applyFrame()
        if width.settled && height.settled {
            springTimer?.invalidate()
            springTimer = nil
            panel.invalidateShadow()
        }
    }

    /**
     * Positions the fixed animation canvas flush with the physical display top.
     *
     * This runs at launch and when displays change. Ordinary animation never
     * changes the window frame, preventing compositor gaps during live resizing.
     *
     * @returns {Void} No value.
     * @example
     * positionCanvas()
     */
    private func positionCanvas() {
        guard let screen, let panel else { return }
        let canvasSize = CGSize(width: max(model.expandedSize.width, model.compactPresentationSize.width) + 24,
                                height: max(Utility.allCases.map(\.height).max() ?? 0, YoboModel.aiConversationHeight) + YoboModel.navigationRevealHeight + 24)
        panel.setFrame(NSRect(x: screen.frame.midX - canvasSize.width / 2,
                              y: screen.frame.maxY - canvasSize.height,
                              width: canvasSize.width, height: canvasSize.height), display: false)
    }

    /**
     * Applies the spring to the child surface inside a stationary window.
     *
     * Both the native backplate and hosted controls share the child's top origin.
     * Transparent canvas margins pass mouse events to the underlying application.
     *
     * @returns {Void} No value.
     * @example
     * applyFrame()
     */
    private func applyFrame() {
        guard let panel, let canvas = panel.contentView as? IslandCanvas else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.setIslandSize(CGSize(width: width.value, height: height.value))
        panel.ignoresMouseEvents = !canvas.containsIsland(at: NSEvent.mouseLocation)
        CATransaction.commit()
        panel.displayIfNeeded()
    }

    /**
     * Routes pointer input using the current visible island rather than the canvas.
     *
     * Global mouse movement remains observable while the window ignores input, so
     * moving into the island restores clicks and file drops without stealing focus.
     *
     * @returns {Void} No value.
     * @example
     * updatePointerTracking()
     */
    private func updatePointerTracking() {
        guard let panel, let canvas = panel.contentView as? IslandCanvas else { return }
        let inside = canvas.containsIsland(at: NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside
        let hovered = inside && !model.expanded
        if model.hovered != hovered {
            model.hovered = hovered
            retarget()
        }
    }

    /**
     * Installs local and global passive monitors without swallowing Command shortcuts.
     *
     * Global keyboard observation depends on the user's Accessibility permission;
     * mouse interaction remains usable without that permission.
     *
     * @returns {Void} No value.
     * @example
     * installMonitors()
     */
    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown,
                                         .mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in self?.handle(event, local: false) }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event, local: true)
            return event
        }) { monitors.append(monitor) }
    }

    /**
     * Recovers the first outside press when another window takes key status.
     *
     * A nonactivating panel can lose the initial mouse-down during focus transfer.
     * Only a held outside press starts tracking. Keyboard focus changes, settings
     * and already tracked drags must not arm a second dismissal.
     *
     * @returns {Void} No value. Actual dismissal waits for release.
     * @example
     * trackFocusTransfer()
     */
    private func trackFocusTransfer() {
        guard model.expanded, !suspendCollapse, !model.dragging, !model.fileDragActive,
              !fileDragMonitor.trackingPress, NSEvent.pressedMouseButtons & 1 != 0,
              let canvas = panel.contentView as? IslandCanvas,
              !canvas.containsIsland(at: NSEvent.mouseLocation) else { return }
        if let settings = settingsController?.window, settings.isVisible,
           settings.frame.contains(NSEvent.mouseLocation) { return }
        outsideClick.begin(outside: true, enabled: true, at: NSEvent.mouseLocation)
        fileDragMonitor.beginPress()
    }

    /**
     * Resolves a mouse-up from AppKit or the physical button monitor.
     *
     * The gesture consumes its pending state exactly once. A second notification
     * for the same release cannot close a reopened panel or interrupt a drop.
     *
     * @returns {Void} No value. Focus remains with the clicked window.
     * @example
     * finishOutsideClick()
     */
    private func finishOutsideClick() {
        guard let canvas = panel.contentView as? IslandCanvas,
              outsideClick.end(outside: !canvas.containsIsland(at: NSEvent.mouseLocation)),
              !suspendCollapse, !model.dragging else { return }
        collapse(restoreFocus: false)
    }

    /**
     * Interprets pure Command taps, Escape, and clicks outside the island.
     *
     * @param {NSEvent} event - An observed event that will continue to its normal recipient.
     * @param {Bool} local - Whether the event belongs to Yobo's application.
     * @returns {Void} No value.
     * @example
     * handle(event, local: true)
     */
    private func handle(_ event: NSEvent, local: Bool) {
        if event.type == .leftMouseDown && !local { fileDragMonitor.beginPress() }
        if event.type == .keyDown && event.keyCode == 53 { fileDragMonitor.stop() }
        if local, let settings = settingsController?.window, event.window === settings {
            switch event.type {
            case .flagsChanged: break
            case .keyDown:
                detector.keyPressed()
                if event.keyCode == 53 { settings.performClose(nil) }
                return
            default:
                outsideClick.reset()
                return
            }
        }
        switch event.type {
        case .mouseMoved, .rightMouseDragged:
            updatePointerTracking()
        case .leftMouseDragged:
            outsideClick.move(to: NSEvent.mouseLocation)
            fileDragMonitor.poll()
            updatePointerTracking()
        case .leftMouseUp:
            updatePointerTracking()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                if NSEvent.pressedMouseButtons & 1 == 0 { self?.model.endFileDragPreview() }
            }
            if fileDragMonitor.trackingPress { fileDragMonitor.poll(buttonDown: false) }
            else { finishOutsideClick() }
        case .flagsChanged:
            detector.interval = model.doubleTapInterval
            let others = event.modifierFlags.intersection([.shift, .control, .option, .function])
            if detector.flagsChanged(command: event.modifierFlags.contains(.command), otherModifiers: !others.isEmpty, time: event.timestamp) {
                if model.expanded { collapse() }
                else { expand(revealUnread: false) }
            }
        case .keyDown:
            detector.keyPressed()
            if local && event.keyCode == 53 && !(panel.firstResponder is AIComposerTextView) { collapse() }
        case .leftMouseDown:
            detector.keyPressed()
            updatePointerTracking()
            if let canvas = panel.contentView as? IslandCanvas {
                let point = NSEvent.mouseLocation
                outsideClick.begin(outside: !canvas.containsIsland(at: point),
                                   enabled: model.expanded && !suspendCollapse && !model.dragging, at: point)
            }
        case .rightMouseDown:
            outsideClick.reset()
            detector.keyPressed()
            updatePointerTracking()
            if model.expanded && !suspendCollapse,
               let canvas = panel.contentView as? IslandCanvas,
               !canvas.containsIsland(at: NSEvent.mouseLocation) { collapse(restoreFocus: false) }
        default: break
        }
    }

    /**
     * Installs standard editing shortcuts without creating a menu-bar status icon.
     *
     * @returns {Void} No value.
     * @example
     * installMenu()
     */
    private func installMenu() {
        let menu = NSMenu(title: "Yobo")
        let applicationItem = NSMenuItem(title: "Yobo", action: nil, keyEquivalent: "")
        let application = NSMenu(title: "Yobo")
        let settings = NSMenuItem(title: "설정…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        application.addItem(settings)
        application.addItem(.separator())
        application.addItem(NSMenuItem(title: "Yobo 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        applicationItem.submenu = application
        menu.addItem(applicationItem)
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: #selector(AIComposerTextView.undo(_:)), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: #selector(AIComposerTextView.redo(_:)), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }

    /**
     * Opens the shared settings window from navigation or the application menu.
     *
     * Repeated requests focus the existing window without switching or resizing
     * the island. Settings clicks do not participate in outside-click dismissal.
     *
     * @returns {Void} No value.
     * @example
     * openSettings()
     */
    @objc private func openSettings() {
        outsideClick.reset()
        if settingsController == nil { settingsController = SettingsWindowController(model: model) }
        settingsController?.present()
    }

}
