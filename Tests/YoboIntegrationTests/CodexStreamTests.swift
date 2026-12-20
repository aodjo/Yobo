import Foundation
import XCTest
@testable import Yobo

final class CodexStreamTests: XCTestCase {
    /**
     * Verifies search restrictions at both launch and thread creation.
     *
     * Only the approval mode advertises a gated tool. The isolated search
     * process receives neither app control nor utility tools.
     *
     * @async
     * @returns {Void} XCTest reports an unexpected tool or mode.
     * @throws {Error} The CLI fixture detected a configuration mismatch.
     * @example
     * swift test --filter testWebSearchModes
     */
    func testWebSearchModes() async throws {
        let directory = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        for (mode, name) in [(CodexWebMode.disabled, "disabled"), (.ask, "ask"), (.searchOnly, "isolated")] {
            let client = LocalAgentClient(executableURL: directory.appendingPathComponent("codex"), webMode: mode,
                                          yoboHandler: { _ in XCTFail("Unexpected call"); return nil })
            let reply = try await client.answer(to: [AIMessage(role: "user", content: "web-" + name)])
            XCTAssertEqual(reply, "ok")
        }
        XCTAssertNil(YoboAction.decode("yobo_web_search", ["query": "weather"]))
        XCTAssertNil(YoboAction.decode("yobo_web_search", ["query": " "], webSearch: true))
        XCTAssertNotNil(YoboAction.decode("yobo_web_search", ["query": "weather"], webSearch: true))
    }

    /**
     * Verifies that a rejected preview cannot authorize another action.
     *
     * The worker must stop before launching an app. Cancellation must also
     * remove the pending preview without waiting for a button click.
     *
     * @async
     * @returns {Void} No value. XCTest reports leaked or stale approvals.
     * @throws {Error} A preview does not arrive or the transport fails.
     * @example
     * swift test --filter testComputerApprovalDenialAndCancellation
     */
    @MainActor func testComputerApprovalDenialAndCancellation() async throws {
        let approval = ComputerApproval.shared
        for cancel in [false, true] {
            let worker = Task.detached {
                let tool = ComputerTool()
                let args: [String: Any] = ["action": "open", "bundleID": "com.apple.finder", "element": 0, "text": ""]
                let result = try tool.call(args, check: { try Task.checkCancellation() })
                guard result["success"] as? Bool == false else { return false }
                let retry = try tool.call(args, check: { throw CancellationError() })
                return retry["success"] as? Bool == false
            }
            defer { worker.cancel() }
            for _ in 0..<100 where approval.pending == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            let request = try XCTUnwrap(approval.pending)
            if cancel {
                worker.cancel()
                do {
                    _ = try await worker.value
                    XCTFail("Cancelled approval returned a result")
                } catch is CancellationError {}
            } else {
                approval.resolve(request, allow: false)
                approval.resolve(request, allow: true)
                let blocked = try await worker.value
                XCTAssertTrue(blocked)
            }
            XCTAssertFalse(request.allowed)
            XCTAssertNil(approval.pending)
        }
    }

    /**
     * Verifies fragmented UTF-8 JSONL, real early updates, and final reconciliation.
     *
     * Reasoning events must never appear in answer snapshots. A completed item
     * replaces its accumulated deltas rather than duplicating the same text.
     *
     * @async
     * @returns {Void} No value; XCTest reports buffered or corrupted output.
     * @throws {Error} The fixture executable or production transport fails.
     * @example
     * swift test --filter testCodexStreamHandlesFragmentedUnicode
     */
    func testCodexStreamHandlesFragmentedUnicode() async throws {
        let directory = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let updates = LockedAIUpdates()
        let activities = LockedAIUpdates()
        let reply = try await LocalAgentClient(executableURL: directory.appendingPathComponent("codex"))
            .answer(to: [AIMessage(role: "user", content: "normal")], onUpdate: { updates.append($0) },
                    onActivity: { activities.append($0) })
        XCTAssertEqual(activities.values, ["요청 확인 중", "웹 검색 중 · 서울 날씨", "검색 결과 확인 중 · example.org",
                                           "창 내용 확인 중", "작업 상태 확인 중"])
        XCTAssertEqual(reply, "안녕하세요.")
        XCTAssertEqual(updates.values.first, "안녕")
        XCTAssertEqual(updates.values.last, reply)
        XCTAssertFalse(updates.values.contains(where: { $0.contains("private reasoning") }))
    }

    /**
     * Exercises the registered timer tool through a real JSONL subprocess.
     *
     * Out-of-range durations and a second mutation must be rejected while
     * status remains readable after the first accepted start.
     *
     * @async
     * @returns {Void} XCTest reports unexpected calls or results.
     * @throws {Error} Fixture creation or transport failed.
     * @example
     * swift test --filter testTimerToolProtocol
     */
    func testTimerToolProtocol() async throws {
        let directory = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let actions = LockedAIUpdates()
        let client = LocalAgentClient(executableURL: directory.appendingPathComponent("codex"), yoboHandler: { action in
            guard case let .timer(command, seconds) = action else { return nil }
            actions.append("\(command.rawValue) \(seconds)")
            return "ok"
        })
        let reply = try await client.answer(to: [AIMessage(role: "user", content: "timer-test")])
        XCTAssertEqual(reply, "안녕하세요.")
        XCTAssertEqual(actions.values, ["start 120", "status 0"])
    }

    /**
     * Verifies cancellation unblocks a native pipe read and terminates its child.
     *
     * @async
     * @returns {Void} No value; XCTest reports a late success or stalled process.
     * @throws {Error} The fixture cannot be created or its wait is interrupted.
     * @example
     * swift test --filter testCodexStreamCancellationUnblocksRead
     */
    func testCodexStreamCancellationUnblocksRead() async throws {
        let directory = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let updates = LockedAIUpdates()
        let client = LocalAgentClient(executableURL: directory.appendingPathComponent("codex"))
        let request = Task { try await client.answer(to: [AIMessage(role: "user", content: "cancel")], onUpdate: { updates.append($0) }) }
        for _ in 0..<200 {
            if !updates.values.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(updates.values.isEmpty)
        let start = Date()
        request.cancel()
        do { _ = try await request.value; XCTFail("A cancelled stream completed successfully.") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    /**
     * Verifies provider failures cannot be returned as successful partial answers.
     *
     * @async
     * @returns {Void} No value; a quota failure retains its actionable error type.
     * @throws {Error} The fixture executable cannot be created.
     * @example
     * swift test --filter testCodexStreamFailureDoesNotCompletePartialAnswer
     */
    func testCodexStreamFailureDoesNotCompletePartialAnswer() async throws {
        let directory = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            _ = try await LocalAgentClient(executableURL: directory.appendingPathComponent("codex"))
                .answer(to: [AIMessage(role: "user", content: "fail")])
            XCTFail("A failed turn was returned as an answer.")
        } catch CodexClientError.usageLimit {} catch { XCTFail("Unexpected transport error: \(error)") }
    }

    /**
     * Creates a local protocol fixture without contacting Codex or real credentials.
     *
     * The script handles initialization, fragmented text, completion, and a stalled
     * generation. It validates the production launch's disabled MCP configuration.
     *
     * @returns {URL} The temporary executable directory owned by the caller.
     * @throws {Error} File creation or executable permissions cannot be applied.
     * @example
     * let directory = try makeFixture()
     */
    private func makeFixture() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Yobo-Protocol-Test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let script = #"""
        #!/usr/bin/env python3
        import json, sys, time
        assert 'mcp_servers={}' in sys.argv and 'stdio://' in sys.argv
        for line in sys.stdin:
            message = json.loads(line)
            identifier = message.get('id')
            if str(identifier).startswith('timer-'):
                assert message['result']['success'] == (identifier in ['timer-1','timer-3'])
            elif identifier == 'tool-test':
                assert not message['result']['success']
                assert message['result']['contentItems'][0]['text'] == 'Open the app first.'
                print(json.dumps({'method': 'turn/completed', 'params': dict(prefix, turn={'status': 'completed'})}), flush=True)
            elif identifier == 0:
                assert message['params']['capabilities']['experimentalApi']
                print(json.dumps({'id': 0, 'result': {}}), flush=True)
            elif identifier == 1:
                mode = message['params']['config']['web_search']
                assert ('--search' in sys.argv) == (mode == 'live')
                assert ('web_search="' + mode + '"') in sys.argv
                tools = message['params']['dynamicTools']
                assert message['params']['ephemeral'] and message['params']['approvalPolicy'] == 'never'
                print(json.dumps({'id': 1, 'result': {'thread': {'id': 'fixture-thread'}}}), flush=True)
            elif identifier == 2:
                question = json.loads(message['params']['input'][0]['text'])[-1]['content']
                prefix = {'threadId': 'fixture-thread', 'turnId': 'fixture-turn'}
                if question.startswith('web-'):
                    assert mode == ('live' if question == 'web-isolated' else 'disabled')
                    assert ('yobo_web_search' in [t['name'] for t in tools]) == (question == 'web-ask')
                    assert (not tools) == (question == 'web-isolated')
                    print(json.dumps({'method':'item/completed', 'params':dict(prefix, item={'type':'agentMessage','id':'answer','text':'ok'})}), flush=True)
                    print(json.dumps({'method':'turn/completed', 'params':dict(prefix, turn={'status':'completed'})}), flush=True)
                    continue
                assert mode == 'live' and tools[0]['name'] == 'yobo_computer'
                if question == 'timer-test':
                    assert tools[1]['name'] == 'yobo_timer'
                    for i, (action, seconds) in enumerate([('start', 86401), ('start', 120), ('reset', 0), ('status', 0)]):
                        args = dict(action=action, seconds=seconds)
                        print(json.dumps({'id': 'timer-'+str(i), 'method': 'item/tool/call', 'params': dict(prefix, tool='yobo_timer', arguments=args)}), flush=True)
                search = {'id': 'search', 'type': 'webSearch', 'query': '서울 날씨'}
                print(json.dumps({'method': 'item/started', 'params': dict(prefix, item=search)}), flush=True)
                search['action'] = {'type': 'openPage', 'url': 'https://example.org/path?private=1'}
                print(json.dumps({'method': 'item/completed', 'params': dict(prefix, item=search)}), flush=True)
                event = {'method': 'item/agentMessage/delta', 'params': dict(prefix, itemId='answer', delta='안녕')}
                data = (json.dumps(event, ensure_ascii=False) + '\n').encode()
                cut = data.index('안'.encode()) + 1
                sys.stdout.buffer.write(data[:cut]); sys.stdout.buffer.flush()
                time.sleep(0.02)
                sys.stdout.buffer.write(data[cut:]); sys.stdout.buffer.flush()
                print(json.dumps({'method': 'item/reasoning/textDelta', 'params': dict(prefix, delta='private reasoning')}), flush=True)
                if question == 'cancel':
                    time.sleep(30)
                time.sleep(0.15)
                if question == 'fail':
                    print(json.dumps({'method': 'turn/completed', 'params': dict(prefix, turn={'status': 'failed', 'error': {'message': 'quota exceeded'}})}), flush=True)
                else:
                    print(json.dumps({'method': 'item/agentMessage/delta', 'params': dict(prefix, itemId='answer', delta='하세요')}), flush=True)
                    print(json.dumps({'method': 'item/completed', 'params': dict(prefix, item={'type': 'agentMessage', 'id': 'answer', 'text': '안녕하세요.'})}), flush=True)
                    arguments = {'action': 'inspect', 'bundleID': 'dev.yobo.fixture.nonexistent', 'element': 0, 'text': ''}
                    print(json.dumps({'id': 'tool-test', 'method': 'item/tool/call', 'params': dict(prefix, tool='yobo_computer', arguments=arguments)}), flush=True)
        """#
        let executable = directory.appendingPathComponent("codex")
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return directory
    }
}

private final class LockedAIUpdates: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [String] = []
    var values: [String] { lock.withLock { snapshots } }

    /**
     * Records transport callbacks safely across the worker and test executors.
     *
     * @param {String} text - The accumulated assistant answer.
     * @returns {Void} No value; readers receive a consistent snapshot.
     * @example
     * updates.append("안녕")
     */
    func append(_ text: String) { lock.withLock { snapshots.append(text) } }
}
