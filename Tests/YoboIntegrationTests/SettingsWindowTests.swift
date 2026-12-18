import AppKit
import XCTest
@testable import Yobo

final class SettingsWindowTests: XCTestCase {
    /**
     * Verifies that the packaged application no longer declares audio permissions.
     *
     * The build script copies this manifest into the app bundle. Removing both
     * usage declarations prevents the removed feature from returning unnoticed.
     *
     * @returns {Void} No value; XCTest reports retained microphone or speech declarations.
     * @throws {Error} The manifest cannot be read or decoded as a property list.
     * @example
     * swift test --filter testApplicationDoesNotDeclareAudioPermissions
     */
    func testApplicationDoesNotDeclareAudioPermissions() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertNil(manifest["NSMicrophoneUsageDescription"])
        XCTAssertNil(manifest["NSSpeechRecognitionUsageDescription"])
    }

    /**
     * Verifies that restoring a legacy frame cannot clip categorized settings.
     *
     * The real hosting view completes deferred layout before the saved frame is
     * restored again. This catches minimum-size constraints being cleared after
     * window construction, without substituting a fixed-size preview view.
     *
     * @async
     * @returns {Void} No value; XCTest reports an undersized window or content area.
     * @throws {Error} The native settings window or its content is unavailable.
     * @example
     * swift test --filter testLegacySettingsFrameRemainsConstrainedAfterLayout
     */
    func testLegacySettingsFrameRemainsConstrainedAfterLayout() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let suite = "dev.aodjo.Yobo.settings-tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let frameName = "Yobo.Settings.Tests.\(UUID().uuidString)"
            let frameKey = "NSWindow Frame \(frameName)"
            let legacyFrame = "584 549 560 230 0 0 1728 1084 "
            UserDefaults.standard.set(legacyFrame, forKey: frameKey)
            let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            let controller = SettingsWindowController(model: model, frameAutosaveName: frameName)
            let window = try XCTUnwrap(controller.window)
            let content = try XCTUnwrap(window.contentView)
            defer {
                window.setFrameAutosaveName("")
                window.close()
                model.shutdown()
                defaults.removePersistentDomain(forName: suite)
                UserDefaults.standard.removeObject(forKey: frameKey)
            }
            content.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            XCTAssertGreaterThanOrEqual(window.contentMinSize.width, 760)
            XCTAssertGreaterThanOrEqual(window.contentMinSize.height, 500)

            for _ in 0..<2 {
                UserDefaults.standard.set(legacyFrame, forKey: frameKey)
                XCTAssertTrue(window.setFrameUsingName(frameName, force: true))
                content.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                XCTAssertGreaterThanOrEqual(window.frame.width, 760)
                XCTAssertGreaterThanOrEqual(window.contentLayoutRect.height, 500)
                XCTAssertEqual(content.bounds.width, window.frame.width, accuracy: 0.01)
                XCTAssertGreaterThanOrEqual(content.bounds.height, 500)
                window.close()
            }
        }
    }
}
