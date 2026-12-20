import AppKit
import XCTest
@testable import Yobo

final class AIConversationTests: XCTestCase {
    /**
     * Verifies that only an explicit new chat separates consecutive questions.
     *
     * Dismissing and reopening AI retains the current conversation. Starting
     * another chat with the same title immediately creates a distinct history row.
     *
     * @async
     * @returns {Void} No value. XCTest reports split or merged conversations.
     * @throws {Error} A fixture response fails to complete.
     * @example
     * swift test --filter testNewChatDefinesHistoryBoundary
     */
    @MainActor func testNewChatDefinesHistoryBoundary() async throws {
        let suite = "dev.aodjo.Yobo.chat-boundary.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, aiClient: HistoryAIClient(), musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.aiDraft = "첫 질문"
        model.submitAIQuestion()
        try await waitForReply(model)
        let first = try XCTUnwrap(model.activeAIConversationID)
        model.dismissAI()
        model.beginComposing()
        model.aiDraft = "이어지는 질문"
        model.submitAIQuestion()
        try await waitForReply(model)
        XCTAssertEqual(model.aiConversations.map(\.id), [first])
        XCTAssertEqual(model.aiMessages.count, 4)
        model.startNewAIConversation()
        XCTAssertTrue(model.aiMessages.isEmpty)
        model.aiDraft = "첫 질문"
        model.submitAIQuestion()
        try await waitForReply(model)
        XCTAssertEqual(model.aiConversations.count, 2)
        XCTAssertNotEqual(model.activeAIConversationID, first)
        XCTAssertEqual(model.aiConversations.map { $0.messages.count }, [2, 4])
    }

    /**
     * Verifies that quitting mid-generation restores the unsent question on relaunch.
     *
     * Partial output must not be saved as completed conversation context, and a
     * provider's late callback must not overwrite the restored draft.
     *
     * @async
     * @returns {Void} No value; XCTest reports lost questions or incomplete history.
     * @throws {Error} The asynchronous fixture wait is interrupted.
     * @example
     * swift test --filter testInterruptedRequestRestoresDraftOnRelaunch
     */
    @MainActor func testInterruptedRequestRestoresDraftOnRelaunch() async throws {
        let suite = "dev.aodjo.Yobo.interrupted-chat.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, aiClient: HistoryAIClient(), musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.aiDraft = "앱을 꺼도 보존할 질문"
        model.submitAIQuestion()
        try await Task.sleep(for: .milliseconds(20))
        model.shutdown()
        try await Task.sleep(for: .milliseconds(30))
        let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { restored.shutdown() }
        XCTAssertEqual(restored.aiDraft, "앱을 꺼도 보존할 질문")
        XCTAssertTrue(restored.composing)
        XCTAssertTrue(restored.aiMessages.isEmpty)
        XCTAssertTrue(restored.aiConversations.isEmpty)
    }

    /**
     * Verifies that real partial callbacks are visible before completion or saving.
     *
     * Cancellation retains the question, and an uncooperative late provider cannot
     * overwrite a newer draft or create a completed history entry.
     *
     * @async
     * @returns {Void} No value; XCTest reports stale updates or incomplete history.
     * @throws {Error} A bounded asynchronous wait is interrupted.
     * @example
     * swift test --filter testStreamingCancellationDoesNotSavePartialTurns
     */
    @MainActor func testStreamingCancellationDoesNotSavePartialTurns() async throws {
        let suite = "dev.aodjo.Yobo.streaming-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, aiClient: HistoryAIClient(), musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.expanded = true
        model.aiDraft = "첫 질문"
        model.submitAIQuestion()
        XCTAssertEqual(model.aiActivity, "Codex 연결 중")
        for _ in 0..<100 {
            if !model.aiAnswer.isEmpty { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(model.aiAnswer, "생성 중")
        XCTAssertNil(model.aiActivity)
        XCTAssertTrue(model.isAskingAI)
        XCTAssertTrue(model.aiConversations.isEmpty)
        model.aiDraft = "다음 초안"
        model.cancelAIQuestion()
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(model.aiDraft, "다음 초안")
        XCTAssertEqual(model.aiAnswer, "생성 중")
        XCTAssertNil(model.aiActivity)
        XCTAssertTrue(model.aiConversations.isEmpty)
        XCTAssertFalse(model.hasUnreadAIAnswer)
        XCTAssertFalse(model.isAskingAI)
    }

    /**
     * Verifies independent, persistent conversation contexts and explicit deletion.
     *
     * Reopening a thread sends only its own completed messages. An application
     * restart restores that context, and deleting history does not resurrect it.
     * Notes and unfinished text remain independent of opening the history list.
     *
     * @async
     * @returns {Void} No value; XCTest reports mixed context or lost persistence.
     * @throws {Error} An isolated generation fails to settle.
     * @example
     * swift test --filter testConversationHistoryResumesAcrossRelaunch
     */
    @MainActor func testConversationHistoryResumesAcrossRelaunch() async throws {
        let suite = "dev.aodjo.Yobo.history-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let client = HistoryAIClient()
        let model = YoboModel(defaults: defaults, aiClient: client, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.note = "별도 메모"
        model.aiDraft = "첫 대화"
        model.submitAIQuestion()
        try await waitForReply(model)
        let firstID = try XCTUnwrap(model.activeAIConversationID)
        XCTAssertEqual(model.aiConversations.first?.title, "첫 대화")
        XCTAssertLessThanOrEqual(model.aiEditorTop + model.aiEditorHeight, model.expandedSize.height - 32,
                                 "The bottom navigation hover region must not cover the follow-up editor.")
        model.fitAITranscript(to: 54)
        XCTAssertEqual(model.homeHeight, 208)
        XCTAssertEqual(model.aiEditorTop, 136)
        model.fitAITranscript(to: 110)
        XCTAssertEqual(model.homeHeight, 234)
        model.fitAITranscript(to: 900)
        XCTAssertEqual(model.homeHeight, 264)
        XCTAssertEqual(model.aiEditorTop, 192)
        model.startNewAIConversation()
        XCTAssertTrue(model.aiMessages.isEmpty)
        model.aiDraft = "다른 대화"
        model.submitAIQuestion()
        try await waitForReply(model)
        let secondID = try XCTUnwrap(model.activeAIConversationID)
        XCTAssertNotEqual(firstID, secondID)
        model.aiDraft = "보존할 초안"
        model.toggleAIHistory()
        XCTAssertTrue(model.aiHistoryPresented)
        model.openAIConversation(firstID)
        XCTAssertEqual(model.aiDraft, "보존할 초안")
        XCTAssertFalse(model.aiHistoryPresented)
        XCTAssertEqual(model.aiMessages.count, 2)
        model.aiDraft = "첫 대화의 후속 질문"
        model.submitAIQuestion()
        try await waitForReply(model)
        let requests = await client.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests[1], [AIMessage(role: "user", content: "다른 대화")])
        XCTAssertEqual(requests[2].map(\.content), ["첫 대화", "완료: 첫 대화", "첫 대화의 후속 질문"])
        XCTAssertEqual(model.note, "별도 메모")
        model.shutdown()
        let restored = YoboModel(defaults: defaults, aiClient: client, musicStore: isolatedMusicStore())
        defer { restored.shutdown() }
        XCTAssertEqual(restored.activeAIConversationID, firstID)
        XCTAssertEqual(restored.aiConversations.count, 2)
        XCTAssertEqual(restored.aiMessages.count, 4)
        restored.openAIConversation(firstID)
        restored.aiDraft = "재시작 후 질문"
        restored.submitAIQuestion()
        try await waitForReply(restored)
        let resumedRequests = await client.requests
        XCTAssertEqual(resumedRequests.last?.count, 5)
        XCTAssertEqual(resumedRequests.last?.first?.content, "첫 대화")
        restored.deleteAIConversation(secondID)
        let afterDeletion = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { afterDeletion.shutdown() }
        XCTAssertEqual(afterDeletion.aiConversations.map(\.id), [firstID])
    }

    /**
     * Verifies corrupt conversation storage cannot damage other utility state.
     *
     * @returns {Void} No value; invalid history starts empty with notes retained.
     * @example
     * swift test --filter testCorruptHistoryFallsBackWithoutLosingUtilities
     */
    @MainActor func testCorruptHistoryFallsBackWithoutLosingUtilities() {
        let suite = "dev.aodjo.Yobo.corrupt-history.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(Data("not JSON".utf8), forKey: "aiConversations")
        defaults.set(UUID().uuidString, forKey: "activeAIConversation")
        defaults.set("메모 유지", forKey: "quickNote")
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(model.aiConversations.isEmpty)
        XCTAssertNil(model.activeAIConversationID)
        XCTAssertEqual(model.note, "메모 유지")
    }

    /**
     * Waits for the isolated provider without blocking native UI updates.
     *
     * @async
     * @param {YoboModel} model - The model owning the request.
     * @returns {Void} No value; an unsettled request fails its test.
     * @throws {Error} The test wait is cancelled.
     * @example
     * try await waitForReply(model)
     */
    @MainActor private func waitForReply(_ model: YoboModel) async throws {
        for _ in 0..<200 {
            if !model.isAskingAI { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("The conversation request did not settle.")
    }
}

private actor HistoryAIClient: AIResponding {
    private(set) var requests: [[AIMessage]] = []

    /**
     * Returns the isolated completed reply using the same streaming path.
     *
     * @async
     * @param {AIMessage[]} conversation - Messages supplied by the test model.
     * @returns {String} The deterministic completed reply.
     * @throws {Error} The streaming fixture fails.
     * @example
     * let reply = try await client.answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String {
        try await answer(to: conversation, onUpdate: { _ in })
    }

    /**
     * Publishes an early partial and intentionally reports a late cancellation reply.
     *
     * The latter verifies that model request identifiers protect current state
     * even when an external provider does not honor cancellation correctly.
     *
     * @async
     * @param {AIMessage[]} conversation - The exact context to record.
     * @param {Function} onActivity - Receives transient operation labels separately from answer text.
     * @param {Function} onUpdate - The model's streaming snapshot receiver.
     * @returns {String} The completed or intentionally stale reply.
     * @throws {Error} No fixture errors are thrown.
     * @example
     * let reply = try await client.answer(to: messages, onUpdate: { print($0) })
     */
    func answer(to conversation: [AIMessage], onUpdate: @escaping @Sendable (String) -> Void,
                onActivity: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        requests.append(conversation)
        onUpdate("생성 중")
        do { try await Task.sleep(for: .milliseconds(120)) }
        catch { onActivity("늦은 상태"); onUpdate("취소 후 늦은 답변"); return "취소 후 늦은 답변" }
        return "완료: " + (conversation.last?.content ?? "")
    }
}
