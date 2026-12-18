import AppKit
import XCTest
@testable import Yobo

final class ContextualFlowTests: XCTestCase {
    /**
     * Verifies that an unused drag preview restores the last task and saved state.
     *
     * A file dragged to another app must not overwrite the next Command invocation,
     * lose a note, or permanently expand a previously collapsed island.
     *
     * @returns {Void} No value; XCTest reports lost task state or persistent previews.
     * @example
     * swift test --filter testUnusedDropPreviewRestoresLastTask
     */
    @MainActor func testUnusedDropPreviewRestoresLastTask() {
        let suite = "dev.aodjo.Yobo.drag-preview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.select(.notes)
        model.note = "이어 쓸 메모"
        model.onRevealForDrop = { [weak model] in model?.expanded = true }
        for wasExpanded in [false, true] {
            model.expanded = wasExpanded
            model.beginFileDragPreview()
            XCTAssertTrue(model.fileDragActive)
            XCTAssertTrue(model.expanded)
            XCTAssertEqual(model.selected, .dropfile)
            XCTAssertEqual(defaults.string(forKey: "selectedUtility"), "notes")
            XCTAssertTrue(model.items.isEmpty)
            model.endFileDragPreview()
            XCTAssertEqual(model.selected, .notes)
            XCTAssertEqual(model.expanded, wasExpanded)
            XCTAssertEqual(model.note, "이어 쓸 메모")
            XCTAssertFalse(model.fileDragActive)
        }
    }

    /**
     * Verifies actual file-provider handoff while leaving original data untouched.
     *
     * Dropping on Yobo keeps the tray open for an outbound drag, saves only a
     * reference, and tolerates a later duplicate native drag-end notification.
     *
     * @async
     * @returns {Void} No value; XCTest reports missing references or changed originals.
     * @throws {Error} The isolated fixture cannot be created or read.
     * @example
     * swift test --filter testAcceptedDropKeepsTrayAndOriginal
     */
    @MainActor func testAcceptedDropKeepsTrayAndOriginal() async throws {
        let suite = "dev.aodjo.Yobo.drag-handoff.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("yobo-handoff-\(UUID().uuidString).txt")
        let original = Data("Original fixture contents".utf8)
        try original.write(to: file)
        defer {
            model.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        model.select(.focus)
        model.onRevealForDrop = { [weak model] in model?.expanded = true }
        model.beginFileDragPreview()
        XCTAssertTrue(model.acceptDrop([NSItemProvider(object: file as NSURL)]))
        for _ in 0..<100 {
            if !model.items.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        model.endFileDragPreview()
        XCTAssertEqual(model.selected, .dropfile)
        XCTAssertTrue(model.expanded)
        XCTAssertFalse(model.fileDragActive)
        XCTAssertEqual(model.items.count, 1)
        XCTAssertEqual(model.items.first?.resolve().standardizedFileURL, file.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(defaults.string(forKey: "selectedUtility"), "dropfile")
    }
}
