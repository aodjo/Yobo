import AppKit
import SwiftUI

struct AIComposerHome: View {
    @ObservedObject var model: YoboModel

    var body: some View {
        GeometryReader { geometry in
            YoboMark()
                .scaleEffect(model.composing ? 1 : 3)
                .position(x: model.composing ? 10 : geometry.size.width / 2,
                          y: model.composing ? 24 : Utility.home.height / 2)
                .animation(.easeOut(duration: model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.08 : 0.22),
                           value: model.composing)
            HStack {
                Text("AI 메시지")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.secondary)
                    .padding(.leading, 26)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.aiDraft, forType: .string)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(SoftButtonStyle())
                .disabled(model.aiDraft.isEmpty)
                .help("문장 복사")
                .accessibilityLabel("AI 메시지 복사")
            }
            .frame(height: 48)
            .opacity(model.composing ? 1 : 0)
            .allowsHitTesting(model.composing)
            .accessibilityHidden(!model.composing)
        }
        .frame(height: Utility.home.height)
        .accessibilityLabel(model.composing ? "AI 메시지 작성" : "Yobo 홈")
    }
}

struct AIComposerEditor: NSViewRepresentable {
    @Binding var text: String
    var presented: Bool
    var wantsFocus: Bool
    var onBegin: () -> Void
    var onDismiss: () -> Void

    /**
     * Creates the delegate that synchronizes the AI draft with local storage.
     *
     * @returns {Coordinator} The native editor's binding owner.
     * @example
     * AIComposerEditor(text: $draft, presented: true, wantsFocus: true, onBegin: {}, onDismiss: {})
     */
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    /**
     * Creates a native multiline input receiver that remains mounted between utilities.
     *
     * An empty, inactive receiver paints no caret or text, leaving only Yobo's eyes
     * visible. Native input methods, undo, selection, and paste remain available.
     *
     * @param {Context} context - The representable context containing the delegate.
     * @returns {NSScrollView} The transparent draft editor container.
     * @example
     * AIComposerEditor(text: $draft, presented: true, wantsFocus: true, onBegin: {}, onDismiss: {})
     */
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let editor = AIComposerTextView(frame: .zero)
        editor.isRichText = false
        editor.drawsBackground = false
        editor.font = .systemFont(ofSize: 14)
        editor.textContainerInset = NSSize(width: 0, height: 5)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.allowsUndo = true
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        editor.defaultParagraphStyle = paragraph
        editor.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.white.withAlphaComponent(0.9), .paragraphStyle: paragraph]
        editor.setAccessibilityLabel("AI에게 보낼 문장")
        editor.setAccessibilityIdentifier("ai.draft.editor")
        editor.string = text
        editor.delegate = context.coordinator
        editor.onBegin = onBegin
        editor.onDismiss = onDismiss
        editor.textColor = presented ? NSColor.white.withAlphaComponent(0.9) : .clear
        editor.insertionPointColor = presented ? .white : .clear
        editor.wantsFocus = wantsFocus
        scroll.documentView = editor
        return scroll
    }

    /**
     * Updates visibility and draft bindings without replacing the active input context.
     *
     * External string updates are deferred during native edit notifications and
     * marked text, preventing stale SwiftUI refreshes from resetting the caret.
     *
     * @param {NSScrollView} scroll - The existing native editor container.
     * @param {Context} context - The current representable context.
     * @returns {Void} No value; the editor and its undo history are retained.
     * @example
     * draft = "Continue this message"
     */
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let editor = scroll.documentView as? AIComposerTextView else { return }
        editor.onBegin = onBegin
        editor.onDismiss = onDismiss
        editor.textColor = presented ? NSColor.white.withAlphaComponent(0.9) : .clear
        editor.insertionPointColor = presented ? .white : .clear
        editor.wantsFocus = wantsFocus
        if !context.coordinator.updatingBinding, !editor.hasMarkedText(), editor.string != text {
            let selection = editor.selectedRange()
            editor.string = text
            editor.setSelectedRange(NSRange(location: min(selection.location, (text as NSString).length), length: 0))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var updatingBinding = false

        /**
         * Retains the AI draft binding independently of the note editor.
         *
         * @param {Binding<String>} text - The locally persisted AI draft.
         * @example
         * let coordinator = Coordinator(text: $draft)
         */
        init(text: Binding<String>) { self.text = text }

        /**
         * Saves native edits while leaving marked-text ownership with the input method.
         *
         * @param {Notification} notification - The native text-change notification.
         * @returns {Void} No value; the binding persists the current draft.
         * @example
         * editor.delegate = context.coordinator
         */
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            updatingBinding = true
            defer { updatingBinding = false }
            text.wrappedValue = editor.string
        }
    }
}

@MainActor
final class AIComposerTextView: NSTextView {
    var onBegin: () -> Void = {}
    var onDismiss: () -> Void = {}
    var wantsFocus = false {
        didSet {
            if wantsFocus && !oldValue { requestFocus() }
            if !wantsFocus, window?.firstResponder === self { window?.makeFirstResponder(nil) }
        }
    }
    private var keyObserver: NSObjectProtocol?

    /**
     * Removes the passive window-focus observer when the editor is released.
     *
     * @example
     * window.close()
     */
    deinit {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
    }

    /**
     * Restores draft focus only when the island itself becomes the key window.
     *
     * Utility and settings windows keep their own input. Closed islands never
     * request keyboard focus or receive typing from another application.
     *
     * @returns {Void} No value; previous window observers are removed.
     * @example
     * scroll.documentView = editor
     */
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        guard let window else { return }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.requestFocus() }
        }
        requestFocus()
    }

    /**
     * Requests keyboard focus after the native view has joined its window.
     *
     * The deferred request verifies that the island is still open and key, so a
     * pending layout cannot steal focus from Notes, Settings, or another app.
     *
     * @returns {Void} No value.
     * @example
     * editor.wantsFocus = true
     */
    private func requestFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantsFocus, let window = self.window, window.isKeyWindow else { return }
            if window.firstResponder !== self { window.makeFirstResponder(self) }
        }
    }

    /**
     * Reveals the draft before inserting committed typing, paste, or dictated text.
     *
     * The original insertion is delivered once to NSTextView. No keyboard events
     * are reconstructed, preserving selection, undo, and Unicode replacement ranges.
     *
     * @param {Any} insertString - The plain or attributed text supplied by AppKit.
     * @param {NSRange} replacementRange - The range supplied by the input client.
     * @returns {Void} No value; NSTextView performs the insertion.
     * @example
     * editor.insertText("안녕", replacementRange: NSRange(location: NSNotFound, length: 0))
     */
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let value = (insertString as? String) ?? (insertString as? NSAttributedString)?.string ?? ""
        if !value.isEmpty { onBegin() }
        super.insertText(insertString, replacementRange: replacementRange)
    }

    /**
     * Reveals the draft as soon as a system input method starts composing text.
     *
     * The editor remains the same native responder while the eyes animate away,
     * so the first Hangul jamo and subsequent marked replacements remain intact.
     *
     * @param {Any} string - The input method's provisional plain or attributed text.
     * @param {NSRange} selectedRange - The selection within the provisional text.
     * @param {NSRange} replacementRange - The document range to replace.
     * @returns {Void} No value; the input method retains marked-text ownership.
     * @example
     * editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
     */
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let value = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        if !value.isEmpty { onBegin() }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    /**
     * Lets the input method cancel composition before dismissing the draft UI.
     *
     * With no marked text, Escape returns to the eyes or collapses an idle island
     * through the host callback, while preserving the locally stored draft.
     *
     * @param {Any?} sender - The responder issuing Escape or the cancel command.
     * @returns {Void} No value; no message is submitted.
     * @example
     * editor.cancelOperation(nil)
     */
    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            inputContext?.discardMarkedText()
            unmarkText()
        } else { onDismiss() }
    }

    /**
     * Routes the standard Undo action through the editor's native undo manager.
     *
     * The final native string is published after undo completes, preventing a
     * subsequent SwiftUI refresh from restoring the previous draft over the undo.
     *
     * @param {Any?} sender - The menu item or keyboard action requesting undo.
     * @returns {Void} No value; an empty undo stack leaves the draft unchanged.
     * @example
     * NSApp.sendAction(#selector(AIComposerTextView.undo(_:)), to: editor, from: nil)
     */
    @objc func undo(_ sender: Any?) {
        guard let undoManager, undoManager.canUndo else { return }
        undoManager.undo()
        didChangeText()
    }

    /**
     * Reapplies a native text edit and synchronizes the restored draft.
     *
     * @param {Any?} sender - The menu item or keyboard action requesting redo.
     * @returns {Void} No value; an empty redo stack leaves the draft unchanged.
     * @example
     * NSApp.sendAction(#selector(AIComposerTextView.redo(_:)), to: editor, from: nil)
     */
    @objc func redo(_ sender: Any?) {
        guard let undoManager, undoManager.canRedo else { return }
        undoManager.redo()
        didChangeText()
    }
}
