import Foundation
import CSQLite

public enum SearchKind: String, CaseIterable, Sendable {
    case all, files, folders
}

public struct IndexedEntry: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let isDirectory: Bool
    public var name: String { url.lastPathComponent }
}

public struct IndexProgress: Sendable {
    public let count: Int
    public let skipped: Int
}

public struct FileSearchPage: Sendable {
    public let entries: [IndexedEntry]
    public let total: Int
}

public struct IndexChange: Sendable {
    public let url: URL
    public let recursive: Bool

    /**
     * Describes a filesystem change without reading file contents.
     *
     * @param {URL} url - The changed file or directory location.
     * @param {Bool} recursive - Whether a created or moved directory needs enumeration.
     * @example
     * let change = IndexChange(url: folder, recursive: true)
     */
    public init(url: URL, recursive: Bool) { self.url = url; self.recursive = recursive }
}

public struct FileIndexError: Error, LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

private struct IndexBatch: Sendable {
    let entries: [IndexedEntry]
    let skipped: Int
    let finished: Bool
}

private final class IndexWalker: @unchecked Sendable {
    private let roots: [URL]
    private let excluded: [URL]
    private var rootIndex = 0
    private var enumerator: FileManager.DirectoryEnumerator?
    private var skipped = 0

    /**
     * Creates a scanner consumed serially by detached I/O tasks.
     *
     * No two batches run concurrently. The unchecked Sendable boundary transfers
     * its enumerator between sequential tasks without involving the SQLite actor.
     *
     * @param {URL[]} roots - The directories to enumerate.
     * @param {URL[]} excluded - Directory trees to skip before descending.
     * @example
     * let walker = IndexWalker(roots: [home], excluded: [library])
     */
    init(roots: [URL], excluded: [URL]) { self.roots = roots; self.excluded = excluded }

    /**
     * Reads one bounded batch away from the database actor and UI thread.
     *
     * A slow filesystem or pending macOS permission can block this batch without
     * blocking indexed queries. The caller checks cancellation between batches.
     *
     * @returns {IndexBatch} Up to 512 references and cumulative access failure counts.
     * @example
     * let batch = await Task.detached { walker.nextBatch() }.value
     */
    func nextBatch() -> IndexBatch {
        var entries: [IndexedEntry] = []
        while entries.count < 512 {
            if enumerator == nil {
                guard rootIndex < roots.count else { return IndexBatch(entries: entries, skipped: skipped, finished: true) }
                let root = roots[rootIndex]
                rootIndex += 1
                if FilenameIndex.isExcluded(root, excluded: excluded) { continue }
                if let entry = FilenameIndex.entry(root) { entries.append(entry) }
                enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants], errorHandler: { [weak self] _, _ in
                    self?.skipped += 1
                    return true
                })
                if enumerator == nil { skipped += 1; continue }
            }
            if entries.count >= 512 { break }
            guard let url = enumerator?.nextObject() as? URL else { enumerator = nil; continue }
            if FilenameIndex.isExcluded(url, excluded: excluded) { enumerator?.skipDescendants(); continue }
            if let entry = FilenameIndex.entry(url) { entries.append(entry) }
        }
        return IndexBatch(entries: entries, skipped: skipped, finished: false)
    }
}

public actor FilenameIndex {
    private var database: OpaquePointer?
    private var activeRoots: [URL]?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self) /** SQLite must copy bound UTF-8 strings before Swift releases their storage. */

    /**
     * Opens a persistent, local filename index using SQLite FTS5 trigram search.
     *
     * WAL permits durable short batches. Only paths, normalized names, and item kinds
     * are stored; contents and Spotlight metadata are never copied into this database.
     *
     * @param {URL} databaseURL - The database file location, including its filename.
     * @throws {FileIndexError} SQLite cannot open the index or initialize its schema.
     * @example
     * let index = try FilenameIndex(databaseURL: cache.appendingPathComponent("files.sqlite3"))
     */
    public init(databaseURL: URL) throws {
        try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(databaseURL.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open index"
            sqlite3_close(database)
            throw FileIndexError(message: message)
        }
        let schema = """
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        PRAGMA busy_timeout=3000;
        CREATE TABLE IF NOT EXISTS entries (
            id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL, folded TEXT NOT NULL, directory INTEGER NOT NULL,
            generation TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS entries_name ON entries(folded);
        CREATE VIRTUAL TABLE IF NOT EXISTS names USING fts5(folded, content='entries', content_rowid='id', tokenize='trigram');
        CREATE TRIGGER IF NOT EXISTS entries_insert AFTER INSERT ON entries BEGIN
            INSERT INTO names(rowid, folded) VALUES (new.id, new.folded);
        END;
        CREATE TRIGGER IF NOT EXISTS entries_delete AFTER DELETE ON entries BEGIN
            INSERT INTO names(names, rowid, folded) VALUES ('delete', old.id, old.folded);
        END;
        CREATE TRIGGER IF NOT EXISTS entries_update AFTER UPDATE ON entries BEGIN
            INSERT INTO names(names, rowid, folded) VALUES ('delete', old.id, old.folded);
            INSERT INTO names(rowid, folded) VALUES (new.id, new.folded);
        END;
        """
        if sqlite3_exec(database, schema, nil, nil, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(database))
            sqlite3_close(database)
            throw FileIndexError(message: message)
        }
    }

    /**
     * Closes the database after all actor-owned operations release the index.
     *
     * @example
     * index = nil
     */
    deinit { sqlite3_close(database) }

    /**
     * Counts all durable file and folder references currently searchable.
     *
     * @returns {Int} The total indexed item count, including partial scan results.
     * @throws {FileIndexError} The count query fails.
     * @example
     * let count = try await index.count()
     */
    public func count() throws -> Int { try scalar("SELECT count(*) FROM entries", []) }

    /**
     * Scans roots in cancellable batches while allowing searches between batches.
     *
     * Old results remain usable until the scan completes. Completion removes stale
     * paths; cancellation retains the previous and newly committed entries. Package
     * contents are skipped, while package roots, hidden names, and symlinks are indexed.
     *
     * @async
     * @param {URL[]} roots - Directories the user has authorized for search.
     * @param {URL[]} excluded - Directory trees excluded from this scan.
     * @param {Function} progress - Receives real committed scan counts and access failures.
     * @returns {IndexProgress} The completed scan's item and failure counts.
     * @throws {Error} Cancellation, filesystem, or database failures prevent completion.
     * @example
     * let summary = try await index.rebuild(roots: [home], excluded: []) { print($0.count) }
     */
    public func rebuild(roots: [URL], excluded: [URL], progress: @Sendable (IndexProgress) -> Void) async throws -> IndexProgress {
        activeRoots = roots.map(\.standardizedFileURL)
        let generation = UUID().uuidString
        var count = 0
        let walker = IndexWalker(roots: roots, excluded: excluded)
        var skipped = 0
        while true {
            try Task.checkCancellation()
            let batch = await Task.detached(priority: .utility) { walker.nextBatch() }.value
            try Task.checkCancellation()
            try store(batch.entries, generation: generation)
            count += batch.entries.count
            skipped = batch.skipped
            progress(IndexProgress(count: count, skipped: skipped))
            if batch.finished { break }
        }
        try execute("DELETE FROM entries WHERE generation <> ?", [generation])
        let summary = IndexProgress(count: try self.count(), skipped: skipped)
        progress(summary)
        return summary
    }

    /**
     * Applies changed paths, including subtree removal and directory moves.
     *
     * Only created or moved directories are recursively scanned. Existing directory
     * metadata changes update one row, avoiding a full scan for ordinary file writes.
     *
     * @async
     * @param {IndexChange[]} changes - Coalesced filesystem events.
     * @param {URL[]} excluded - Directory trees that must remain absent from the index.
     * @returns {Void} No value.
     * @throws {Error} The update is cancelled or SQLite rejects a mutation.
     * @example
     * try await index.refresh([IndexChange(url: file, recursive: false)], excluded: [])
     */
    public func refresh(_ changes: [IndexChange], excluded: [URL]) async throws {
        for change in changes {
            try Task.checkCancellation()
            let resolved = await Task.detached(priority: .utility) {
                let url = Self.canonicalChangeURL(change.url)
                return (url, Self.entry(url))
            }.value
            try Task.checkCancellation()
            let (url, entry) = resolved
            guard !Self.isExcluded(url, excluded: excluded) else { continue }
            guard let entry else {
                try execute("DELETE FROM entries WHERE path = ? OR (path >= ? AND path < ?)", [url.path, url.path + "/", url.path + "0"])
                continue
            }
            if entry.isDirectory && change.recursive {
                let walker = IndexWalker(roots: [url], excluded: excluded)
                while true {
                    let batch = await Task.detached(priority: .utility) { walker.nextBatch() }.value
                    try Task.checkCancellation()
                    try store(batch.entries, generation: "live")
                    if batch.finished { break }
                }
            } else {
                try store([entry], generation: "live")
            }
        }
    }

    /**
     * Searches filename substrings with literal, case-insensitive multiword matching.
     *
     * Three-character terms use the trigram index; shorter terms use a bounded SQL
     * result query. SQL parameters preserve quotes, percent signs, and underscores
     * as filename characters. Exact and prefix matches rank before other substrings.
     *
     * @param {String} text - Space-separated filename terms, including Korean text.
     * @param {SearchKind} [kind=.all] - All entries, only files, or only folders.
     * @param {Int} [limit=200] - The maximum number of returned entries.
     * @returns {FileSearchPage} Ranked entries and the full matching count.
     * @throws {FileIndexError} SQLite cannot execute the search.
     * @example
     * let page = try await index.search("보고서 pdf", kind: .files)
     */
    public func search(_ text: String, kind: SearchKind = .all, limit: Int = 200) throws -> FileSearchPage {
        let folded = Self.fold(String(text.prefix(256))).trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = Array(folded.split(whereSeparator: \.isWhitespace).prefix(12)).map(String.init)
        guard !terms.isEmpty else { return FileSearchPage(entries: [], total: 0) }
        var clauses: [String] = []
        var bindings: [String] = []
        for term in terms {
            if term.count >= 3 {
                clauses.append("id IN (SELECT rowid FROM names WHERE names MATCH ?)")
                bindings.append("\"" + term.replacingOccurrences(of: "\"", with: "\"\"") + "\"")
            }
            clauses.append("folded LIKE ? ESCAPE '\\'")
            bindings.append("%" + term.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_") + "%")
        }
        if kind != .all { clauses.append("directory = \(kind == .folders ? 1 : 0)") }
        if let activeRoots, !activeRoots.isEmpty, !activeRoots.contains(where: { $0.path == "/" }) {
            clauses.append("(" + activeRoots.map { _ in "(path = ? OR (path >= ? AND path < ?))" }.joined(separator: " OR ") + ")")
            for root in activeRoots { bindings += [root.path, root.path + "/", root.path + "0"] }
        }
        let filter = clauses.joined(separator: " AND ")
        let total = try scalar("SELECT count(*) FROM entries WHERE " + filter, bindings)
        let statement = try prepare("SELECT path, directory FROM entries WHERE " + filter + " ORDER BY CASE WHEN folded = ? THEN 0 WHEN substr(folded, 1, length(?)) = ? THEN 1 ELSE 2 END, length(name), folded, path LIMIT \(max(1, min(limit, 1000)))", bindings + [folded, folded, folded])
        defer { sqlite3_finalize(statement) }
        var entries: [IndexedEntry] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            if let path = sqlite3_column_text(statement, 0) {
                entries.append(IndexedEntry(url: URL(fileURLWithPath: String(cString: path)), isDirectory: sqlite3_column_int(statement, 1) == 1))
            }
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE else { throw failure() }
        return FileSearchPage(entries: entries, total: total)
    }

    /**
     * Normalizes filename text consistently for Unicode and case-insensitive search.
     *
     * @param {String} text - The original filename or query.
     * @returns {String} Canonically composed, case- and width-folded text.
     * @example
     * let key = FilenameIndex.fold("REPORT.PDF")
     */
    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")).precomposedStringWithCanonicalMapping
    }

    /**
     * Tests a path against explicitly excluded directory trees.
     *
     * @param {URL} url - The candidate path.
     * @param {URL[]} excluded - Excluded roots.
     * @returns {Bool} True for an excluded root or its descendants.
     * @example
     * let skip = FilenameIndex.isExcluded(file, excluded: [cache])
     */
    public static func isExcluded(_ url: URL, excluded: [URL]) -> Bool {
        let path = url.standardizedFileURL.path
        return excluded.contains {
            let root = $0.standardizedFileURL.path
            return path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
        }
    }

    /**
     * Reads only the item kind needed to create a filename reference.
     *
     * @param {URL} url - An existing file, symlink, package, or directory.
     * @returns {IndexedEntry?} Its reference, or nil when missing or inaccessible.
     * @example
     * let item = FilenameIndex.entry(file)
     */
    fileprivate static func entry(_ url: URL) -> IndexedEntry? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey]) else { return nil }
        return IndexedEntry(url: url.standardizedFileURL, isDirectory: values.isDirectory == true)
    }

    /**
     * Normalizes changed paths even after their file or parent directory is deleted.
     *
     * Foundation can return different standardized paths for existing and missing
     * items under macOS aliases such as /private/var. Resolving the nearest existing
     * ancestor preserves the database key used before deletion or renaming.
     *
     * @param {URL} url - An event path that may no longer exist.
     * @returns {URL} A stable path matching the initial enumeration's namespace.
     * @example
     * let deleted = FilenameIndex.canonicalChangeURL(eventURL)
     */
    private static func canonicalChangeURL(_ url: URL) -> URL {
        var ancestor = url
        var components: [String] = []
        while ancestor.path != "/" && !FileManager.default.fileExists(atPath: ancestor.path) {
            components.append(ancestor.lastPathComponent)
            ancestor.deleteLastPathComponent()
        }
        var normalized = ancestor.standardizedFileURL
        for component in components.reversed() { normalized.appendPathComponent(component) }
        return normalized
    }

    /**
     * Commits one batch with a reusable statement and automatic rollback on failure.
     *
     * @param {IndexedEntry[]} entries - File and folder references to upsert.
     * @param {String} generation - The scan or live-update marker.
     * @returns {Void} No value.
     * @throws {FileIndexError} SQLite rejects the transaction or any entry.
     * @example
     * try store(batch, generation: scanID)
     */
    private func store(_ entries: [IndexedEntry], generation: String) throws {
        guard !entries.isEmpty else { return }
        try execute("BEGIN IMMEDIATE", [])
        do {
            let statement = try prepare("INSERT INTO entries(path,name,folded,directory,generation) VALUES(?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET name=excluded.name, folded=excluded.folded, directory=excluded.directory, generation=excluded.generation", [])
            defer { sqlite3_finalize(statement) }
            for entry in entries {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                try bind([entry.url.path, entry.name, Self.fold(entry.name), entry.isDirectory ? "1" : "0", generation], to: statement)
                guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
            }
            try execute("COMMIT", [])
        } catch {
            try? execute("ROLLBACK", [])
            throw error
        }
    }

    /**
     * Prepares a parameterized SQLite statement and binds all string values.
     *
     * @param {String} sql - SQL authored by the index implementation.
     * @param {String[]} values - Literal parameter values.
     * @returns {OpaquePointer} A statement the caller must finalize.
     * @throws {FileIndexError} Preparation or binding fails.
     * @example
     * let statement = try prepare("SELECT path FROM entries WHERE name = ?", [name])
     */
    private func prepare(_ sql: String, _ values: [String]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        do { try bind(values, to: statement) }
        catch { sqlite3_finalize(statement); throw error }
        return statement
    }

    /**
     * Copies Swift strings into SQLite's positional bindings.
     *
     * @param {String[]} values - Parameter values in placeholder order.
     * @param {OpaquePointer} statement - The prepared target statement.
     * @returns {Void} No value.
     * @throws {FileIndexError} A value cannot be bound.
     * @example
     * try bind([path], to: statement)
     */
    private func bind(_ values: [String], to statement: OpaquePointer) throws {
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient) == SQLITE_OK else { throw failure() }
        }
    }

    /**
     * Runs a parameterized mutation and releases its statement.
     *
     * @param {String} sql - SQL that does not return rows.
     * @param {String[]} values - Literal parameter values.
     * @returns {Void} No value.
     * @throws {FileIndexError} The statement cannot complete.
     * @example
     * try execute("DELETE FROM entries WHERE path = ?", [path])
     */
    private func execute(_ sql: String, _ values: [String]) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw failure() }
    }

    /**
     * Reads an integer scalar and releases its prepared statement.
     *
     * @param {String} sql - A query whose first column is an integer.
     * @param {String[]} values - Literal parameter values.
     * @returns {Int} The query's first value.
     * @throws {FileIndexError} The query does not produce a row.
     * @example
     * let total = try scalar("SELECT count(*) FROM entries", [])
     */
    private func scalar(_ sql: String, _ values: [String]) throws -> Int {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw failure() }
        return Int(sqlite3_column_int64(statement, 0))
    }

    /**
     * Captures SQLite's current error message without including file contents.
     *
     * @returns {FileIndexError} A localized database error.
     * @example
     * throw failure()
     */
    private func failure() -> FileIndexError { FileIndexError(message: String(cString: sqlite3_errmsg(database))) }
}
