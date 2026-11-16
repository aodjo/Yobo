import AppKit
import SwiftUI
import YoboCore

@MainActor
final class FileSearch: ObservableObject {
    @Published var text = "" { didSet { scheduleSearch() } }
    @Published var kind = SearchKind.all { didSet { scheduleSearch() } }
    @Published private(set) var results: [IndexedEntry] = []
    @Published private(set) var total = 0
    @Published private(set) var indexedCount = 0
    @Published private(set) var indexing = false
    @Published private(set) var waitingForFolder = false
    @Published private(set) var searching = false
    @Published private(set) var watching = false
    @Published private(set) var skipped = 0
    @Published private(set) var milliseconds = 0
    @Published private(set) var error: String?
    @Published private(set) var roots: [URL] = []
    @Published var selection: String?
    var onSuspendCollapse: ((Bool) -> Void)?
    private let defaults: UserDefaults
    private let databaseOverride: URL?
    private let watcher = FileSystemWatcher()
    private var index: FilenameIndex?
    private var scanTask: Task<Void, Never>?
    private var queryTask: Task<Void, Never>?
    private var updateTask: Task<Void, Never>?
    private var rootAccess: [URL] = []
    private var pending: [String: IndexChange] = [:]
    private var scanID = UUID()
    private var queryID = UUID()
    private var started = false
    private var progressTimer: Timer?
    private var lastProgress = Date()

    var excluded: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var excluded = [home.appendingPathComponent("Library/Application Support/Yobo")]
        if roots.contains(where: { $0.path == home.path }) {
            excluded += [home.appendingPathComponent("Library"), home.appendingPathComponent(".Trash")]
        }
        return excluded
    }
    var scopeLabel: String {
        roots.count == 1 ? (roots.first?.path == FileManager.default.homeDirectoryForCurrentUser.path ? "홈 폴더" : roots[0].lastPathComponent) : "\(roots.count)개 폴더"
    }

    /**
     * Restores search scopes without starting background work during view previews.
     *
     * @param {UserDefaults} [defaults=.standard] - The local search preferences store.
     * @param {URL?} [databaseURL=nil] - An isolated database location for tests or previews.
     * @example
     * let search = FileSearch()
     */
    init(defaults: UserDefaults = .standard, databaseURL: URL? = nil) {
        self.defaults = defaults
        databaseOverride = databaseURL
        let saved = defaults.data(forKey: "searchRoots").flatMap { try? JSONDecoder().decode([FileReference].self, from: $0) }
        roots = saved?.map { $0.resolve().standardizedFileURL } ?? [FileManager.default.homeDirectoryForCurrentUser]
        if roots.isEmpty { roots = [FileManager.default.homeDirectoryForCurrentUser] }
        for root in roots where root.startAccessingSecurityScopedResource() { rootAccess.append(root) }
    }

    /**
     * Opens the durable SQLite index and starts initial reconciliation and live updates.
     *
     * @returns {Void} No value; failures are exposed through the search panel.
     * @example
     * search.start()
     */
    func start() {
        guard !started else { return }
        started = true
        do {
            let location = try databaseOverride ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("Yobo/FileIndex.sqlite3")
            index = try FilenameIndex(databaseURL: location)
            watcher.onChange = { [weak self] changes, rebuild in self?.receive(changes, rebuild: rebuild) }
            watching = watcher.start(roots: roots)
            rebuild()
        } catch { self.error = error.localizedDescription }
    }

    /**
     * Rebuilds the selected scopes without blocking the UI or deleting existing results first.
     *
     * @returns {Void} No value; committed progress and unreadable path counts are published.
     * @example
     * search.rebuild()
     */
    func rebuild() {
        guard let index else { return }
        scanTask?.cancel()
        updateTask?.cancel(); updateTask = nil
        queryTask?.cancel()
        scanID = UUID()
        let id = scanID
        let roots = roots
        let excluded = excluded
        indexing = true
        waitingForFolder = false
        lastProgress = Date()
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let waiting = self.indexing && Date().timeIntervalSince(self.lastProgress) >= 5
                if self.waitingForFolder != waiting { self.waitingForFolder = waiting }
            }
        }
        skipped = 0
        error = nil
        scanTask = Task { [weak self] in
            do {
                let existing = try await index.count()
                if self?.scanID == id { self?.indexedCount = existing }
                let summary = try await index.rebuild(roots: roots, excluded: excluded) { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard self?.scanID == id else { return }
                        self?.indexedCount = progress.count
                        self?.skipped = progress.skipped
                        self?.lastProgress = Date()
                        self?.waitingForFolder = false
                    }
                }
                guard !Task.isCancelled, self?.scanID == id else { return }
                self?.indexedCount = summary.count
                self?.skipped = summary.skipped
                self?.indexing = false
                self?.waitingForFolder = false
                self?.progressTimer?.invalidate()
                self?.scheduleSearch()
                self?.flushPending()
            } catch is CancellationError { }
            catch {
                guard self?.scanID == id else { return }
                self?.indexing = false
                self?.waitingForFolder = false
                self?.progressTimer?.invalidate()
                self?.error = error.localizedDescription
            }
        }
    }

    /**
     * Debounces typed queries and rejects stale results after rapid input changes.
     *
     * @returns {Void} No value; empty input clears results immediately.
     * @example
     * search.text = "보고서"
     */
    private func scheduleSearch() {
        queryTask?.cancel()
        queryID = UUID()
        let id = queryID
        let text = text
        let kind = kind
        guard let index, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            results = []; total = 0; selection = nil; searching = false
            return
        }
        searching = true
        queryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(100))
                try Task.checkCancellation()
                let start = ContinuousClock.now
                let page = try await index.search(text, kind: kind)
                guard !Task.isCancelled, self?.queryID == id else { return }
                self?.results = page.entries
                self?.total = page.total
                if !page.entries.contains(where: { $0.id == self?.selection }) { self?.selection = page.entries.first?.id }
                let duration = start.duration(to: .now).components
                self?.milliseconds = Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000)
                self?.searching = false
            } catch is CancellationError { }
            catch {
                guard self?.queryID == id else { return }
                self?.searching = false
                self?.error = error.localizedDescription
            }
        }
    }

    /**
     * Coalesces filesystem events and schedules incremental database updates.
     *
     * @param {IndexChange[]} changes - Changed file and directory paths.
     * @param {Bool} rebuild - Whether the event stream lost continuity.
     * @returns {Void} No value.
     * @example
     * receive(changes, rebuild: false)
     */
    private func receive(_ changes: [IndexChange], rebuild: Bool) {
        if rebuild { self.rebuild(); return }
        for change in changes where !FilenameIndex.isExcluded(change.url, excluded: excluded) {
            let recursive = change.recursive || pending[change.url.path]?.recursive == true
            pending[change.url.path] = IndexChange(url: change.url, recursive: recursive)
        }
        flushPending()
    }

    /**
     * Applies a debounced event batch after the initial scan has finished.
     *
     * Events arriving during a scan remain queued, preventing writes made during
     * enumeration from being lost when the scan removes stale generations.
     *
     * @returns {Void} No value.
     * @example
     * flushPending()
     */
    private func flushPending() {
        guard !indexing, !pending.isEmpty, let index, updateTask == nil else { return }
        updateTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled else { return }
                let changes = Array(self.pending.values)
                self.pending.removeAll()
                try await index.refresh(changes, excluded: self.excluded)
                let count = try await index.count()
                guard !Task.isCancelled else { return }
                self.indexedCount = count
                self.scheduleSearch()
            } catch is CancellationError { }
            catch { self?.error = error.localizedDescription }
            self?.updateTask = nil
            self?.flushPending()
        }
    }

    /**
     * Chooses one or more index roots with the native folder picker.
     *
     * Cancelling preserves the existing scopes. Successful selection persists
     * bookmarks and immediately starts a background reconciliation of the new scope.
     *
     * @returns {Void} No value.
     * @example
     * search.chooseRoots()
     */
    func chooseRoots() {
        onSuspendCollapse?(true)
        defer { onSuspendCollapse?(false) }
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        picker.prompt = "검색 폴더 선택"
        guard picker.runModal() == .OK else { return }
        do {
            let references = try picker.urls.map { try FileReference(url: $0) }
            defaults.set(try JSONEncoder().encode(references), forKey: "searchRoots")
            watcher.stop()
            updateTask?.cancel(); updateTask = nil
            rootAccess.forEach { $0.stopAccessingSecurityScopedResource() }
            rootAccess.removeAll()
            roots = references.map { $0.resolve().standardizedFileURL }
            for root in roots where root.startAccessingSecurityScopedResource() { rootAccess.append(root) }
            pending.removeAll()
            watching = watcher.start(roots: roots)
            results = []; total = 0; selection = nil
            rebuild()
        } catch { self.error = error.localizedDescription }
    }

    /**
     * Moves keyboard selection through the current result set without changing the query.
     *
     * @param {Int} offset - A relative row movement, normally minus or plus one.
     * @returns {Void} No value.
     * @example
     * search.moveSelection(1)
     */
    func moveSelection(_ offset: Int) {
        guard !results.isEmpty else { return }
        let current = results.firstIndex(where: { $0.id == selection }) ?? 0
        selection = results[min(results.count - 1, max(0, current + offset))].id
    }

    /**
     * Stops indexing and notifications and releases security-scoped root access.
     *
     * @returns {Void} No value.
     * @example
     * search.shutdown()
     */
    func shutdown() {
        scanTask?.cancel(); queryTask?.cancel(); updateTask?.cancel()
        watcher.stop()
        progressTimer?.invalidate()
        rootAccess.forEach { $0.stopAccessingSecurityScopedResource() }
        rootAccess.removeAll()
    }
}
