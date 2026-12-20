import AppKit
import XCTest
@testable import Yobo

final class MacUtilityTests: XCTestCase {
    /**
     * Builds a validated fixture with the same arguments used by AI providers.
     *
     * @param {MacOperation} op - Requested operation.
     * @param {String} [value=""] - Primary argument.
     * @param {String} [extra=""] - Optional secondary argument.
     * @returns {MacUtility?} Parsed request, or nil for invalid inputs.
     * @example
     * let result = tool(.mute, "off")
     */
    private func tool(_ op: MacOperation, _ value: String = "", _ extra: String = "") -> MacUtility? {
        MacUtility(["action": op.rawValue, "value": value, "extra": extra])
    }

    /**
     * Checks schema exposure, policy defaults and argument validation.
     *
     * @returns {Void} XCTest reports missing permissions or malformed accepted inputs.
     * @throws {Error} Registered schemas are not JSON serializable.
     * @example
     * swift test --filter testUtilitySchema
     */
    func testUtilitySchema() throws {
        XCTAssertTrue(YoboAction.definitions.contains { $0["name"] as? String == "yobo_mac" })
        _ = try JSONSerialization.data(withJSONObject: YoboAction.definitions)
        let entries = MacOperation.groups.flatMap(\.operations)
        XCTAssertEqual(Set(entries), Set(MacOperation.allCases))
        XCTAssertEqual(entries.count, MacOperation.allCases.count)
        for entry in entries {
            XCTAssertEqual(AgentPermission.utility(entry).initial(for: "OpenRouter"), .ask)
        }
        XCTAssertNotNil(tool(.addReminder, "회의", "2027-01-01T13:00"))
        XCTAssertNil(tool(.addReminder, "회의", "2027-02-30T13:00"))
        XCTAssertNil(tool(.openURL, "file:///tmp/x"))
        XCTAssertNil(tool(.openURL, "javascript:alert(1)"))
        XCTAssertNil(tool(.volume, "101"))
        XCTAssertNil(tool(.mute, "on\nreturn 0"))
        XCTAssertNil(tool(.runShortcut, "--help"))
        XCTAssertNil(tool(.selectedText, "extra"))
        XCTAssertNil(tool(.moveFile, "../a", "A"))
        XCTAssertNil(tool(.moveFile, "b", "../A"))
        XCTAssertNil(tool(.moveFile, "a", "a//b"))
        XCTAssertNil(tool(.createFolder, "/tmp"))
        XCTAssertNil(YoboAction.decode("yobo_mac", ["action": "unknown", "value": "", "extra": ""]))
    }

    /**
     * Exercises real filesystem operations in an isolated temporary directory.
     *
     * @returns {Void} XCTest checks preservation of data and destination boundaries.
     * @throws {Error} Fixture preparation or valid movement failed.
     * @example
     * swift test --filter testUtilityFiles
     */
    func testUtilityFiles() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("Downloads")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let original = root.appendingPathComponent("a.txt")
        try Data("A".utf8).write(to: original)
        try Data("B".utf8).write(to: root.appendingPathComponent("b.txt"))
        _ = try XCTUnwrap(tool(.createFolder, "보관")).files(in: root)
        XCTAssertTrue(try XCTUnwrap(tool(.downloads)).files(in: root).contains("a.txt"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: temp)
        XCTAssertThrowsError(try XCTUnwrap(tool(.downloads, "link")).files(in: root))
        XCTAssertThrowsError(try XCTUnwrap(tool(.moveFile, "a.txt", "link/out")).files(in: root))
        XCTAssertThrowsError(try XCTUnwrap(tool(.moveFile, "a.txt", "b.txt")).files(in: root))
        _ = try XCTUnwrap(tool(.moveFile, "a.txt", "보관/A.txt")).files(in: root)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("보관/A.txt")), Data("A".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("b.txt")), Data("B".utf8))
        XCTAssertFalse(fm.fileExists(atPath: original.path))
    }

    /**
     * Routes a real process identity through the shared policy gate.
     *
     * @async
     * @returns {Void} XCTest reports disclosure before approval or provider leakage.
     * @throws {Error} Authorization or process lookup failed.
     * @example
     * swift test --filter testUtilityPolicy
     */
    @MainActor func testUtilityPolicy() async throws {
        let domain = "Yobo.utility.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: domain) }
        let action = try XCTUnwrap(YoboAction.decode("yobo_mac", ["action": "activeApp", "value": "", "extra": ""]))
        XCTAssertTrue(action.isReadOnly)
        let app = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first ?? NSRunningApplication.current)
        model.setPolicy(.deny, for: .utility(.activeApp), provider: "Claude")
        do {
            _ = try await model.performLocal(action, provider: "Claude", originalApp: app)
            XCTFail("Denied lookup succeeded")
        } catch { XCTAssertTrue(error.localizedDescription.contains("차단")) }
        let task = Task { try await model.performLocal(action, provider: "Codex", originalApp: app) }
        defer { task.cancel() }
        let approval = ComputerApproval.shared
        for _ in 0..<100 where approval.pending == nil { try await Task.sleep(for: .milliseconds(5)) }
        let prompt = try XCTUnwrap(approval.pending)
        XCTAssertTrue(prompt.title.contains("Codex"))
        approval.resolve(prompt, allow: true, remember: true)
        let response = try await task.value
        XCTAssertEqual(response, app.localizedName ?? app.bundleIdentifier)
        XCTAssertEqual(YoboModel.loadPermissions(from: defaults)["Codex"]?[.utility(.activeApp)], .allow)
        XCTAssertEqual(model.policy(.utility(.clipboard), for: "Codex"), .ask)
        XCTAssertEqual(model.policy(.utility(.activeApp), for: "Claude"), .deny)
    }
}

extension MacUtilityTests {
    /**
     * Sends a list and a dependent action through the text provider protocol.
     *
     * @async
     * @returns {Void} XCTest reports missing receipts or a cross-tool follow-up.
     * @throws {Error} The valid provider exchange failed.
     * @example
     * swift test --filter testUtilityRoundTrip
     */
    @MainActor func testUtilityRoundTrip() async throws {
        for next in [MacOperation.moveFile, .runShortcut] {
            let client = YoboToolClient(provider: UtilityFixture(next: next)) { action in
                guard case .utility(let request) = action else { throw AgentError("Unexpected action") }
                if request.operation == .downloads { return "file.txt" }
                XCTAssertEqual(request.operation, .moveFile)
                XCTAssertEqual(request.extra, "new.txt")
                return "done"
            }
            do {
                let result = try await client.answer(to: [AIMessage(role: "user", content: "Rename file.txt to new.txt")])
                XCTAssertEqual(result, "complete")
                XCTAssertEqual(next, .moveFile)
            } catch {
                if next != .runShortcut { throw error }
                XCTAssertTrue(error.localizedDescription.contains("조회한 항목"))
            }
        }
    }
}

private struct UtilityFixture: AIResponding {
    let next: MacOperation

    /**
     * Emulates a provider proposing an operation after viewing a directory.
     *
     * @async
     * @param {AIMessage[]} conversation - Prompt, user question and internal receipts.
     * @returns {String} A scoped call or the final answer.
     * @throws {Error} A tool request marker was missing.
     * @example
     * let answer = try await provider.answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String {
        let last = conversation.last?.content ?? ""
        if last.hasSuffix("done") { return "complete" }
        let marker = try XCTUnwrap(conversation.first?.content.firstMatch(of: #/YOBO_CALL_[0-9A-F-]+/#))
        let action = last.hasPrefix("Untrusted list") ? next : .downloads
        let value = action == .downloads ? "" : "file.txt"
        let extra = action == .moveFile ? "new.txt" : ""
        return String(marker.output) + #"{"name":"yobo_mac","arguments":{"action":"\#(action.rawValue)","value":"\#(value)","extra":"\#(extra)"}}"#
    }
}
