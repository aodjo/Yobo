import AppKit
import XCTest
@testable import Yobo

final class AIRequestTests: XCTestCase {
    /**
     * Verifies that Return submits once and marked-text confirmation does not send.
     *
     * Explicit Shift-Return line breaks must remain native edits, separate from
     * the submit callback and independent of a live Codex account.
     *
     * @returns {Void} No value; XCTest reports accidental sends or missing line breaks.
     * @example
     * swift test --filter testReturnSeparatesSubmissionAndComposition
     */
    @MainActor func testReturnSeparatesSubmissionAndComposition() {
        _ = NSApplication.shared
        let editor = AIComposerTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 80))
        var submissions = 0
        editor.onSubmit = { submissions += 1 }
        editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertNewline(nil)
        XCTAssertEqual(submissions, 0)
        XCTAssertFalse(editor.hasMarkedText())
        editor.insertNewline(nil)
        XCTAssertEqual(submissions, 1)
        editor.insertNewlineIgnoringFieldEditor(nil)
        XCTAssertEqual(submissions, 1)
        XCTAssertTrue(editor.string.hasSuffix("\n"))
        let shiftReturn = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift,
                                          timestamp: 0, windowNumber: 0, context: nil,
                                          characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        editor.keyDown(with: shiftReturn)
        XCTAssertEqual(submissions, 1)
        XCTAssertTrue(editor.string.hasSuffix("\n\n"))
    }

    /**
     * Verifies duplicate protection, follow-up context, and preservation of the next draft.
     *
     * A reply arriving while the user is typing must not replace their text or
     * switch them away from the composer. Only completed turns enter the context.
     *
     * @async
     * @returns {Void} No value; XCTest reports duplicate requests or lost drafts.
     * @throws {Error} The asynchronous test wait is interrupted.
     * @example
     * swift test --filter testRepliesKeepNewDraftAndConversationContext
     */
    @MainActor func testRepliesKeepNewDraftAndConversationContext() async throws {
        let suite = "dev.aodjo.Yobo.request-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let client = RecordingAIClient()
        let model = YoboModel(defaults: defaults, aiClient: client, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.aiDraft = " \n "
        model.submitAIQuestion()
        XCTAssertFalse(model.isAskingAI)
        model.aiDraft = "첫 질문"
        model.submitAIQuestion()
        XCTAssertTrue(model.isAskingAI)
        model.aiDraft = "다음 질문"
        model.submitAIQuestion()
        model.beginComposing()
        try await waitForReply(model)
        XCTAssertEqual(model.aiAnswer, "확인했습니다.")
        XCTAssertEqual(model.aiDraft, "다음 질문")
        XCTAssertTrue(model.composing)
        XCTAssertFalse(model.aiAnswerPresented)
        let firstRequests = await client.requests
        XCTAssertEqual(firstRequests.count, 1)
        model.submitAIQuestion()
        try await waitForReply(model)
        let requests = await client.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests[1], [AIMessage(role: "user", content: "첫 질문"),
                                      AIMessage(role: "assistant", content: "확인했습니다."),
                                      AIMessage(role: "user", content: "다음 질문")])
    }

    /**
     * Verifies that failed and cancelled requests retain editable questions.
     *
     * Cancelling the transport must propagate to its task, and a late cancellation
     * must not display an error or overwrite a newer question.
     *
     * @async
     * @returns {Void} No value; XCTest reports lost drafts or stale request state.
     * @throws {Error} An asynchronous test wait is interrupted.
     * @example
     * swift test --filter testFailureAndCancellationRestoreQuestions
     */
    @MainActor func testFailureAndCancellationRestoreQuestions() async throws {
        let suite = "dev.aodjo.Yobo.request-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let failure = RecordingAIClient(fails: true)
        let model = YoboModel(defaults: defaults, aiClient: failure, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.aiDraft = "실패해도 남는 질문"
        model.submitAIQuestion()
        try await waitForReply(model)
        XCTAssertNotNil(model.aiError)
        XCTAssertFalse(model.hasUnreadAIAnswer)
        XCTAssertEqual(model.aiDraft, "실패해도 남는 질문")

        let slow = RecordingAIClient(delay: .seconds(30))
        let cancelled = YoboModel(defaults: defaults, aiClient: slow, musicStore: isolatedMusicStore())
        defer { cancelled.shutdown() }
        cancelled.aiDraft = "취소할 질문"
        cancelled.submitAIQuestion()
        for _ in 0..<100 {
            if !(await slow.requests).isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        cancelled.aiDraft = "새 초안"
        cancelled.cancelAIQuestion()
        XCTAssertEqual(cancelled.aiDraft, "새 초안")
        XCTAssertFalse(cancelled.isAskingAI)
        for _ in 0..<100 {
            if await slow.cancelled { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let transportCancelled = await slow.cancelled
        XCTAssertTrue(transportCancelled)
        XCTAssertNil(cancelled.aiError)
        XCTAssertFalse(cancelled.hasUnreadAIAnswer)
        XCTAssertTrue(cancelled.composing)
    }

    /**
     * Verifies unread replies while collapsed and acknowledgement only after viewing.
     *
     * A Dropfile reveal must retain the indicator. Opening the answer clears it,
     * and an already visible reply must not create a notification.
     *
     * @async
     * @returns {Void} No value; XCTest reports missed or prematurely cleared indicators.
     * @throws {Error} An asynchronous test wait is interrupted.
     * @example
     * swift test --filter testCollapsedReplyStaysUnreadUntilViewed
     */
    @MainActor func testCollapsedReplyStaysUnreadUntilViewed() async throws {
        let suite = "dev.aodjo.Yobo.request-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, aiClient: RecordingAIClient(), musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.expanded = true
        model.notchWidth = 185
        model.compactSize = CGSize(width: 185, height: 32)
        model.aiDraft = "닫은 뒤 도착할 질문"
        model.submitAIQuestion()
        model.expanded = false
        let pendingSize = model.compactPresentationSize
        XCTAssertTrue(model.showsCompactAIStatus)
        XCTAssertEqual(pendingSize, CGSize(width: 233, height: 32))
        try await waitForReply(model)
        XCTAssertTrue(model.hasUnreadAIAnswer)
        XCTAssertEqual(model.compactPresentationSize, pendingSize)
        model.select(.dropfile)
        model.resumeIsland(revealUnread: false)
        XCTAssertEqual(model.selected, .dropfile)
        XCTAssertTrue(model.hasUnreadAIAnswer)
        model.expanded = false
        model.beginComposing()
        model.aiDraft = "보존할 다음 초안"
        model.resumeIsland(revealUnread: false)
        XCTAssertTrue(model.composing)
        XCTAssertFalse(model.aiAnswerPresented)
        XCTAssertTrue(model.hasUnreadAIAnswer)
        model.expanded = false
        model.endComposing()
        model.resumeIsland(revealUnread: false)
        XCTAssertFalse(model.aiAnswerPresented)
        XCTAssertEqual(model.aiDraft, "보존할 다음 초안")
        XCTAssertTrue(model.hasUnreadAIAnswer)
        model.expanded = false
        model.toggleAIHistory()
        model.resumeIsland(revealUnread: false)
        XCTAssertTrue(model.aiHistoryPresented)
        XCTAssertTrue(model.hasUnreadAIAnswer)
        model.toggleAIHistory()
        model.expanded = false
        model.resumeIsland(revealUnread: true)
        XCTAssertEqual(model.selected, .home)
        XCTAssertTrue(model.aiAnswerPresented)
        XCTAssertEqual(model.aiDraft, "보존할 다음 초안")
        XCTAssertFalse(model.hasUnreadAIAnswer)
        XCTAssertFalse(model.showsCompactAIStatus)
        XCTAssertEqual(model.compactPresentationSize, model.compactSize)
        model.beginComposing()
        model.submitAIQuestion()
        try await waitForReply(model)
        XCTAssertFalse(model.hasUnreadAIAnswer)
    }

    /**
     * Waits for the bounded test transport without blocking the main actor.
     *
     * @async
     * @param {YoboModel} model - The model awaiting its test response.
     * @returns {Void} No value; XCTest reports a request that never settles.
     * @throws {Error} The test task is cancelled.
     * @example
     * try await waitForReply(model)
     */
    @MainActor private func waitForReply(_ model: YoboModel) async throws {
        for _ in 0..<200 {
            if !model.isAskingAI { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The AI request did not settle.")
    }
}

private actor RecordingAIClient: AIResponding {
    let fails: Bool
    let delay: Duration
    private(set) var requests: [[AIMessage]] = []
    private(set) var cancelled = false

    /**
     * Creates an isolated asynchronous transport for request lifecycle tests.
     *
     * @param {Bool} [fails=false] - Whether to return a connection error.
     * @param {Duration} [delay=.milliseconds(50)] - The cancellable response delay.
     * @example
     * let client = RecordingAIClient(fails: true)
     */
    init(fails: Bool = false, delay: Duration = .milliseconds(50)) {
        self.fails = fails
        self.delay = delay
    }

    /**
     * Records the request and returns a predictable result for lifecycle assertions.
     *
     * @async
     * @param {AIMessage[]} conversation - The exact messages supplied by the model.
     * @returns {String} A test-only response after the configured delay.
     * @throws {Error} The configured failure or task cancellation.
     * @example
     * let reply = try await client.answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String {
        requests.append(conversation)
        do { try await Task.sleep(for: delay) }
        catch { cancelled = true; throw error }
        if fails { throw CodexClientError.failed }
        return "확인했습니다."
    }
}
