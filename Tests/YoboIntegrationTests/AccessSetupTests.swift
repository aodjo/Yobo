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
        var target = AccessTarget()
        for title in [nil, "", "개인정보 보호 및 보안", "카메라", "손쉬운 사용", "Accessibility"] {
            XCTAssertFalse(target.matches(id: 1, title: title))
            XCTAssertNil(target.windowID)
        }
        XCTAssertTrue(target.matches(id: 2, title: "기기 제어 및 데이터 접근"))
        XCTAssertFalse(target.matches(id: 1, title: "기기 제어 및 데이터 접근"))
        for title in [nil, " ", "개인정보 보호 및 보안", "카메라", "일반"] {
            XCTAssertFalse(target.matches(id: 2, title: title))
        }
        XCTAssertTrue(target.matches(id: 2, title: "기기 제어 및 데이터 접근"))
        var english = AccessTarget()
        XCTAssertTrue(english.matches(id: 3, title: "Device Control & Data Access"))
    }
}
