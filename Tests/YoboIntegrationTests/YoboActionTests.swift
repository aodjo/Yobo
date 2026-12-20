import XCTest
@testable import Yobo

final class YoboActionTests: XCTestCase {
    /**
     * Checks that even formerly recognized phrases always reach inference.
     *
     * A plain reply asking for clarification must not trigger any mutation.
     *
     * @async
     * @returns {Void} XCTest reports bypasses of the selected transport.
     * @throws {Error} Waiting for the agent was interrupted.
     * @example
     * swift test --filter testNoLocalCommandBypass
     */
    @MainActor func testNoLocalCommandBypass() async throws {
        let suite = "Yobo.agent.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, aiClient: ToolFixture(), musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.note = "기존 내용"
        let initial = model.selected
        for input in ["ㄴㅇㅇ 메모", "내일 5시 회의 메모", "메모: Test", "5분 타이머", "드롭파일 열어줘"] {
            model.aiDraft = input
            model.submitAIQuestion()
            for _ in 0..<50 where model.isAskingAI { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(model.aiAnswer, "확인: " + input)
            XCTAssertEqual(model.note, "기존 내용")
            XCTAssertFalse(model.focus.running)
            XCTAssertEqual(model.selected, initial)
        }
    }

    /**
     * Verifies a provider call, a single append and a second inference.
     *
     * The marker and tool JSON cannot appear in visible answer snapshots.
     *
     * @async
     * @returns {Void} XCTest reports failed persistence or leaked tool calls.
     * @throws {Error} The tool exchange failed.
     * @example
     * swift test --filter testNoteToolRoundTrip
     */
    @MainActor func testNoteToolRoundTrip() async throws {
        let suite = "Yobo.tool.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.note = "기존 내용\n"
        let client = YoboToolClient(provider: ToolFixture()) { action in
            try await model.performLocal(action, provider: "API")
        }
        let reply = try await client.answer(to: [AIMessage(role: "user", content: "잊지 않게 적어 둘래?")],
                                            onUpdate: { XCTAssertEqual($0, "회의 기록 완료") }, onActivity: { _ in })
        XCTAssertEqual(reply, "회의 기록 완료")
        let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { restored.shutdown() }
        XCTAssertEqual(restored.note, "기존 내용\n내일 5시 회의")
    }

    /**
     * Verifies argument boundaries and utility execution after tool selection.
     *
     * @async
     * @returns {Void} XCTest reports unsupported actions or state transitions.
     * @throws {Error} A valid request failed.
     * @example
     * swift test --filter testUtilityTools
     */
    @MainActor func testUtilityTools() async throws {
        let suite = "Yobo.actions.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        for text in ["ㄴㅇㅇ", "  ", "???"] { XCTAssertNil(YoboAction.decode("yobo_note", ["text": text])) }
        XCTAssertNil(YoboAction.decode("yobo_open", ["panel": "home"]))
        XCTAssertNil(YoboAction.decode("yobo_timer", ["action": "start", "seconds": 86401]))
        XCTAssertNil(YoboAction.decode("yobo_timer", ["action": "reset", "seconds": 60]))
        XCTAssertNil(YoboAction.decode("yobo_timer", ["action": "start", "seconds": true]))
        for command in FocusCommand.allCases {
            let action = try XCTUnwrap(YoboAction.decode("yobo_timer", ["action": command.rawValue, "seconds": command == .start ? 90 : 0]))
            let receipt = try await model.performLocal(action, provider: "Codex")
            XCTAssertEqual(model.focus.duration, 90)
            XCTAssertEqual(model.focus.running, command == .start || command == .resume)
            XCTAssertNotNil(receipt)
        }
        for utility in [Utility.music, .notes, .dropfile, .focus] {
            let action = try XCTUnwrap(YoboAction.decode("yobo_open", ["panel": utility.rawValue]))
            _ = try await model.performLocal(action, provider: "Codex")
            XCTAssertEqual(model.selected, utility)
        }
        var opened = false
        model.onOpenSettings = { opened = true }
        _ = try await model.performLocal(.settings, provider: "Codex")
        XCTAssertTrue(opened)
    }

    /**
     * Checks calendar validation and dismissal without touching real events.
     *
     * @async
     * @returns {Void} XCTest reports invalid intervals or unapproved work.
     * @throws {Error} Waiting for the approval preview failed.
     * @example
     * swift test --filter testCalendarPreview
     */
    @MainActor func testCalendarPreview() async throws {
        var args: [String: Any] = ["action": "create", "title": "회의", "start": "2026-12-22T17:00",
                                   "end": "2026-12-22T18:00", "allDay": false]
        for change in [["action": "delete"], ["end": "2026-12-22T16:59"], ["end": "2027-02-01T17:00"],
                       ["title": ""], ["start": "2026-12-32T17:00"]] {
            XCTAssertNil(CalendarRequest(arguments: args.merging(change) { _, new in new }))
        }
        args["allDay"] = true
        XCTAssertNil(CalendarRequest(arguments: args))
        args["start"] = "2026-12-22T00:00"
        args["end"] = "2026-12-23T00:00"
        let approval = ComputerApproval.shared
        for create in [true, false] {
            if !create { args["action"] = "list"; args["title"] = ""; args["allDay"] = false }
            let request = try XCTUnwrap(CalendarRequest(arguments: args))
            let task = Task { try await request.run(provider: "API") }
            defer { task.cancel() }
            for _ in 0..<100 where approval.pending == nil { try await Task.sleep(for: .milliseconds(5)) }
            let preview = try XCTUnwrap(approval.pending)
            XCTAssertTrue(preview.detail.contains(create ? "회의" : "API"))
            if create { approval.resolve(preview, allow: false) } else { task.cancel() }
            do { _ = try await task.value; XCTFail("Unapproved operation") }
            catch { XCTAssertTrue(create ? error is AgentError : error is CancellationError) }
            XCTAssertNil(approval.pending)
        }
    }
}

private struct ToolFixture: AIResponding {
    /**
     * Simulates different decisions for plain, tool and post-tool requests.
     *
     * @async
     * @param {AIMessage[]} conversation - Current transport input.
     * @returns {String} A deterministic reply or a scoped tool request.
     * @throws {Error} The fixture cannot find the turn marker.
     * @example
     * let reply = try await ToolFixture().answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String {
        let last = conversation.last?.content ?? ""
        if last.contains("Quick Note에 저장했어요.") { return "회의 기록 완료" }
        guard last == "잊지 않게 적어 둘래?" else { return "확인: " + last }
        let marker = try XCTUnwrap(conversation.first?.content.firstMatch(of: #/YOBO_CALL_[0-9A-F-]+/#))
        return String(marker.output) + #"{"name":"yobo_note","arguments":{"text":"내일 5시 회의"}}"#
    }
}
