import AppKit
import SwiftUI

/** Keeps the actual application bundle available while System Settings has focus. */
@MainActor
final class AccessSetupController {
    private let strip = NSPanel(contentRect: NSRect(origin: .zero, size: AccessStrip.size),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var tracking: Timer?
    private var session = AccessSession()
    private var navigationMonitor: Any?
    private var activationObserver: NSObjectProtocol?
    private var press: CGPoint?
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 284, height: 236),
                                styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)

    /**
     * Builds a reusable, movable setup panel with a native file drag source.
     *
     * @param {YoboModel} model - Supplies the live macOS trust status.
     * @example
     * let setup = AccessSetupController(model: model)
     */
    init(model: YoboModel) {
        strip.identifier = NSUserInterfaceItemIdentifier("yobo.accessStrip")
        strip.isReleasedWhenClosed = false
        strip.level = .floating
        strip.hidesOnDeactivate = false
        strip.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        strip.isOpaque = false
        strip.backgroundColor = .clear
        strip.hasShadow = true
        strip.contentView = NSHostingView(rootView: AccessStrip(model: model) { [weak self] in self?.stopTracking() })
        panel.title = "Yobo"
        panel.identifier = NSUserInterfaceItemIdentifier("yobo.accessSetup")
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = false
        panel.level = .normal
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = NSHostingView(rootView: AccessSetupView(model: model, open: { [weak self] in
            self?.present(openSettings: true)
        }, close: { [weak self] in self?.panel.close() }))
    }

    /**
     * Shows onboarding or follows the system pane after an explicit request.
     *
     * @param {Bool} openSettings - Whether to navigate to the privacy pane.
     * @returns {Void} Launch failure leaves the original instructions available.
     * @example
     * setup.present(openSettings: true)
     */
    func present(openSettings: Bool) {
        stopTracking()
        guard openSettings,
              NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!) else {
            panel.center()
            panel.orderFrontRegardless()
            return
        }
        if panel.isVisible { panel.orderBack(nil) }
        session = AccessSession()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, self.session.hasEnteredSettings,
                      let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier != "com.apple.systempreferences" else { return }
                self.stopTracking()
            }
        }
        navigationMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp, .otherMouseDown, .swipe, .keyDown]
        ) { [weak self] event in
            guard let self, self.tracking != nil else { return }
            switch event.type {
            case .leftMouseDown:
                self.press = NSEvent.mouseLocation
            case .leftMouseUp:
                guard let start = self.press else { return }
                self.press = nil
                let end = NSEvent.mouseLocation
                if hypot(end.x - start.x, end.y - start.y) < 5 { self.stopTracking() }
            default:
                self.stopTracking()
            }
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.followSettings()
            }
        }
        tracking = timer
        RunLoop.main.add(timer, forMode: .common)
        followSettings()
    }

    /**
     * Ends window sampling when the guide is dismissed or its target disappears.
     *
     * @returns {Void} No further timer callbacks are scheduled.
     * @example
     * stopTracking()
     */
    private func stopTracking() {
        tracking?.invalidate()
        tracking = nil
        if let navigationMonitor { NSEvent.removeMonitor(navigationMonitor) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        navigationMonitor = nil
        activationObserver = nil
        press = nil
        strip.orderOut(nil)
    }

    /**
     * Tracks the foreground settings window without prompting for additional access.
     *
     * Quartz uses the primary display's top left. AppKit uses its bottom left.
     * An inactive window never triggers the standalone setup panel.
     *
     * @returns {Void} Moves the strip only when its anchor changes.
     * @example
     * followSettings()
     */
    private func followSettings() {
        let screens = NSScreen.screens
        let now = ProcessInfo.processInfo.systemUptime
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.apple.systempreferences" else {
            if session.hasEnteredSettings || now - session.started > 5 { stopTracking() }
            return
        }
        session.hasEnteredSettings = true
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        guard let primary = screens.first,
              let window = windows?.first(where: {
                  $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0
              }),
              let id = window[kCGWindowNumber as String] as? CGWindowID,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds), rect.width >= AccessStrip.size.width else {
            if session.windowID != nil || now - session.started > 5 { stopTracking() }
            return
        }
        var title = window[kCGWindowName as String] as? String
        if title?.isEmpty != false, AXIsProcessTrusted() {
            let application = AXUIElementCreateApplication(app.processIdentifier)
            var focused: CFTypeRef?
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &focused) == .success,
               let focused, CFGetTypeID(focused) == AXUIElementGetTypeID(),
               AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXTitleAttribute as CFString, &value) == .success {
                title = value as? String
            }
        }
        switch session.update(id: id, title: title, now: now) {
        case .wait: return
        case .end:
            stopTracking()
            return
        case .show: break
        }
        let frame = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        let anchor = CGPoint(x: frame.midX, y: frame.minY + 1)
        let screen = screens.first { $0.frame.contains(anchor) } ?? screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } ?? primary
        let origin = AccessStrip.origin(window: frame, visible: screen.visibleFrame)
        if strip.frame.origin != origin { strip.setFrameOrigin(origin) }
        if !strip.isVisible {
            panel.orderOut(nil)
            strip.orderFrontRegardless()
        }
    }
}

struct AccessSession {
    enum Decision { case wait, show, end }

    let started = ProcessInfo.processInfo.systemUptime
    var hasEnteredSettings = false
    private(set) var windowID: CGWindowID?
    private var firstWindowTime: TimeInterval?
    private var verified = false
    private var sawDifferentPane = false

    /**
     * Scopes the guide to one explicit request for the device control pane.
     *
     * Before trust, macOS may redact the title. Allow a short, uninterrupted
     * drag opportunity after the deep link settles. A known mismatch must never
     * be treated as a redacted title, even during subsequent transitions.
     *
     * @param {CGWindowID} id - Frontmost settings window.
     * @param {String?} title - Current pane title when available.
     * @param {TimeInterval} now - Monotonic sample time.
     * @returns {Decision} Whether to await navigation, show the guide or end tracking.
     * @example
     * let decision = session.update(id: 42, title: nil, now: ProcessInfo.processInfo.systemUptime)
     */
    mutating func update(id: CGWindowID, title: String?, now: TimeInterval) -> Decision {
        if let windowID, windowID != id { return .end }
        if windowID == nil && now - started > 5 { return .end }
        if firstWindowTime == nil { firstWindowTime = now }
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch name {
        case "기기 제어 및 데이터 접근", "Device Control & Data Access", "Device Control and Data Access":
            verified = true
        case "":
            if verified || now - started >= 30 { return .end }
            guard !sawDifferentPane, now - (firstWindowTime ?? now) >= 0.65 else { return .wait }
        default:
            sawDifferentPane = true
            return windowID == nil ? .wait : .end
        }
        windowID = id
        return .show
    }
}

struct AccessStrip: View {
    static let size = CGSize(width: 260, height: 54)
    @ObservedObject var model: YoboModel
    let close: () -> Void

    /**
     * Aligns the guide below the settings window, or just inside its lower edge.
     *
     * The inset fallback keeps the icon above the Dock on maximized displays.
     *
     * @param {CGRect} window - System Settings frame in AppKit coordinates.
     * @param {CGRect} visible - Usable screen area on the target display.
     * @returns {CGPoint} Integral bottom-left origin for the floating guide.
     * @example
     * let point = AccessStrip.origin(window: frame, visible: screen.visibleFrame)
     */
    static func origin(window: CGRect, visible: CGRect) -> CGPoint {
        let gap: CGFloat = 6
        let below = window.minY - size.height - gap
        let y = below >= visible.minY ? below : max(visible.minY, window.minY) + gap
        let x = window.midX - size.width / 2
        return CGPoint(x: min(max(visible.minX, x), visible.maxX - size.width).rounded(),
                       y: min(y, visible.maxY - size.height).rounded())
    }

    var body: some View {
        HStack(spacing: 9) {
            BundleDragIcon(onDrop: close).frame(width: 42, height: 42)
                .help("Yobo.app을 위 목록으로 드래그하세요")
            if model.trusted {
                Label("Yobo 접근 허용됨", systemImage: "checkmark.circle.fill").foregroundStyle(.mint)
            } else {
                Label("위 목록으로 드래그하세요", systemImage: "arrow.up")
            }
            Spacer(minLength: 0)
            Button(action: close) { Image(systemName: "xmark.circle.fill").font(.system(size: 16)) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("닫기")
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.leading, 7).padding(.trailing, 13)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .environment(\.colorScheme, .dark)
        .onChange(of: model.trusted) { _, allowed in if allowed { close() } }
    }
}

struct AccessSetupView: View {
    @ObservedObject var model: YoboModel
    let open: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("기기 제어 및 데이터 접근").font(.headline)
            Text("⌘ 두 번으로 호출하고 Mac 앱을 제어해요.").font(.caption).foregroundStyle(.secondary)
            BundleDragIcon().frame(width: 66, height: 66)
                .help("Yobo.app을 시스템 설정의 앱 목록으로 드래그하세요")
            if model.trusted {
                Label("Yobo 접근 허용됨", systemImage: "checkmark.circle.fill").foregroundStyle(.mint)
            } else {
                Text("시스템 설정에서 Yobo를 켜세요. 목록에 없으면\n위 아이콘을 앱 목록으로 끌어 놓으세요.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(3)
            }
            HStack {
                Button(model.trusted ? "완료" : "나중에", action: close).buttonStyle(SettingsButtonStyle())
                Button("시스템 설정 열기", action: open).buttonStyle(SettingsButtonStyle(primary: true))
            }
        }
        .frame(width: 284, height: 236)
        .environment(\.colorScheme, .dark)
    }
}

struct BundleDragIcon: NSViewRepresentable {
    var onDrop: (() -> Void)? = nil

    /**
     * Uses the running bundle's icon and file URL, including nonstandard installs.
     *
     * @param {Context} context - SwiftUI hosting context.
     * @returns {BundleDragView} The file drag source.
     * @example
     * let view = makeNSView(context: context)
     */
    func makeNSView(context: Context) -> BundleDragView {
        let view = BundleDragView()
        view.onDrop = onDrop
        view.isEnabled = true
        view.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setAccessibilityLabel("Yobo.app")
        return view
    }

    /**
     * Preserves the source during trust updates and active drags.
     *
     * @param {BundleDragView} nsView - Existing drag source.
     * @param {Context} context - SwiftUI hosting context.
     * @returns {Void} The running bundle never changes during this process.
     * @example
     * updateNSView(view, context: context)
     */
    func updateNSView(_ nsView: BundleDragView, context: Context) {}
}

final class BundleDragView: NSImageView, NSDraggingSource {
    var onDrop: (() -> Void)?

    /**
     * Ends the guide after an accepted drop while allowing cancelled drags to retry.
     *
     * @param {NSDraggingSession} session - Completed AppKit drag.
     * @param {NSPoint} screenPoint - Release point in screen coordinates.
     * @param {NSDragOperation} operation - Operation accepted by the destination.
     * @returns {Void} A drop does not itself grant a system permission.
     * @example
     * view.draggingSession(session, endedAt: point, operation: .copy)
     */
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if !operation.isEmpty { onDrop?() }
    }

    /**
     * Allows a single drag while System Settings is the active app.
     *
     * @param {NSEvent?} event - Initial press on the inactive panel.
     * @returns {Bool} Always true so activation never consumes the drag.
     * @example
     * let accepts = view.acceptsFirstMouse(for: nil)
     */
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /**
     * Captures the initial press so AppKit routes the drag to the icon.
     *
     * @param {NSEvent} event - Initial mouse press.
     * @returns {Void} A click alone has no side effects.
     * @example
     * view.mouseDown(with: event)
     */
    override func mouseDown(with event: NSEvent) {}

    /**
     * Supplies the running application as a file URL rather than icon data.
     *
     * @param {URL} url - Bundle location, including paths containing spaces.
     * @returns {NSURL?} A native file writer, or nil for unbundled development runs.
     * @example
     * let writer = BundleDragView.writer(for: Bundle.main.bundleURL)
     */
    static func writer(for url: URL) -> NSURL? {
        guard url.isFileURL, url.pathExtension == "app" else { return nil }
        return url as NSURL
    }

    /**
     * Starts a Finder-compatible file drag using the application itself.
     *
     * @param {NSEvent} event - Mouse movement following a press on the icon.
     * @returns {Void} System Settings decides whether to accept the file URL.
     * @example
     * view.mouseDragged(with: event)
     */
    override func mouseDragged(with event: NSEvent) {
        guard let image, let writer = Self.writer(for: Bundle.main.bundleURL) else { return }
        let item = NSDraggingItem(pasteboardWriter: writer)
        item.setDraggingFrame(bounds, contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    /**
     * Prevents a drag from moving or deleting the installed application.
     *
     * @param {NSDraggingSession} session - Current file drag.
     * @param {NSDraggingContext} context - Destination context.
     * @returns {NSDragOperation} Only copy semantics are offered.
     * @example
     * let allowed = view.draggingSession(session, sourceOperationMaskFor: .outsideApplication)
     */
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}
