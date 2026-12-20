import AppKit
import XCTest
@testable import Yobo

final class PermissionAppTests: XCTestCase {
    /**
     * Verifies that app drops only register identifiers and never overwrite decisions.
     *
     * Repeated URLs, invalid files and a non-file URL exercise the same path as
     * mixed Finder drops without starting any application.
     *
     * @returns {Void} XCTest reports failed registration or changed policies.
     * @throws {Error} The system Finder bundle is unavailable.
     * @example
     * swift test --filter testPermissionAppDrop
     */
    @MainActor func testPermissionAppDrop() throws {
        let name = "Yobo.appDrop.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: name) }
        let finder = try XCTUnwrap(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder"))
        let invalid = [URL(fileURLWithPath: "/Applications"), URL(string: "https://example.com/Finder.app")!]
        XCTAssertNil(model.registerApps(invalid))
        XCTAssertTrue(model.managedApps.isEmpty)
        let id = try XCTUnwrap(model.registerApps(invalid + [finder, finder]))
        XCTAssertEqual(id, "com.apple.finder")
        for access in MacAccess.allCases {
            XCTAssertEqual(model.policy(.mac(id, access), for: "Codex"), .ask)
        }
        model.setPolicy(.deny, for: .mac(id, .control), provider: "Codex")
        XCTAssertEqual(model.registerApps([finder]), id)
        XCTAssertEqual(model.policy(.mac(id, .control), for: "Codex"), .deny)
        XCTAssertEqual(defaults.stringArray(forKey: "managedApps"), [id])
    }

    /**
     * Checks that the app grid prioritizes running apps and includes system utilities.
     *
     * @returns {Void} XCTest reports missing or duplicate applications.
     * @example
     * swift test --filter testPermissionAppCatalog
     */
    func testPermissionAppCatalog() {
        let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
        let apps = PermissionApp.catalog(running: [finder, finder])
        XCTAssertEqual(apps.first?.id, "com.apple.finder")
        XCTAssertTrue(apps.contains { $0.id == "com.apple.TextEdit" })
        XCTAssertEqual(Set(apps.map(\.id)).count, apps.count)
        XCTAssertFalse(apps.contains { $0.id == "dev.aodjo.Yobo" })
    }
}
