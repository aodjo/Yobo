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
