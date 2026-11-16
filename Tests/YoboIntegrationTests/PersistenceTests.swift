import XCTest
import AppKit
@testable import Yobo

final class PersistenceTests: XCTestCase {
    /**
     * Verifies native top attachment and backplate coverage while panel sizes change.
     *
     * The panel remains offscreen and is never ordered in. This regression covers
     * the gap caused by hosting-view intrinsic sizing during animated reversals.
     *
     * @async
     * @returns {Void} No value; XCTest reports geometry that could expose an empty margin.
     * @throws {Error} The native backplate layer is unexpectedly unavailable.
     * @example
     * swift test --filter testNativeSurfaceStaysAttachedDuringResize
     */
    func testNativeSurfaceStaysAttachedDuringResize() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let suite = "dev.aodjo.Yobo.tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let model = YoboModel(defaults: defaults)
            let panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            let surface = IslandSurface(model: model)
            panel.contentView = surface
            defer {
                panel.close()
                model.shutdown()
                defaults.removePersistentDomain(forName: suite)
            }
            let top: CGFloat = 1200
            for size in [CGSize(width: 160, height: 35), CGSize(width: 230, height: 110), CGSize(width: 432, height: 280), CGSize(width: 380, height: 190), CGSize(width: 160, height: 35)] {
                panel.setFrame(NSRect(x: 200, y: top - size.height, width: size.width, height: size.height), display: false)
                surface.setFrameSize(size)
                surface.updateGeometry()
                surface.layoutSubtreeIfNeeded()
                let backplate = try XCTUnwrap(surface.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
                XCTAssertEqual(panel.frame.maxY, top, accuracy: 0.5)
                XCTAssertEqual(surface.bounds.size, size)
                XCTAssertEqual(backplate.frame.size, size)
                XCTAssertEqual(try XCTUnwrap(backplate.path).boundingBoxOfPath.minY, 0, accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(backplate.path).boundingBoxOfPath.maxY, size.height, accuracy: 0.001)
            }
        }
    }

    /**
     * Verifies real file references, duplicate handling, and restoration across model lifetimes.
     *
     * The test uses isolated preferences and a temporary directory. Removing an item
     * from Dropfile must preserve the original file and its exact contents.
     *
     * @async
     * @returns {Void} No value; XCTest reports any violated persistence guarantees.
     * @throws {Error} Creating or reading the temporary files fails.
     * @example
     * swift test --filter testDropfileAndNotePersistence
     */
    func testDropfileAndNotePersistence() async throws {
        try await MainActor.run {
            let suite = "dev.aodjo.Yobo.tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: directory)
            }
            let file = directory.appendingPathComponent("검증 파일.txt")
            let contents = Data("Yobo preserves original files.".utf8)
            try contents.write(to: file)
            let first = YoboModel(defaults: defaults)
            first.note = "재실행 후에도 남아 있는 메모"
            first.select(.notes)
            first.add([directory], pin: true)
            first.add([file, file])
            XCTAssertEqual(first.pinned.count, 1)
            XCTAssertEqual(first.shelf.count, 1)
            first.shutdown()

            let restored = YoboModel(defaults: defaults)
            defer { restored.shutdown() }
            XCTAssertEqual(restored.note, first.note)
            XCTAssertEqual(restored.selected, .notes)
            XCTAssertEqual(restored.pinned.count, 1)
            XCTAssertEqual(restored.shelf.count, 1)
            let item = try XCTUnwrap(restored.shelf.first)
            XCTAssertEqual(item.resolve().standardizedFileURL, file.standardizedFileURL)
            restored.remove(item, pin: false)
            XCTAssertTrue(restored.shelf.isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), contents)
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        }
    }

    /**
     * Verifies that deleted file URLs cannot create misleading Dropfile entries.
     *
     * @async
     * @returns {Void} No value; XCTest reports an unexpected accepted reference.
     * @example
     * swift test --filter testMissingFilesAreRejected
     */
    func testMissingFilesAreRejected() async {
        await MainActor.run {
            let suite = "dev.aodjo.Yobo.tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = YoboModel(defaults: defaults)
            defer { model.shutdown() }
            model.add([URL(fileURLWithPath: "/tmp/yobo-missing-\(UUID().uuidString)")])
            XCTAssertTrue(model.shelf.isEmpty)
            XCTAssertNotNil(model.toast)
        }
    }
}
