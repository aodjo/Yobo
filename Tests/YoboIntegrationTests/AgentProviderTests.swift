import XCTest
@testable import Yobo

final class AgentProviderTests: XCTestCase {
    /**
     * Checks model persistence and isolation from the generic API profile.
     *
     * Even when the endpoints coincide, the two profiles must not share
     * credentials or app permissions. No real API key is needed for this test.
     *
     * @returns {Void} XCTest reports incorrect routing or leaked preferences.
     * @throws {Error} The official URL or a sample catalog failed to decode.
     * @example
     * swift test --filter testOpenRouterProfile
     */
    @MainActor func testOpenRouterProfile() throws {
        let suite = "Yobo.openrouter.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.agent = .openRouter
        XCTAssertEqual(model.openRouterModel, "openrouter/auto")
        model.openRouterModel = "openrouter/free"
        model.apiConfiguration = APIConfiguration(address: APIConfiguration.openRouter.address, model: "custom")
        model.setPolicy(.deny, for: .note, provider: model.permissionProvider)
        let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { restored.shutdown() }
        XCTAssertEqual(restored.agent, .openRouter)
        XCTAssertEqual(restored.openRouterConfiguration.model, "openrouter/free")
        XCTAssertEqual(try restored.openRouterConfiguration.endpoint().absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertNotEqual(restored.openRouterConfiguration.keychainService, restored.apiConfiguration.keychainService)
        XCTAssertEqual(restored.policy(.note, for: restored.permissionProvider), .deny)
        restored.agent = .api
        XCTAssertEqual(restored.apiConfiguration.model, "custom")
        XCTAssertEqual(restored.policy(.note, for: restored.permissionProvider), .allow)
        var invalid = APIConfiguration.openRouter
        invalid.address = "https://example.com"
        XCTAssertThrowsError(try invalid.endpoint())
        let data = Data(#"{"data":[{"id":"example/a","name":"Test model"},{"id":"openrouter/auto","name":"Auto"}]}"#.utf8)
        let catalog = try JSONDecoder().decode(OpenRouterCatalog.self, from: data)
        XCTAssertEqual(catalog.matches("").first?.id, "openrouter/auto")
        XCTAssertEqual(catalog.matches("TEST").first?.id, "example/a")
        XCTAssertEqual(catalog.matches("OPENROUTER/").count, 1)
    }

    /**
     * Checks the default, persisted choice and invalid API configuration.
     *
     * Selecting an incomplete API must fail locally without contacting a
     * different agent. Returning to the app retains the selection and draft.
     *
     * @async
     * @returns {Void} No value. XCTest reports a lost setting or request.
     * @throws {Error} The fixture wait is interrupted.
     * @example
     * swift test --filter testAgentChoiceSurvivesRestart
     */
    @MainActor func testAgentChoiceSurvivesRestart() async throws {
        let suite = "dev.aodjo.Yobo.providers.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(model.agent, .codex)
        model.agent = .api
        model.aiDraft = "초안"
        model.submitAIQuestion()
        XCTAssertEqual(model.aiActivity, "API 연결 중")
        for _ in 0..<100 where model.isAskingAI { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(model.aiError)
        XCTAssertEqual(model.aiDraft, "초안")
        XCTAssertTrue(model.aiConversations.isEmpty)
        model.apiConfiguration = APIConfiguration(address: "https://example.org/v1", model: "test")
        model.agent = .claude
        let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { restored.shutdown() }
        XCTAssertEqual(restored.agent, .claude)
        XCTAssertEqual(restored.apiConfiguration, model.apiConfiguration)
    }

    /**
     * Verifies the request and credential scope for compatible endpoints.
     *
     * Both full URLs and base paths are accepted. Plain HTTP is limited to
     * loopback servers and secrets cannot be stored in the URL.
     *
     * @returns {Void} No value. XCTest reports unsafe or duplicated paths.
     * @throws {Error} A valid endpoint failed to resolve.
     * @example
     * swift test --filter testChatCompletionEndpoints
     */
    func testChatCompletionEndpoints() throws {
        let full = "https://example.org/v1/chat/completions"
        for endpoint in [full, "https://example.org/v1/"] {
            XCTAssertEqual(try APIConfiguration(address: endpoint).endpoint().absoluteString, full)
        }
        XCTAssertNoThrow(try APIConfiguration(address: "http://127.0.0.1:3000/v1").endpoint())
        for url in ["http://example.org", "https://example.org?key=test", "https://user@example.org"] {
            XCTAssertThrowsError(try APIConfiguration(address: url).endpoint())
        }
    }

    /**
     * Exercises the Claude stream reader without touching a personal account.
     *
     * The disposable CLI checks its stdin and emits a text delta, reasoning
     * and a complete answer. Only the answer should reach the caller.
     *
     * @async
     * @returns {Void} No value. XCTest reports malformed prompts or replies.
     * @throws {Error} The temporary launcher or stream failed.
     * @example
     * swift test --filter testClaudeStream
     */
    func testClaudeStream() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let script = #"""
        #!/usr/bin/env python3
        import sys,json
        assert '--no-session-persistence' in sys.argv
        assert json.load(sys.stdin)[-1]['content'] == '질문'
        print(json.dumps({'type':'stream_event','event':{'delta':{'type':'thinking_delta','thinking':'private'}}}))
        print(json.dumps({'type':'stream_event','event':{'delta':{'type':'text_delta','text':'답'}}}))
        print(json.dumps({'type':'result','is_error':False,'result':'답변'}))
        """#
        try Data(script.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        let client = LocalAgentClient(cli: .claude, executableURL: file)
        let reply = try await client.answer(to: [AIMessage(role: "user", content: "질문")], onUpdate: {
            XCTAssertTrue(["답", "답변"].contains($0))
        })
        XCTAssertEqual(reply, "답변")
    }
}
