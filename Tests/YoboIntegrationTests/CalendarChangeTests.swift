import XCTest
@testable import Yobo

final class CalendarChangeTests: XCTestCase {
    /**
     * Confirms old calendar preferences cannot authorize a new operation.
     *
     * @returns {Void} XCTest reports lost or expanded permissions.
     * @throws {Error} A legacy or current record cannot round-trip.
     * @example
     * swift test --filter testLegacyCalendarGrants
     */
    func testLegacyCalendarGrants() throws {
        let data = Data(#"[{"provider":"Codex","createsEvents":true},{"provider":"API","createsEvents":false}]"#.utf8)
        let grants = try JSONDecoder().decode([CalendarGrant].self, from: data)
        XCTAssertEqual(grants.map(\.operation), [.create, .list])
        let updated = grants + [CalendarGrant(provider: "Codex", operation: .delete)]
        XCTAssertEqual(try JSONDecoder().decode([CalendarGrant].self, from: JSONEncoder().encode(updated)), updated)
        XCTAssertFalse(updated.contains(CalendarGrant(provider: "Codex", operation: .update)))
    }

    /**
     * Verifies strict replacement semantics and rejection of expired handles.
     *
     * The empty session never accesses a physical calendar or approval prompt.
     *
     * @async
     * @returns {Void} XCTest reports invalid calls or stale handles that were accepted.
     * @throws {Error} A valid command fails to decode.
     * @example
     * swift test --filter testCalendarChangeValidation
     */
    @MainActor func testCalendarChangeValidation() async throws {
        var args: [String: Any] = ["action": "delete", "ref": UUID().uuidString, "title": "", "start": "", "end": "", "allDay": false]
        let deletion = try XCTUnwrap(CalendarChange(arguments: args))
        XCTAssertEqual(deletion.operation, .delete)
        XCTAssertNil(deletion.schedule)
        let suite = "Yobo.calendarChange.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.calendarGrants = [CalendarGrant(provider: "Codex", operation: .delete)]
        do {
            _ = try await deletion.run(provider: "Codex", model: model, session: CalendarSession())
            XCTFail("An unknown event handle was accepted")
        } catch { XCTAssertTrue(error is AgentError) }
        XCTAssertNil(ComputerApproval.shared.pending)
        args["title"] = "안녕"
        XCTAssertNil(CalendarChange(arguments: args))
        args["action"] = "update"
        let rename = try XCTUnwrap(CalendarChange(arguments: args))
        XCTAssertEqual(rename.newTitle, "안녕")
        XCTAssertNil(rename.schedule)
        args["title"] = ""
        XCTAssertNil(CalendarChange(arguments: args))
        args["start"] = "2026-12-21T01:00"
        XCTAssertNil(CalendarChange(arguments: args))
        args["end"] = "2026-12-21T02:00"
        let move = try XCTUnwrap(CalendarChange(arguments: args))
        XCTAssertNil(move.newTitle)
        XCTAssertEqual(move.schedule?.interval, "2026-12-21 01:00 ~ 2026-12-21 02:00")
        args["ref"] = "안녕"
        XCTAssertNil(CalendarChange(arguments: args))
    }

    /**
     * Exercises the calendar list and change sequence on text-only providers.
     *
     * @async
     * @returns {Void} XCTest reports wrong tool order, wrong target or missing final receipt.
     * @throws {Error} A simulated exchange failed.
     * @example
     * swift test --filter testCalendarLookupBeforeDeletion
     */
    func testCalendarLookupBeforeDeletion() async throws {
        let fixture = CalendarFixture()
        let client = YoboToolClient(provider: fixture) { action in
            switch action {
            case .calendar(let request) where request.title == nil:
                return "안녕 " + fixture.ref
            case .calendarChange(let change) where change.operation == .delete && change.ref == fixture.ref:
                return "삭제 완료"
            default: XCTFail("Unexpected tool call"); return nil
            }
        }
        let response = try await client.answer(to: [AIMessage(role: "user", content: "오늘 안녕 일정 삭제")])
        XCTAssertEqual(response, "삭제했어요.")
    }
}

private struct CalendarFixture: AIResponding {
    let ref = UUID().uuidString

    /**
     * Generates a list request followed by a deletion using the returned handle.
     *
     * @async
     * @param {AIMessage[]} conversation - Transport input and any prior tool result.
     * @returns {String} A scoped tool request or confirmation.
     * @throws {Error} The transport omitted the expected marker.
     * @example
     * let reply = try await CalendarFixture().answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String {
        let last = conversation.last?.content ?? ""
        if last.contains("삭제 완료") { return "삭제했어요." }
        let marker = try XCTUnwrap(conversation.first?.content.firstMatch(of: #/YOBO_CALL_[0-9A-F-]+/#))
        if last.contains(ref) {
            return String(marker.output) + #"{"name":"yobo_calendar_change","arguments":{"action":"delete","ref":"\#(ref)","title":"","start":"","end":"","allDay":false}}"#
        }
        return String(marker.output) + #"{"name":"yobo_calendar","arguments":{"action":"list","title":"","start":"2026-12-21T00:00","end":"2026-12-22T00:00","allDay":false}}"#
    }
}
