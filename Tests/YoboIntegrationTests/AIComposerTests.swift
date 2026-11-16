import AppKit
import XCTest
@testable import Yobo

final class AIComposerTests: XCTestCase {
    /**
     * Verifies first-character capture through the actual mounted native editor.
     *
     * Typing from a non-text utility must reveal Home without replacing the input
     * view. Selecting Notes must release draft focus instead of intercepting notes.
     *
     * @returns {Void} No value; XCTest reports lost input, view replacement, or stolen focus.
     * @throws {Error} The mounted editor cannot be found.
     * @example
     * swift test --filter testNativeInputRevealsDraftWithoutReplacingEditor
     */
    @MainActor func testNativeInputRevealsDraftWithoutReplacingEditor() throws {
        do {
            let suite = "dev.aodjo.Yobo.composer-tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let model = YoboModel(defaults: defaults)
            model.select(.focus)
            let (window, editor) = try makeEditor(model: model)
            defer {
                window.close()
                model.shutdown()
                defaults.removePersistentDomain(forName: suite)
            }
            XCTAssertTrue(window.makeFirstResponder(editor))
            editor.insertText("첫", replacementRange: NSRange(location: NSNotFound, length: 0))
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 0))
            XCTAssertEqual(model.selected, .home)
            XCTAssertTrue(model.composing)
            XCTAssertEqual(model.aiDraft, "첫")
            XCTAssertTrue(findEditor(in: window.contentView!) === editor)
            editor.insertText(" 번째 요청", replacementRange: NSRange(location: NSNotFound, length: 0))
            XCTAssertEqual(model.aiDraft, "첫 번째 요청")
            editor.breakUndoCoalescing()
            let undo = try XCTUnwrap(editor.undoManager)
            XCTAssertTrue(undo.canUndo)
            XCTAssertTrue(NSApp.sendAction(#selector(AIComposerTextView.undo(_:)), to: editor, from: nil))
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertNotEqual(editor.string, "첫 번째 요청")
            XCTAssertEqual(model.aiDraft, editor.string)
            XCTAssertTrue(NSApp.sendAction(#selector(AIComposerTextView.redo(_:)), to: editor, from: nil))
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertEqual(model.aiDraft, "첫 번째 요청")
            model.select(.notes)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertFalse(editor.wantsFocus)
            XCTAssertFalse(window.firstResponder === editor)
            XCTAssertEqual(model.note, "")
        }
    }

    /**
     * Verifies marked Hangul replacements across the eyes-to-draft transition.
     *
     * SwiftUI refreshes must not commit or overwrite provisional input. Escape
     * during marked text must stay with the native input method.
     *
     * @returns {Void} No value; XCTest reports corrupted composition or draft dismissal.
     * @throws {Error} The mounted editor cannot be found.
     * @example
     * swift test --filter testMarkedHangulSurvivesComposerTransition
     */
    @MainActor func testMarkedHangulSurvivesComposerTransition() throws {
        do {
            let suite = "dev.aodjo.Yobo.composer-tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let model = YoboModel(defaults: defaults)
            let (window, editor) = try makeEditor(model: model)
            defer {
                window.close()
                model.shutdown()
                defaults.removePersistentDomain(forName: suite)
            }
            XCTAssertTrue(window.makeFirstResponder(editor))
            let replacement = NSRange(location: NSNotFound, length: 0)
            editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: replacement)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertTrue(model.composing)
            XCTAssertTrue(editor.hasMarkedText())
            XCTAssertEqual(editor.string, "ㅎ")
            editor.setMarkedText("하", selectedRange: NSRange(location: 1, length: 0), replacementRange: replacement)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertEqual(editor.string, "하")
            XCTAssertTrue(editor.hasMarkedText())
            editor.insertText("한", replacementRange: replacement)
            editor.insertText("글🙂\n다음 줄", replacementRange: replacement)
            XCTAssertEqual(editor.string, "한글🙂\n다음 줄")
            XCTAssertEqual(model.aiDraft, editor.string)
            editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: replacement)
            editor.cancelOperation(nil)
            XCTAssertTrue(model.composing)
            XCTAssertFalse(editor.hasMarkedText())
        }
    }

    /**
     * Verifies separate draft persistence and the two-stage Escape interaction.
     *
     * Dismissing the composer must retain its text, the note, and an active timer.
     * A subsequent Escape requests island collapse, and relaunch restores the draft.
     *
     * @returns {Void} No value; XCTest reports discarded drafts or unrelated data changes.
     * @throws {Error} The mounted editor cannot be found.
     * @example
     * swift test --filter testDraftPersistenceAndEscapePreserveUtilities
     */
    @MainActor func testDraftPersistenceAndEscapePreserveUtilities() throws {
        do {
            let suite = "dev.aodjo.Yobo.composer-tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let model = YoboModel(defaults: defaults)
            model.note = "별도 메모"
            model.toggleFocus()
            let (window, editor) = try makeEditor(model: model)
            defer {
                window.close()
                model.shutdown()
                defaults.removePersistentDomain(forName: suite)
            }
            var collapses = 0
            model.onToggle = { collapses += 1 }
            editor.insertText("AI에게 보낼 문장", replacementRange: NSRange(location: NSNotFound, length: 0))
            editor.cancelOperation(nil)
            XCTAssertFalse(model.composing)
            XCTAssertEqual(model.aiDraft, "AI에게 보낼 문장")
            XCTAssertEqual(collapses, 0)
            editor.cancelOperation(nil)
            XCTAssertEqual(collapses, 1)
            XCTAssertEqual(model.note, "별도 메모")
            XCTAssertTrue(model.focus.running)
            let restored = YoboModel(defaults: defaults)
            defer { restored.shutdown() }
            XCTAssertEqual(restored.aiDraft, model.aiDraft)
            XCTAssertTrue(restored.composing)
            XCTAssertEqual(restored.note, model.note)
        }
    }

    /**
     * Mounts the production island without displaying or activating a window.
     *
     * The model is expanded after mounting so the production visibility transition
     * runs. No fixed editor preview replaces the native input receiver.
     *
     * @param {YoboModel} model - The isolated model used by the test.
     * @returns {(NSWindow, AIComposerTextView)} The retained window and mounted editor.
     * @throws {Error} The production hierarchy contains no AI draft editor.
     * @example
     * let (window, editor) = try makeEditor(model: model)
     */
    @MainActor private func makeEditor(model: YoboModel) throws -> (NSWindow, AIComposerTextView) {
        _ = NSApplication.shared
        let window = IslandPanel(contentRect: NSRect(x: 0, y: 0, width: 624, height: 240),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let canvas = IslandCanvas(model: model)
        window.contentView = canvas
        canvas.setIslandSize(model.expandedSize)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        model.expanded = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        return (window, try XCTUnwrap(findEditor(in: canvas)))
    }

    /**
     * Finds the mounted input receiver in the production AppKit hierarchy.
     *
     * @param {NSView} view - The native subtree to inspect.
     * @returns {AIComposerTextView?} The draft editor, or nil if it is not mounted.
     * @example
     * let editor = findEditor(in: canvas)
     */
    @MainActor private func findEditor(in view: NSView) -> AIComposerTextView? {
        if let editor = view as? AIComposerTextView { return editor }
        for child in view.subviews {
            if let editor = findEditor(in: child) { return editor }
        }
        return nil
    }
}
