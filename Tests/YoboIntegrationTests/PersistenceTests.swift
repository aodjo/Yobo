import XCTest
import AppKit
import SwiftUI
import YoboCore
@testable import Yobo

final class PersistenceTests: XCTestCase {
    /**
     * Verifies that the minimal compact surface is blank and remains clickable.
     *
     * Both physical-notch and external-display configurations must omit decorative
     * content while preserving a click target. A running timer temporarily reserves
     * its readout width, then releases that space when paused.
     *
     * @async
     * @returns {Void} No value; XCTest reports retained decorations or broken interaction.
     * @throws {Error} The production surface cannot be rendered offscreen.
     * @example
     * swift test --filter testMinimalCompactSurfaceRemainsClickable
     */
    func testMinimalCompactSurfaceRemainsClickable() async throws {
        try await MainActor.run {
            _ = NSApplication.shared
            let suite = "dev.aodjo.Yobo.tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
            for (notch, size) in [(CGFloat(0), YoboModel.minimalCompactSize), (CGFloat(185), CGSize(width: 185, height: 32))] {
                model.notchWidth = notch
                model.compactSize = size
                XCTAssertEqual(model.compactPresentationSize, size)
                let window = IslandPanel(contentRect: NSRect(x: 200, y: 200, width: size.width, height: size.height),
                                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let hosting = NSHostingView(rootView: IslandView(model: model).background(Palette.background))
                hosting.sizingOptions = []
                window.contentView = hosting
                hosting.frame = CGRect(origin: .zero, size: size)
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                hosting.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
                hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                var decorativePixels = 0
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                           color.alphaComponent > 0.1 && max(color.redComponent, color.greenComponent, color.blueComponent) > 0.15 {
                            decorativePixels += 1
                        }
                    }
                }
                XCTAssertEqual(decorativePixels, 0)
                let canvas = IslandCanvas(model: model)
                window.contentView = canvas
                canvas.setIslandSize(size)
                let point = canvas.surface.convert(CGPoint(x: size.width / 2, y: size.height / 2), to: nil)
                XCTAssertTrue(canvas.containsIsland(at: window.convertPoint(toScreen: point)))
                var resizes = 0
                model.onResize = { resizes += 1 }
                model.toggleFocus()
                XCTAssertGreaterThan(model.compactPresentationSize.width, size.width)
                XCTAssertEqual(resizes, 1)
                model.toggleFocus()
                XCTAssertEqual(model.compactPresentationSize, size)
                XCTAssertEqual(resizes, 2)
                model.onResize = nil
                window.close()
            }
        }
    }

    /**
     * Verifies that transparent side gutters cannot expose underlying menu-bar content.
     *
     * @returns {Void} No value; XCTest reports an unfilled side edge.
     * @example
     * swift test --filter testIslandHasNoTransparentSideGutters
     */
    func testIslandHasNoTransparentSideGutters() {
        for size in [CGSize(width: 160, height: 34), CGSize(width: 317, height: 35), CGSize(width: 600, height: 232)] {
            let path = IslandShape().path(in: CGRect(origin: .zero, size: size))
            XCTAssertTrue(path.contains(CGPoint(x: 0.5, y: size.height / 2)))
            XCTAssertTrue(path.contains(CGPoint(x: size.width - 0.5, y: size.height / 2)))
        }
    }

    /**
     * Verifies native top attachment while a spring opens and reverses inside a fixed window.
     *
     * The panel remains offscreen. Every simulated animation frame must retain the
     * exact window bounds and place the painted top row at the display attachment.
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
            let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            let panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            let canvas = IslandCanvas(model: model)
            panel.contentView = canvas
            defer {
                panel.close()
                model.shutdown()
                defaults.removePersistentDomain(forName: suite)
            }
            let top: CGFloat = 1200
            model.selected = .dropfile
            let canvasHeight = model.expandedSize.height + YoboModel.navigationRevealHeight + 24
            let fixedFrame = NSRect(x: 200, y: top - canvasHeight, width: model.expandedSize.width + 24, height: canvasHeight)
            panel.setFrame(fixedFrame, display: false)
            var width = Spring(317)
            var height = Spring(35)
            for frame in 0..<200 {
                if frame == 0 {
                    model.navigationRevealed = true
                    width.target = model.expandedSize.width
                    height.target = model.expandedSize.height
                }
                if frame == 15 { width.target = 317; height.target = 35 }
                width.step(dt: 1 / 120)
                height.step(dt: 1 / 120)
                canvas.setIslandSize(CGSize(width: width.value, height: height.value))
                let surface = canvas.surface
                let backplate = try XCTUnwrap(surface.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
                XCTAssertTrue(backplate.animationKeys()?.isEmpty ?? true)
                XCTAssertEqual(panel.frame, fixedFrame)
                let topInWindow = surface.convert(CGPoint(x: surface.bounds.midX, y: 0), to: nil)
                XCTAssertEqual(panel.convertPoint(toScreen: topInWindow).y, top, accuracy: 0.001)
                XCTAssertEqual(surface.frame.minY, 0)
                XCTAssertEqual(backplate.frame.size, surface.bounds.size)
                XCTAssertEqual(try XCTUnwrap(backplate.path).boundingBoxOfPath.minY, 0, accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(backplate.path).boundingBoxOfPath.maxY, surface.bounds.height, accuracy: 0.001)
            }
            XCTAssertEqual(canvas.surface.bounds.height, 35)
            XCTAssertEqual(canvas.surface.bounds.width, 317)
            let inside = panel.convertPoint(toScreen: canvas.surface.convert(CGPoint(x: 30, y: 10), to: nil))
            let margin = panel.convertPoint(toScreen: canvas.convert(CGPoint(x: canvas.bounds.midX, y: 100), to: nil))
            XCTAssertTrue(canvas.containsIsland(at: inside))
            XCTAssertFalse(canvas.containsIsland(at: margin), "Transparent canvas must not capture input from the app underneath.")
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
            let first = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            first.note = "재실행 후에도 남아 있는 메모"
            first.select(.notes)
            first.add([directory])
            first.add([file, file])
            XCTAssertEqual(first.items.count, 2)
            first.shutdown()

            let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            defer { restored.shutdown() }
            XCTAssertEqual(restored.note, first.note)
            XCTAssertEqual(restored.selected, .notes)
            XCTAssertEqual(restored.items.count, 2)
            let item = try XCTUnwrap(restored.items.last)
            XCTAssertEqual(item.resolve().standardizedFileURL, file.standardizedFileURL)
            restored.remove(item)
            XCTAssertEqual(restored.items.count, 1)
            restored.remove(try XCTUnwrap(restored.items.first))
            XCTAssertTrue(restored.items.isEmpty)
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
            let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            defer { model.shutdown() }
            model.add([URL(fileURLWithPath: "/tmp/yobo-missing-\(UUID().uuidString)")])
            XCTAssertTrue(model.items.isEmpty)
            XCTAssertNotNil(model.toast)
        }
    }

    /**
     * Verifies lossless migration from separate folder and file collections.
     *
     * Duplicate locations must merge while retaining their original references.
     * Persisting an empty collection must prevent legacy entries from reappearing.
     *
     * @async
     * @returns {Void} No value; XCTest reports migration or resurrection failures.
     * @throws {Error} Temporary files, bookmarks, or encoded legacy data cannot be created.
     * @example
     * swift test --filter testLegacyDropfileMigration
     */
    func testLegacyDropfileMigration() async throws {
        try await MainActor.run {
            let suite = "dev.aodjo.Yobo.tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: directory)
            }
            let file = directory.appendingPathComponent("기존 파일.txt")
            let contents = Data("Existing contents".utf8)
            try contents.write(to: file)
            let folderReference = try FileReference(url: directory)
            let duplicateFolder = try FileReference(url: directory)
            let fileReference = try FileReference(url: file)
            defaults.set(try JSONEncoder().encode([folderReference]), forKey: "pinnedFolders")
            defaults.set(try JSONEncoder().encode([duplicateFolder, fileReference]), forKey: "shelfFiles")

            let migrated = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            XCTAssertEqual(migrated.items.map(\.id), [folderReference.id, fileReference.id])
            XCTAssertNotNil(defaults.data(forKey: "dropfileItems"))
            migrated.shutdown()

            let restored = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            XCTAssertEqual(restored.items.map(\.id), [folderReference.id, fileReference.id])
            for item in restored.items { restored.remove(item) }
            restored.shutdown()

            let cleared = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
            defer { cleared.shutdown() }
            XCTAssertTrue(cleared.items.isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), contents)
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        }
    }
}
