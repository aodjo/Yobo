import XCTest
@testable import Yobo

final class YoboActionTests: XCTestCase {
    /**
     * Checks that natural Korean note requests persist outside the transcript.
     *
     * Each provider receives the same input through the production composer.
     * Restoring the model verifies that previous lines survive a restart.
     *
     * @async
     * @returns {Void} XCTest reports missing, changed or duplicated note text.
     * @throws {Error} Waiting for a chat turn was interrupted.
     * @example
     * swift test --filter testQuickNoteFromChat
     */
    @MainActor func testQuickNoteFromChat() async throws {
        let suite = "Yobo.note.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.note = "기존 내용\n"
        for (agent, input) in zip(AgentProvider.allCases, ["내일 4시 회의 메모", "요보야, Call Sam 메모해 줘!", "우유 사기 메모해둬"]) {
            guard case .append = YoboAction.parse(input) else { return XCTFail(input) }
            model.agent = agent
            model.aiDraft = input
            model.submitAIQuestion()
            for _ in 0..<50 where model.isAskingAI { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(model.aiAnswer, "Quick Note에 저장했어요.")
        }
        let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { restored.shutdown() }
        XCTAssertEqual(restored.note, "기존 내용\n내일 4시 회의\nCall Sam\n우유 사기")
        for input in ["내 메모", "이전 메모", "회의 메모 보여줘", "회의 메모하지 마", "메모해줘", "회의 메모 방법 알려줘"] {
            if case .append = YoboAction.parse(input) { XCTFail(input) }
        }
    }

    /**
     * Runs a conversation with no configured API and checks real clock changes.
     *
     * The test covers all provider choices, context, persistence and cancellation
     * without sending a message to a remote endpoint.
     *
     * @async
     * @returns {Void} XCTest reports incorrect state or history.
     * @throws {Error} Waiting for the local command was interrupted.
     * @example
     * swift test --filter testLocalFocusConversation
     */
    @MainActor func testLocalFocusConversation() async throws {
        let suite = "Yobo.action.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        for (index, input) in ["1분 30초 타이머 맞춰줘", "얼마 남았어?", "잠깐 멈춰줘", "타이머 일시 정지",
                               "타이머 재개해줘", "타이머 초기화해줘"].enumerated() {
            model.agent = AgentProvider.allCases[index % 3]
            model.aiDraft = input
            model.submitAIQuestion()
            for _ in 0..<50 where model.isAskingAI { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertFalse(model.isAskingAI)
            XCTAssertNil(model.aiError)
            XCTAssertEqual(model.focus.running, [0, 1, 4].contains(index))
            XCTAssertEqual(model.focus.duration, 90)
            XCTAssertTrue(model.aiAnswer.contains("타이머"))
            XCTAssertEqual(model.aiMessages.count, (index + 1) * 2)
            if index == 1 { XCTAssertTrue(model.aiAnswer.contains("남았어요")) }
            if index == 2 {
                let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
                XCTAssertEqual(restored.focus.remaining, model.focus.remaining)
                XCTAssertFalse(restored.focus.running)
                restored.shutdown()
            }
        }
        XCTAssertEqual(model.secondsLeft, 90)
        model.aiDraft = "5분 타이머"
        model.submitAIQuestion()
        model.cancelAIQuestion()
        await Task.yield()
        XCTAssertFalse(model.focus.running)
        XCTAssertEqual(model.focus.duration, 90)
    }

    /**
     * Ensures explanations and negations are not interpreted as direct commands.
     *
     * @returns {Void} XCTest reports accidental matches or invalid durations.
     * @example
     * swift test --filter testActionBoundaries
     */
    func testActionBoundaries() {
        for input in ["타이머 설정 방법 알려줘", "타이머 멈추지 마", "10분", "시작", "어제 10분 타이머", "3!", ""] {
            XCTAssertNil(YoboAction.parse(input), input)
        }
        for input in ["25시간 타이머", "0초 타이머"] {
            guard case .invalidDuration = YoboAction.parse(input) else { return XCTFail(input) }
        }
        guard case .timer(.start, 3605) = YoboAction.parse("요보야, 타이머 1시간 5초로 설정해 줘") else {
            return XCTFail("Expected a composite duration")
        }
    }

    /**
     * Verifies navigation and append-only notes on an isolated model.
     *
     * @returns {Void} XCTest reports changes to existing text or missed navigation.
     * @throws {Error} The command could not be parsed.
     * @example
     * swift test --filter testUtilityActions
     */
    @MainActor func testUtilityActions() throws {
        let suite = "Yobo.utility.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.note = "첫 줄"
        _ = model.performLocal(try XCTUnwrap(YoboAction.parse("메모: Call Sam")))
        XCTAssertEqual(model.note, "첫 줄\nCall Sam")
        for (input, utility) in [("음악 열어줘", Utility.music), ("메모 보여줘", .notes), ("드롭파일 열어", .dropfile), ("타이머 열어", .focus)] {
            _ = model.performLocal(try XCTUnwrap(YoboAction.parse(input)))
            XCTAssertEqual(model.selected, utility)
        }
        var opened = false
        model.onOpenSettings = { opened = true }
        _ = model.performLocal(try XCTUnwrap(YoboAction.parse("설정 열어줘")))
        XCTAssertTrue(opened)
    }
}
