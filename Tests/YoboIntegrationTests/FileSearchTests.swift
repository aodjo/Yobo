import XCTest
import AppKit
@testable import Yobo

final class FileSearchTests: XCTestCase {
    /**
     * Verifies the complete persisted-index, query, and native filesystem-event flow.
     *
     * Real files are created and renamed after indexing. Results must update without
     * a manual rebuild, and service restart must retain the selected search scope.
     *
     * @async
     * @returns {Void} No value; XCTest reports missing live results or stale renamed paths.
     * @throws {Error} Fixture setup or bounded asynchronous waits fail.
     * @example
     * swift test --filter testSearchServiceReceivesLiveFilesystemChanges
     */
    func testSearchServiceReceivesLiveFilesystemChanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = directory.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let database = directory.appendingPathComponent("index.sqlite3")
        let suite = "dev.aodjo.Yobo.search-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(try JSONEncoder().encode([FileReference(url: files)]), forKey: "searchRoots")
        let search = await MainActor.run { FileSearch(defaults: UserDefaults(suiteName: suite)!, databaseURL: database) }
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        await MainActor.run { search.start() }
        do {
            try await waitUntil("initial scan") { !search.indexing && search.indexedCount > 0 }
            let watching = await MainActor.run { search.watching }
            XCTAssertTrue(watching)
            let original = files.appendingPathComponent("yobo-live-before.txt")
            try Data("real file".utf8).write(to: original)
            await MainActor.run { search.text = "yobo-live" }
            try await waitUntil("file creation") { search.results.contains(where: { $0.name == original.lastPathComponent }) }
            let renamed = files.appendingPathComponent("yobo-live-after.txt")
            try FileManager.default.moveItem(at: original, to: renamed)
            try await waitUntil("file rename") {
                search.results.contains(where: { $0.name == renamed.lastPathComponent }) &&
                !search.results.contains(where: { $0.name == original.lastPathComponent })
            }
            try FileManager.default.removeItem(at: renamed)
            try await waitUntil("file deletion") { search.results.isEmpty && !search.searching }
            let restored = await MainActor.run { FileSearch(defaults: UserDefaults(suiteName: suite)!, databaseURL: database) }
            let roots = await MainActor.run { restored.roots.map(\.path) }
            XCTAssertEqual(roots, [files.standardizedFileURL.path])
            await MainActor.run { restored.shutdown(); search.shutdown() }
        } catch {
            let state = await MainActor.run { "count=\(search.indexedCount), indexing=\(search.indexing), watching=\(search.watching), error=\(search.error ?? "none"), names=\(search.results.map(\.name))" }
            XCTFail(state)
            await MainActor.run { search.shutdown() }
            throw error
        }
    }

    /**
     * Waits for a main-actor search state without blocking native filesystem callbacks.
     *
     * @async
     * @param {String} stage - The operation included in timeout diagnostics.
     * @param {Function} condition - The observed service condition that must become true.
     * @returns {Void} No value when the condition is satisfied.
     * @throws {NSError} The bounded wait expires before the condition becomes true.
     * @example
     * try await waitUntil("initial scan") { !search.indexing }
     */
    private func waitUntil(_ stage: String, _ condition: @escaping @MainActor () -> Bool) async throws {
        for _ in 0..<160 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw NSError(domain: "YoboSearchTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for \(stage)"])
    }
}
