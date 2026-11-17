import AppKit
import SwiftUI

struct AIComposerHome: View {
    @ObservedObject var model: YoboModel

    private var engaged: Bool { model.composing || model.aiAnswerPresented || model.voicePresented }

    private var title: String {
        if model.isAskingAI { return "생각 중…" }
        if model.voicePresented { return model.voiceState == .listening ? "듣는 중" : "마이크" }
        return "AI 메시지"
    }

    var body: some View {
        GeometryReader { geometry in
            YoboMark()
                .scaleEffect(engaged ? 1 : 3)
                .position(x: engaged ? 10 : geometry.size.width / 2,
                          y: engaged ? 24 : Utility.home.height / 2)
                .animation(.easeOut(duration: model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.08 : 0.22),
                           value: engaged)
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.secondary)
                    .padding(.leading, 26)
                Spacer()
                if model.isAskingAI {
                    ProgressView().controlSize(.mini)
                    Button { model.cancelAIQuestion() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 10)).frame(width: 28, height: 28)
                    }
                    .buttonStyle(SoftButtonStyle())
                    .help("질문 취소")
                    .accessibilityLabel("AI 질문 취소")
                }
                if model.composing || (model.voicePresented && !model.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    Button { model.submitAIQuestion() } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 17)).foregroundStyle(Palette.accent)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(SoftButtonStyle())
                    .disabled(model.isAskingAI || model.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("질문 보내기 · Enter")
                    .accessibilityLabel("AI에게 질문 보내기")
                }
            }
            .frame(height: 48)
            .foregroundStyle(Palette.secondary)
            .opacity(engaged ? 1 : 0)
            .allowsHitTesting(engaged)
            .accessibilityHidden(!engaged)
            if model.voicePresented {
                VoiceInputView(model: model)
                    .padding(.top, 54)
                    .transition(.opacity)
            }
            if model.aiAnswerPresented {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        Text(model.aiQuestion).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                        if let error = model.aiError {
                            Text(error).font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
                            Button("문장 수정") { model.beginComposing() }
                                .font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Palette.accent)
                        } else if !model.aiAnswer.isEmpty {
                            Text(model.aiAnswer).font(.system(size: 13)).foregroundStyle(.white.opacity(0.9))
                                .textSelection(.enabled)
                                .accessibilityIdentifier("ai.answer")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 78)
                .padding(.top, 50)
            }
        }
        .frame(height: Utility.home.height)
        .animation(.easeOut(duration: model.reduceMotion ? 0.08 : 0.18), value: model.voicePresented)
        .accessibilityLabel(engaged ? "Yobo AI" : "Yobo 홈")
    }
}

struct AIComposerEditor: NSViewRepresentable {
    @Binding var text: String
    var presented: Bool
    var wantsFocus: Bool
    var onBegin: () -> Void
    var onDismiss: () -> Void
    var onSubmit: () -> Void = {}
    var onEmpty: () -> Void = {}

    /**
     * Creates the delegate that synchronizes the AI draft with local storage.
     *
     * @returns {Coordinator} The native editor's binding owner.
     * @example
     * AIComposerEditor(text: $draft, presented: true, wantsFocus: true, onBegin: {}, onDismiss: {})
     */
    func makeCoordinator() -> Coordinator { Coordinator(text: $text, onEmpty: onEmpty) }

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
        editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        editor.delegate = context.coordinator
        editor.onBegin = onBegin
        editor.onDismiss = onDismiss
        editor.onSubmit = onSubmit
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
        context.coordinator.onEmpty = onEmpty
        guard let editor = scroll.documentView as? AIComposerTextView else { return }
        editor.onBegin = onBegin
        editor.onDismiss = onDismiss
        editor.onSubmit = onSubmit
        editor.textColor = presented ? NSColor.white.withAlphaComponent(0.9) : .clear
        editor.insertionPointColor = presented ? .white : .clear
        editor.wantsFocus = wantsFocus
        if !context.coordinator.updatingBinding, !editor.hasMarkedText(), editor.string != text {
            editor.string = text
            editor.undoManager?.removeAllActions()
            editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var updatingBinding = false
        var onEmpty: () -> Void

        /**
         * Retains the AI draft binding independently of the note editor.
         *
         * @param {Binding<String>} text - The locally persisted AI draft.
         * @param {() -> Void} onEmpty - The callback for a completed empty native edit.
         * @example
         * let coordinator = Coordinator(text: $draft, onEmpty: {})
         */
        init(text: Binding<String>, onEmpty: @escaping () -> Void) {
            self.text = text
            self.onEmpty = onEmpty
        }

        /**
         * Saves native edits while leaving marked-text ownership with the input method.
         *
         * Empty-state checks run after the native edit finishes and inspect current
         * marked text, so a provisional blank does not dismiss an active input method.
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
            DispatchQueue.main.async { [weak self, weak editor] in
                guard let editor, !editor.hasMarkedText(),
                      editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self?.onEmpty()
            }
        }
    }
}

@MainActor
final class AIComposerTextView: NSTextView {
    private let draftUndoManager = UndoManager()
    override var undoManager: UndoManager? { draftUndoManager }
    var onBegin: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onSubmit: () -> Void = {}
    var wantsFocus = false {
        didSet {
            if wantsFocus && !oldValue { requestFocus() }
            if !wantsFocus, window?.firstResponder === self { window?.makeFirstResponder(nil) }
        }
    }
    private var keyObserver: NSObjectProtocol?
    private var confirmingMarkedText = false
    private var activeKeyModifiers: NSEvent.ModifierFlags = []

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
     * Keeps Return used to confirm an input-method candidate separate from submission.
     *
     * Input methods may commit marked text before dispatching insertNewline. The
     * original event's composition state prevents that same Return from sending.
     *
     * @param {NSEvent} event - The key event delivered to the native editor.
     * @returns {Void} No value; normal editing shortcuts continue through AppKit.
     * @example
     * editor.keyDown(with: event)
     */
    override func keyDown(with event: NSEvent) {
        activeKeyModifiers = event.modifierFlags
        confirmingMarkedText = (event.keyCode == 36 || event.keyCode == 76) && hasMarkedText()
        defer { confirmingMarkedText = false; activeKeyModifiers = [] }
        super.keyDown(with: event)
    }

    /**
     * Sends the current draft on Return while preserving Shift-Return for newlines.
     *
     * Return that confirms marked text ends composition without submitting. The
     * host validates empty drafts and concurrent requests before contacting an AI.
     *
     * @param {Any?} sender - The key binding or responder requesting a newline.
     * @returns {Void} No value; the host owns the asynchronous request.
     * @example
     * editor.insertNewline(nil)
     */
    override func insertNewline(_ sender: Any?) {
        if hasMarkedText() || confirmingMarkedText {
            inputContext?.discardMarkedText()
            unmarkText()
            didChangeText()
            return
        }
        if activeKeyModifiers.contains(.shift) || NSApp.currentEvent?.modifierFlags.contains(.shift) == true { super.insertNewline(sender) }
        else { onSubmit() }
    }

    /**
     * Inserts an explicit line break without treating it as a submission.
     *
     * @param {Any?} sender - The Shift-Return key binding or an explicit editor command.
     * @returns {Void} No value; normal native text-change notifications persist it.
     * @example
     * editor.insertNewlineIgnoringFieldEditor(nil)
     */
    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { super.insertNewline(sender) }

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
     * Rechecks an empty draft after the input method finishes its marked text.
     *
     * Removing the final composed character may finish without another ordinary
     * edit notification. The native delegate must still update the empty state.
     *
     * @returns {Void} No value; nonempty compositions keep their normal behavior.
     * @example
     * editor.unmarkText()
     */
    override func unmarkText() {
        super.unmarkText()
        if string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { didChangeText() }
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
        if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onBegin() }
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
        if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onBegin() }
    }
}
