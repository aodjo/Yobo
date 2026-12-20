import AppKit
import SwiftUI

/** Keeps the actual application bundle available while System Settings has focus. */
@MainActor
final class AccessSetupController {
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
        panel.title = "Yobo"
        panel.identifier = NSUserInterfaceItemIdentifier("yobo.accessSetup")
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = NSHostingView(rootView: AccessSetupView(model: model, open: { [weak self] in
            self?.present(openSettings: true)
        }, close: { [weak self] in self?.panel.close() }))
    }

    /**
     * Offers setup without triggering a second system permission prompt.
     *
     * Only a user action opens the system pane. The panel stays near the edge
     * so the app list remains available as a drop destination.
     *
     * @param {Bool} openSettings - Whether the user requested the privacy pane.
     * @returns {Void} The panel remains visible until dismissed.
     * @example
     * setup.present(openSettings: true)
     */
    func present(openSettings: Bool) {
        if !panel.isVisible { panel.center() }
        if openSettings, let frame = (NSScreen.main ?? panel.screen)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.minX + 16, y: frame.midY - panel.frame.height / 2))
        }
        panel.orderFrontRegardless()
        if openSettings {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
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
                Text("위 아이콘을 시스템 설정의 앱 목록에\n끌어 놓고 Yobo 스위치를 켜세요.")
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
