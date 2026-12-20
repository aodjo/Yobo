import AppKit
import SwiftUI

/** Keeps the actual application bundle available while System Settings has focus. */
@MainActor
final class AccessSetupController {
    private let strip = NSPanel(contentRect: NSRect(origin: .zero, size: AccessStrip.size),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var tracking: Timer?
    private var target = AccessTarget()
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
        target = AccessTarget()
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
            strip.orderOut(nil)
            if target.windowID == nil && now - target.started > 5 ||
                target.windowID != nil && NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").isEmpty {
                stopTracking()
            }
            return
        }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        guard let primary = screens.first,
              let window = windows?.first(where: {
                  $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0
              }),
              let id = window[kCGWindowNumber as String] as? CGWindowID,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds), rect.width >= AccessStrip.size.width else {
            strip.orderOut(nil)
            if now - target.started > 5 { stopTracking() }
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
        guard target.matches(id: id, title: title) else {
            strip.orderOut(nil)
            if target.windowID == nil && now - target.started > 5 { stopTracking() }
            return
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

struct AccessTarget {
    let started = ProcessInfo.processInfo.systemUptime
    private(set) var windowID: CGWindowID?

    /**
     * Restricts the floating guide to the device control pane on every sample.
     *
     * A deep link can initially expose the prior page. Never bind to that title
     * or assume a hidden title means the same pane is still displayed.
     *
     * @param {CGWindowID} id - Foreground System Settings window identifier.
     * @param {String?} title - Current page title from Quartz or Accessibility.
     * @returns {Bool} True only for a verified pane in the original window.
     * @example
     * let visible = target.matches(id: 42, title: "기기 제어 및 데이터 접근")
     */
    mutating func matches(id: CGWindowID, title: String?) -> Bool {
        guard windowID == nil || windowID == id,
              let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        switch name {
        case "기기 제어 및 데이터 접근", "Device Control & Data Access", "Device Control and Data Access":
            windowID = id
            return true
        default:
            return false
        }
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
            BundleDragIcon().frame(width: 42, height: 42)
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
