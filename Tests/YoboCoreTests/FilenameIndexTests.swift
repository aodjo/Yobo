import XCTest
@testable import YoboCore

final class FilenameIndexTests: XCTestCase {
    /**
     * Verifies Korean names, literal SQL characters, filters, and exact-match ranking.
     *
     * @async
     * @returns {Void} No value; XCTest reports incorrect real-filesystem matches.
     * @throws {Error} Filesystem setup or index operations fail.
     * @example
     * swift test --filter testUnicodeLiteralSearchAndKinds
     */
    func testUnicodeLiteralSearchAndKinds() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = root.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: files.appendingPathComponent("보고서 폴더"), withIntermediateDirectories: true)
        for name in ["보고서 Final.PDF", "a_b.txt", "100%.txt", "O'Reilly.txt", "quote\"name.txt", "Report", "Report-old", "MonthlyReport"] {
            try Data().write(to: files.appendingPathComponent(name))
        }
        let index = try FilenameIndex(databaseURL: root.appendingPathComponent("index.sqlite3"))
        _ = try await index.rebuild(roots: [files], excluded: []) { _ in }
        let korean = try await index.search("보고서 pdf", kind: .files)
        XCTAssertEqual(korean.entries.map(\.name), ["보고서 Final.PDF"])
        let folders = try await index.search("보고서", kind: .folders)
        XCTAssertEqual(folders.entries.map(\.name), ["보고서 폴더"])
        for literal in ["a_b", "100%", "O'Reilly", "quote\"name"] {
            let page = try await index.search(literal)
            XCTAssertEqual(page.total, 1, literal)
        }
        let ranked = try await index.search("REPORT", kind: .files)
        XCTAssertEqual(ranked.entries.map(\.name), ["Report", "Report-old", "MonthlyReport"])
        let short = try await index.search("보")
        XCTAssertEqual(short.total, 2)
        let empty = try await index.search("  ")
        XCTAssertTrue(empty.entries.isEmpty)
    }

    /**
     * Verifies persistent data, excluded directories, result limits, and scope changes.
     *
     * @async
     * @returns {Void} No value; XCTest reports stale or incorrectly counted entries.
     * @throws {Error} Fixture creation or SQLite operations fail.
     * @example
     * swift test --filter testPersistenceLimitsAndExcludedScopes
     */
    func testPersistenceLimitsAndExcludedScopes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = root.appendingPathComponent("files")
        let excluded = files.appendingPathComponent("excluded")
        try FileManager.default.createDirectory(at: excluded, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for number in 0..<300 { try Data().write(to: files.appendingPathComponent("sample-\(number).txt")) }
        try Data().write(to: excluded.appendingPathComponent("sample-secret.txt"))
        let database = root.appendingPathComponent("index.sqlite3")
        let index = try FilenameIndex(databaseURL: database)
        let summary = try await index.rebuild(roots: [files], excluded: [excluded]) { _ in }
        XCTAssertEqual(summary.count, 301)
        let page = try await index.search("sample", limit: 5)
        XCTAssertEqual(page.total, 300)
        XCTAssertEqual(page.entries.count, 5)
        let reopened = try FilenameIndex(databaseURL: database)
        let restored = try await reopened.search("sample-12.txt")
        XCTAssertEqual(restored.total, 1)
        let newScope = root.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: newScope, withIntermediateDirectories: true)
        _ = try await index.rebuild(roots: [newScope], excluded: []) { _ in }
        let removed = try await index.search("sample")
        XCTAssertEqual(removed.total, 0)
    }

    /**
     * Verifies creation, file renaming, moved directories, and safe subtree deletion.
     *
     * @async
     * @returns {Void} No value; XCTest reports stale paths or incorrectly deleted siblings.
     * @throws {Error} Filesystem changes or incremental index operations fail.
     * @example
     * swift test --filter testIncrementalChangesAndDirectoryMoves
     */
    func testIncrementalChangesAndDirectoryMoves() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = root.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let index = try FilenameIndex(databaseURL: root.appendingPathComponent("index.sqlite3"))
        _ = try await index.rebuild(roots: [files], excluded: []) { _ in }
        let original = files.appendingPathComponent("before.txt")
        try Data().write(to: original)
        try await index.refresh([IndexChange(url: original, recursive: false)], excluded: [])
        let created = try await index.search("before")
        XCTAssertEqual(created.total, 1)
        let renamed = files.appendingPathComponent("after.txt")
        try FileManager.default.moveItem(at: original, to: renamed)
        try await index.refresh([IndexChange(url: original, recursive: false), IndexChange(url: renamed, recursive: false)], excluded: [])
        let old = try await index.search("before")
        let new = try await index.search("after")
        XCTAssertEqual(old.total, 0)
        XCTAssertEqual(new.total, 1)
        let folder = files.appendingPathComponent("folder")
        let sibling = files.appendingPathComponent("folder2")
        for url in [folder, sibling] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data().write(to: url.appendingPathComponent("nested.txt"))
        }
        try await index.refresh([IndexChange(url: folder, recursive: true), IndexChange(url: sibling, recursive: true)], excluded: [])
        try FileManager.default.removeItem(at: folder)
        try await index.refresh([IndexChange(url: folder, recursive: true)], excluded: [])
        let surviving = try await index.search("nested")
        XCTAssertEqual(surviving.entries.map(\.url), [sibling.appendingPathComponent("nested.txt")])
        let moved = files.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: sibling, to: moved)
        try await index.refresh([IndexChange(url: sibling, recursive: true), IndexChange(url: moved, recursive: true)], excluded: [])
        let movedResult = try await index.search("nested")
        XCTAssertEqual(movedResult.entries.map(\.url), [moved.appendingPathComponent("nested.txt")])
    }
}
