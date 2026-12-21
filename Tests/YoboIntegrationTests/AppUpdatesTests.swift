import AppKit
import XCTest
@testable import Yobo

final class AppUpdatesTests: XCTestCase {
    /**
     * Checks numeric ordering, normalized tags and the fixed release destination.
     * @returns {Void} Reports accidental downgrades or unsupported tag handling.
     * @throws {Error} A sample GitHub response cannot be decoded.
     * @example
     * swift test --filter testReleaseOrdering
     */
    func testReleaseOrdering() throws {
        let data = Data(#"{"tag_name":"v0.10.0","prerelease":false,"draft":false,"html_url":"https://example.org"}"#.utf8)
        let release = try JSONDecoder().decode(YoboRelease.self, from: data)
        XCTAssertEqual(release.page(after: "0.9.9")?.absoluteString, "https://github.com/aodjo/Yobo/releases/tag/v0.10.0")
        XCTAssertNil(release.page(after: "0.10"))
        XCTAssertNil(release.page(after: "1.0.0"))
        XCTAssertNil(YoboRelease(tag: "v2", draft: true, prerelease: false).page(after: "1.0"))
        XCTAssertNil(YoboRelease(tag: "v2", draft: false, prerelease: true).page(after: "1.0"))
        for tag in ["", "v", "v1..2", "v1.0-beta", "-2", "2/other", "1.0.1.2"] {
            XCTAssertNil(YoboRelease.components(tag))
        }
    }

    /**
     * Verifies persistence across launches and an explicit override of skipped releases.
     * @async
     * @returns {Void} Reports duplicate checks, missing panels or layout failures.
     * @throws {Error} The isolated defaults suite or popup is unavailable.
     * @example
     * swift test --filter testSkippedUpdateAndManualCheck
     */
    @MainActor func testSkippedUpdateAndManualCheck() async throws {
        _ = NSApplication.shared
        let suite = "Yobo.update.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let tag = "v0.2.0"
        var calls = 0
        let updates = AppUpdates(defaults: defaults, installed: "0.1.0") {
            calls += 1
            return YoboRelease(tag: tag, draft: false, prerelease: false)
        }
        defer {
            updates.stop()
            defaults.removePersistentDomain(forName: suite)
        }
        defaults.set(tag, forKey: "updates.skipped")
        let panels = { NSApp.windows.filter { $0.identifier?.rawValue == "yobo.update.\(tag)" && $0.isVisible } }
        await updates.check(manual: false)
        await updates.check(manual: false)
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(panels().isEmpty)
        await updates.check(manual: true)
        let window = try XCTUnwrap(panels().first)
        XCTAssertGreaterThan(window.frame.width, 280)
        XCTAssertGreaterThan(window.frame.height, 160)
        await updates.check(manual: true)
        XCTAssertEqual(panels().count, 1)
        XCTAssertEqual(calls, 3)
        updates.stop()
        defaults.removeObject(forKey: "updates.lastCheck")
        defaults.set("v0.1.5", forKey: "updates.skipped")
        await updates.check(manual: false)
        XCTAssertEqual(panels().count, 1)
    }

    /**
     * Distinguishes transient failures from repositories without a release.
     * @async
     * @returns {Void} Reports stale retry limits or misleading status text.
     * @throws {Error} Isolated preferences cannot be created.
     * @example
     * swift test --filter testEmptyReleaseAndRetry
     */
    @MainActor func testEmptyReleaseAndRetry() async throws {
        let suite = "Yobo.update.tests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var offline = true
        let updates = AppUpdates(defaults: defaults, installed: "0.1.0") {
            if offline { throw URLError(.notConnectedToInternet) }
            return nil
        }
        await updates.check(manual: false)
        XCTAssertNil(updates.status)
        XCTAssertNil(defaults.object(forKey: "updates.lastCheck"))
        offline = false
        await updates.check(manual: true)
        XCTAssertEqual(updates.status, "아직 공개된 버전이 없어요.")
        XCTAssertFalse(updates.checking)
    }
}
