import AppKit
import SwiftUI

struct NoteEditor: NSViewRepresentable {
    @Binding var text: String

    /**
     * Creates the delegate that writes native text changes to the local note binding.
     *
     * @returns {Coordinator} The editor's lifetime-bound delegate.
     * @example
     * NoteEditor(text: $note)
     */
    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    /**
     * Creates a transparent, plain-text macOS editor with an unobtrusive scrollbar.
     *
     * The native editor supports input methods, selection, undo, and standard Edit
     * menu commands. It never replaces the system clipboard while typing.
     *
     * @param {Context} context - The representable context containing the delegate.
     * @returns {NSScrollView} A scrollable native text editor.
     * @example
     * NoteEditor(text: $note).frame(height: 160)
     */
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let editor = NSTextView()
        editor.isRichText = false
        editor.drawsBackground = false
        editor.textColor = NSColor.white.withAlphaComponent(0.88)
        editor.insertionPointColor = .white
        editor.font = .systemFont(ofSize: 12)
        editor.textContainerInset = NSSize(width: 4, height: 7)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.allowsUndo = true
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        editor.defaultParagraphStyle = paragraph
        editor.typingAttributes = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.white.withAlphaComponent(0.88), .paragraphStyle: paragraph]
        editor.setAccessibilityLabel("빠른 메모")
        editor.setAccessibilityIdentifier("notes.editor")
        editor.string = text
        editor.delegate = context.coordinator
        scroll.documentView = editor
        return scroll
    }

    /**
     * Applies external note updates without disturbing selection during ordinary typing.
     *
     * @param {NSScrollView} scroll - The existing editor container.
     * @param {Context} context - The current binding and delegate context.
     * @returns {Void} No value.
     * @example
     * note = "An externally restored note"
     */
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let editor = scroll.documentView as? NSTextView, editor.string != text else { return }
        editor.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        /**
         * Retains the current SwiftUI binding used by the native editor.
         *
         * @param {Binding<String>} text - The locally persisted note binding.
         * @example
         * let coordinator = Coordinator(text: $note)
         */
        init(text: Binding<String>) { self.text = text }

        /**
         * Saves each completed native text edit through the model's note binding.
         *
         * @param {Notification} notification - The text view's change notification.
         * @returns {Void} No value.
         * @example
         * editor.delegate = context.coordinator
         */
        func textDidChange(_ notification: Notification) {
            if let editor = notification.object as? NSTextView { text.wrappedValue = editor.string }
        }
    }
}
