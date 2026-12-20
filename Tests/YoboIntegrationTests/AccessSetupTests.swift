import AppKit
import XCTest
@testable import Yobo

final class AccessSetupTests: XCTestCase {
    /**
     * Checks the native drag payload without changing the clipboard or granting access.
     *
     * @returns {Void} XCTest reports an incorrect file type or lost bundle path.
     * @throws {Error} No file writer was provided for a valid app URL.
     * @example
     * swift test --filter testApplicationDrag
     */
    @MainActor func testApplicationDrag() throws {
        let url = URL(fileURLWithPath: "/Applications/My Apps/Yobo.app", isDirectory: true)
        let writer = try XCTUnwrap(BundleDragView.writer(for: url))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(pasteboard.writeObjects([writer]))
        XCTAssertEqual(pasteboard.string(forType: .fileURL), url.absoluteString)
        XCTAssertNil(BundleDragView.writer(for: url.appendingPathComponent("Contents/MacOS/Yobo")))
        XCTAssertNil(BundleDragView.writer(for: URL(string: "https://example.org/Yobo.app")!))
        XCTAssertTrue(BundleDragView().acceptsFirstMouse(for: nil))
    }
}

extension AccessSetupTests {
    /**
     * Verifies bottom attachment, edge clamping and negative display coordinates.
     *
     * @returns {Void} XCTest reports detached or offscreen placement.
     * @example
     * swift test --filter testGuideFollowsSettings
     */
    @MainActor func testGuideFollowsSettings() {
        let visible = CGRect(x: -1600, y: 80, width: 1600, height: 1000)
        var window = CGRect(x: -1300, y: 240, width: 740, height: 800)
        let guide = CGRect(origin: AccessStrip.origin(window: window, visible: visible), size: AccessStrip.size)
        XCTAssertEqual(guide.maxY, window.minY - 6)
        XCTAssertEqual(guide.midX, window.midX)
        window.origin.x += 90
        XCTAssertEqual(AccessStrip.origin(window: window, visible: visible).x, guide.minX + 90)
        window.origin.y = visible.minY
        let inset = CGRect(origin: AccessStrip.origin(window: window, visible: visible), size: AccessStrip.size)
        XCTAssertEqual(inset.minY, window.minY + 6)
        XCTAssertTrue(window.contains(inset))
        window.origin.x = -1900
        XCTAssertEqual(AccessStrip.origin(window: window, visible: visible).x, visible.minX)
    }
}

extension AccessSetupTests {
    /**
     * Ensures the floating guide follows only the original window and pane.
     *
     * @returns {Void} XCTest reports a stale title, wrong window or lost return.
     * @example
     * swift test --filter testGuideTarget
     */
    func testGuideTarget() {
        var session = AccessSession()
        let now = session.started
        XCTAssertEqual(session.update(id: 1, title: "개인정보 보호 및 보안", now: now), .wait)
        XCTAssertEqual(session.update(id: 1, title: nil, now: now + 1), .wait)
        XCTAssertEqual(session.update(id: 2, title: "기기 제어 및 데이터 접근", now: now + 2), .show)
        var changed = session
        XCTAssertEqual(changed.update(id: 3, title: "기기 제어 및 데이터 접근", now: now + 3), .end)
        for title in [nil, " ", "개인정보 보호 및 보안", "카메라", "일반"] {
            var copy = session
            XCTAssertEqual(copy.update(id: 2, title: title, now: now + 3), .end)
        }
    }

    /**
     * Checks that initial setup can proceed once without permission to read titles.
     *
     * @returns {Void} XCTest reports premature display, stale tracking or an unbounded session.
     * @example
     * swift test --filter testRedactedSetup
     */
    func testRedactedSetup() {
        var session = AccessSession()
        let now = session.started
        XCTAssertEqual(session.update(id: 5, title: nil, now: now), .wait)
        XCTAssertEqual(session.update(id: 5, title: "", now: now + 1), .show)
        var changed = session
        XCTAssertEqual(changed.update(id: 5, title: "카메라", now: now + 2), .end)
        XCTAssertEqual(session.update(id: 5, title: nil, now: now + 30), .end)
        var stale = AccessSession()
        XCTAssertEqual(stale.update(id: 1, title: nil, now: now + 6), .end)
    }
}
