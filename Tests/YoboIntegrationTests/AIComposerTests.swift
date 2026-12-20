import AppKit
import XCTest
@testable import Yobo

final class AIComposerTests: XCTestCase {
    /**
     * Verifies Return sends a retained follow-up after reopening conversation history.
     *
     * The answer view already presents the follow-up input, so its retained draft
     * must submit on the first Return without requiring an extra mode-switch key.
     *
     * @returns {Void} No value; XCTest reports a swallowed submission or lost context.
     * @throws {Error} The production editor or saved conversation cannot be found.
     * @example
     * swift test --filter testReopenedConversationSubmitsRetainedFollowUpOnReturn
     */
    @MainActor func testReopenedConversationSubmitsRetainedFollowUpOnReturn() throws {
        let suite = "dev.aodjo.Yobo.follow-up-return.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, aiClient: ComposerReplyClient(), musicStore: isolatedMusicStore())
        let (window, editor) = try makeEditor(model: model)
        defer { window.close(); model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.aiDraft = "첫 질문"
        model.submitAIQuestion()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let identifier = try XCTUnwrap(model.activeAIConversationID)
        model.aiDraft = "저장된 대화의 후속 질문"
        model.openAIConversation(identifier)
        XCTAssertFalse(model.composing)
        XCTAssertTrue(model.aiAnswerPresented)
        editor.insertNewline(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.aiQuestion, "저장된 대화의 후속 질문")
        XCTAssertEqual(model.aiMessages.count, 4)
        XCTAssertEqual(model.aiDraft, "")
    }

    /**
     * Verifies that the mounted keyboard receiver cannot intercept file drags.
     *
     * A saved draft and selection must remain invisible over Dropfile. A transient
     * file preview releases draft focus, restores its contents afterwards, and
     * leaves the native file-provider handoff available to the enclosing island.
     *
     * @returns {Void} No value; XCTest reports registered drop types or visible overlays.
     * @throws {Error} The production editor or its scroll container cannot be found.
     * @example
     * swift test --filter testFilePreviewDoesNotExposeOrReplaceDraft
     */
    @MainActor func testFilePreviewDoesNotExposeOrReplaceDraft() throws {
        let suite = "dev.aodjo.Yobo.composer-drag-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        model.aiDraft = "Keep this draft"
        model.select(.dropfile)
        let (window, editor) = try makeEditor(model: model)
        defer { window.close(); model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        let scroll = try XCTUnwrap(editor.enclosingScrollView)
        editor.selectAll(nil)
        editor.updateDragTypeRegistration()
        XCTAssertTrue(editor.registeredDraggedTypes.isEmpty)
        XCTAssertEqual(scroll.alphaValue, 0)
        model.select(.home)
        model.beginComposing()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(scroll.alphaValue, 1)
        XCTAssertTrue(window.makeFirstResponder(editor))
        model.beginFileDragPreview()
        let deadline = Date().addingTimeInterval(1)
        while scroll.alphaValue != 0 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(scroll.alphaValue, 0)
        XCTAssertFalse(editor.wantsFocus)
        XCTAssertFalse(window.firstResponder === editor)
        editor.updateDragTypeRegistration()
        XCTAssertTrue(editor.registeredDraggedTypes.isEmpty)
        XCTAssertEqual(model.aiDraft, "Keep this draft")
        model.endFileDragPreview()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.selected, .home)
        XCTAssertEqual(scroll.alphaValue, 1)
        XCTAssertTrue(editor.wantsFocus)
        XCTAssertEqual(editor.string, "Keep this draft")
    }

    /**
     * Verifies that only a fresh Backspace dismisses an empty editor after deletion.
     *
     * The editor must remain mounted after becoming invisible so the next key and
     * the native undo history keep working after returning to Focus.
     *
     * @returns {Void} No value; XCTest reports stale modes or lost restored text.
     * @throws {Error} The production editor cannot be found.
     * @example
     * swift test --filter testExtraBackspaceDismissesDraftAndUndoResumesTyping
     */
    @MainActor func testExtraBackspaceDismissesDraftAndUndoResumesTyping() throws {
        let suite = "dev.aodjo.Yobo.composer-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        let (window, editor) = try makeEditor(model: model)
        defer { window.close(); model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(window.makeFirstResponder(editor))
        model.select(.focus)
        editor.insertText("안", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("녕", replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        editor.breakUndoCoalescing()
        editor.selectAll(nil)
        for repeatKey in [false, true, false] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{7f}",
                charactersIgnoringModifiers: "\u{7f}", isARepeat: repeatKey, keyCode: 51))
            XCTAssertTrue(model.composing)
            XCTAssertEqual(model.selected, .home)
            editor.keyDown(with: event)
            XCTAssertEqual(model.aiDraft, "")
            if repeatKey { RunLoop.main.run(until: Date().addingTimeInterval(1.7)) }
        }
        XCTAssertFalse(model.composing)
        XCTAssertFalse(model.aiAnswerPresented)
        XCTAssertEqual(model.selected, .focus)
        XCTAssertTrue(findEditor(in: window.contentView!) === editor)
        XCTAssertTrue(NSApp.sendAction(#selector(AIComposerTextView.undo(_:)), to: editor, from: nil))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.aiDraft, "안녕")
        XCTAssertTrue(model.composing)
        XCTAssertTrue(NSApp.sendAction(#selector(AIComposerTextView.redo(_:)), to: editor, from: nil))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.aiDraft, "")
        XCTAssertTrue(model.composing)
        editor.insertText("다시", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(model.aiDraft, "다시")
        XCTAssertTrue(model.composing)
    }

    /**
     * Verifies that provisional blank text remains editable until composition ends.
     *
     * Unmarking a blank draft keeps the editor open until explicit dismissal.
     *
     * @returns {Void} No value; XCTest reports premature dismissal or a stuck blank editor.
     * @throws {Error} The production editor cannot be found.
     * @example
     * swift test --filter testBlankMarkedTextWaitsForCompositionToFinish
     */
    @MainActor func testBlankMarkedTextWaitsForCompositionToFinish() throws {
        let suite = "dev.aodjo.Yobo.composer-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        let (window, editor) = try makeEditor(model: model)
        defer { window.close(); model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(window.makeFirstResponder(editor))
        editor.setMarkedText(" ", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertTrue(model.composing)
        editor.unmarkText()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertTrue(model.composing)
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        XCTAssertTrue(model.composing)
        editor.cancelOperation(nil)
        XCTAssertFalse(model.composing)
    }

    /**
     * Verifies that clearing a submitted draft does not dismiss the AI answer.
     *
     * The production Return callback empties the editor as part of submission.
     * That external update must not be treated as deleting the last typed character.
     *
     * @returns {Void} No value; XCTest reports a hidden reply after submission.
     * @throws {Error} The production editor cannot be found.
     * @example
     * swift test --filter testSubmissionKeepsAnswerVisibleAfterDraftClear
     */
    @MainActor func testSubmissionKeepsAnswerVisibleAfterDraftClear() throws {
        let suite = "dev.aodjo.Yobo.composer-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, aiClient: ComposerReplyClient(), musicStore: isolatedMusicStore())
        let (window, editor) = try makeEditor(model: model)
        defer { window.close(); model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(window.makeFirstResponder(editor))
        editor.insertText("질문", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertNewline(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(model.aiDraft, "")
        XCTAssertFalse(model.composing)
        XCTAssertTrue(model.aiAnswerPresented)
        XCTAssertEqual(model.aiAnswer, "테스트 답변")
    }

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
            let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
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
            let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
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
     * Dismissing the composer must restore Focus and retain the draft, note and timer.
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
            let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            model.note = "별도 메모"
            model.select(.focus)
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
            XCTAssertEqual(model.selected, .home)
            editor.cancelOperation(nil)
            XCTAssertEqual(model.selected, .focus)
            XCTAssertFalse(model.composing)
            XCTAssertEqual(model.aiDraft, "AI에게 보낼 문장")
            XCTAssertEqual(collapses, 0)
            editor.cancelOperation(nil)
            XCTAssertEqual(collapses, 1)
            XCTAssertEqual(model.note, "별도 메모")
            XCTAssertTrue(model.focus.running)
            let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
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

private struct ComposerReplyClient: AIResponding {
    /**
     * Returns an immediate test-only reply without using a live AI account.
     *
     * @async
     * @param {AIMessage[]} conversation - The submitted test conversation.
     * @returns {String} The response used to verify draft-clear lifecycle behavior.
     * @example
     * let reply = try await client.answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String { "테스트 답변" }
}
