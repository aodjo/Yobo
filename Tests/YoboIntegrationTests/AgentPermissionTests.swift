import XCTest
@testable import Yobo

final class AgentPermissionTests: XCTestCase {
    /**
     * Checks that stored grants migrate once and that permission choices are isolated.
     *
     * @returns {Void} XCTest reports provider leakage, forgotten choices or revived grants.
     * @throws {Error} Legacy settings could not be encoded.
     * @example
     * swift test --filter testPermissionMigrationAndIsolation
     */
    @MainActor func testPermissionMigrationAndIsolation() throws {
        let name = "Yobo.policy.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        let grant = CalendarGrant(provider: "Codex", operation: .list)
        defaults.set(try JSONEncoder().encode([grant]), forKey: "calendarGrants")
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(SettingsCategory.allCases.contains(.permissions))
        XCTAssertEqual(model.policy(.calendar(.list), for: "Codex"), .allow)
        XCTAssertEqual(model.policy(.calendar(.delete), for: "Codex"), .ask)
        XCTAssertEqual(model.policy(.calendar(.list), for: "Claude"), .ask)
        model.setPolicy(.ask, for: .calendar(.list), provider: "Codex")
        XCTAssertTrue(YoboModel.loadPermissions(from: defaults).isEmpty)
        model.setPolicy(.deny, for: .spotifyPlayback, provider: "Claude")
        model.setPolicy(.allow, for: .mac("com.apple.finder", .launch), provider: "Codex")
        model.managedApps = ["com.apple.finder"]
        let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { restored.shutdown() }
        XCTAssertEqual(restored.policy(.calendar(.list), for: "Codex"), .ask)
        XCTAssertEqual(restored.policy(.spotifyPlayback, for: "Claude"), .deny)
        XCTAssertEqual(restored.policy(.spotifyStatus, for: "Claude"), .allow)
        XCTAssertEqual(restored.policy(.spotifyPlayback, for: "Codex"), .allow)
        XCTAssertEqual(restored.policy(.mac("com.apple.finder", .launch), for: "Codex"), .allow)
        XCTAssertEqual(restored.policy(.mac("com.apple.finder", .inspect), for: "Codex"), .ask)
        XCTAssertEqual(restored.managedApps, ["com.apple.finder"])
    }

    /**
     * Confirms denial occurs before local state changes or an approval prompt.
     *
     * @async
     * @returns {Void} XCTest reports any blocked mutation.
     * @throws {Error} An unexpected application error escaped the policy check.
     * @example
     * swift test --filter testPermissionEnforcement
     */
    @MainActor func testPermissionEnforcement() async throws {
        let name = "Yobo.policy.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: name) }
        let selected = model.selected
        for (permission, action) in [(AgentPermission.note, YoboAction.append("blocked")), (.timer, .timer(.start, 42)), (.panels, .open(.notes))] {
            model.setPolicy(.deny, for: permission, provider: "Codex")
            do {
                _ = try await model.performLocal(action, provider: "Codex")
                XCTFail("Blocked action executed")
            } catch is AgentError {}
        }
        XCTAssertEqual(model.note, "")
        XCTAssertFalse(model.focus.running)
        XCTAssertEqual(model.selected, selected)
        XCTAssertNil(ComputerApproval.shared.pending)
        let blocked = try await Task.detached {
            let tool = ComputerTool()
            tool.policyLookup = { bundle, access in
                XCTAssertEqual(bundle, "com.apple.finder")
                XCTAssertEqual(access, .launch)
                return .deny
            }
            let args: [String: Any] = ["action": "open", "bundleID": "com.apple.finder", "element": 0, "text": ""]
            return try tool.call(args, check: { try Task.checkCancellation() })["success"] as? Bool == false
        }.value
        XCTAssertTrue(blocked)
        XCTAssertNil(ComputerApproval.shared.pending)
    }
}

extension AgentPermissionTests {
    /**
     * Checks search defaults and persisted decisions across agent selections.
     *
     * Switching away from OpenRouter must not apply its grant to another endpoint.
     *
     * @returns {Void} XCTest reports a missing or shared decision.
     * @example
     * swift test --filter testWebPermissionPerAgent
     */
    @MainActor func testWebPermissionPerAgent() {
        let name = "Yobo.web.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: name) }
        model.agent = .openRouter
        let router = model.permissionProvider
        XCTAssertEqual(model.policy(.webSearch, for: router), .ask)
        model.setPolicy(.allow, for: .webSearch, provider: router)
        XCTAssertEqual(YoboModel.loadPermissions(from: defaults)[router]?[.webSearch], .allow)
        for agent in [AgentProvider.claude, .api, .codex] {
            model.agent = agent
            XCTAssertEqual(model.policy(.webSearch, for: model.permissionProvider), agent == .codex ? .allow : .ask)
        }
        model.setPolicy(.ask, for: .webSearch, provider: router)
        XCTAssertNil(YoboModel.loadPermissions(from: defaults)[router]?[.webSearch])
    }

    /**
     * Checks search registration without accessing a key or sending a paid request.
     *
     * Ordinary chats and custom endpoints must omit OpenRouter server tools.
     *
     * @returns {Void} XCTest reports unexpected search capabilities.
     * @throws {Error} A request could not be encoded or inspected.
     * @example
     * swift test --filter testOpenRouterSearchPayload
     */
    func testOpenRouterSearchPayload() throws {
        let chat = ChatAPIClient(configuration: .openRouter)
        let search = ChatAPIClient(configuration: .openRouter, enableSearch: true)
        let custom = ChatAPIClient(configuration: APIConfiguration(), enableSearch: true)
        for client in [chat, search, custom] {
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: client.payload([])) as? [String: Any])
            if client.enableSearch && client.configuration.provider == .openRouter {
                XCTAssertEqual(body["tools"] as? [[String: String]], [["type": "openrouter:web_search"]])
            } else {
                XCTAssertNil(body["tools"])
            }
        }
        var legacy = APIConfiguration.openRouter
        legacy.model += ":online"
        XCTAssertThrowsError(try ChatAPIClient(configuration: legacy).payload([]))
    }
}
