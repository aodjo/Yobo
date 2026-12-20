import AppKit
import YoboCore

@MainActor
final class FileDragMonitor {
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    var onUpdate: (() -> Void)?
    var onRelease: (() -> Void)?
    var trackingPress: Bool { timer != nil }
    private var gesture = FileDragGesture()
    private let pasteboard = NSPasteboard(name: .drag)
    private var initialChangeCount = 0
    private var timer: Timer?
    private var ending: Task<Void, Never>?

    /**
     * Observes an external mouse press without opening or activating a window.
     *
     * Polling exists only while the button is held, allowing Finder to populate
     * its drag pasteboard after the first drag event. Stale generations are ignored.
     *
     * @returns {Void} No value; only a fresh file drag invokes the reveal callback.
     * @example
     * monitor.beginPress()
     */
    func beginPress() {
        stop()
        initialChangeCount = pasteboard.changeCount
        gesture.begin(changeCount: initialChangeCount)
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /**
     * Samples native drag state without reading the general clipboard or file contents.
     *
     * The common-mode timer also observes release when a native drag session
     * consumes ordinary mouse-up events. Pointer routing stays current while held.
     *
     * @param {Bool} [buttonDown] - Physical left button state when sampling the press.
     * @returns {Void} No value. A consumed mouse-up still resolves the press once.
     * @example
     * monitor.poll()
     */
    func poll(buttonDown: Bool = NSEvent.pressedMouseButtons & 1 != 0) {
        guard timer != nil else { return }
        let count = pasteboard.changeCount
        let files = count != initialChangeCount && pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        switch gesture.sample(changeCount: count, buttonDown: buttonDown, containsFiles: files) {
        case .began: onBegin?()
        case .ended:
            timer?.invalidate(); timer = nil
            ending = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
                guard let self else { return }
                self.ending = nil
                self.onEnd?()
            }
        case nil: break
        }
        if gesture.active { onUpdate?() }
        if !buttonDown {
            timer?.invalidate()
            timer = nil
            onRelease?()
        }
    }

    /**
     * Cancels monitoring and restores any temporary preview immediately.
     *
     * Shutdown can suppress restoration because the entire application is leaving.
     * A new press flushes a delayed end before starting its own drag generation.
     *
     * @param {Bool} [notify=true] - Whether an active preview should be restored.
     * @returns {Void} No value; no polling or delayed callbacks remain afterwards.
     * @example
     * monitor.stop(notify: false)
     */
    func stop(notify: Bool = true) {
        let pending = ending != nil
        ending?.cancel(); ending = nil
        timer?.invalidate(); timer = nil
        let active = gesture.cancel()
        if notify && (active || pending) { onEnd?() }
    }
}
