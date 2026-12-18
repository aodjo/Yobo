import AppKit
import SwiftUI

@MainActor
final class MusicStore: ObservableObject {
    @Published private(set) var snapshots = MusicPlayer.allCases.map { MusicSnapshot(player: $0, access: .notRunning) }
    @Published private(set) var hasLoaded = false
    @Published private(set) var current: MusicSnapshot?
    @Published private(set) var lyrics: MusicLyrics?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var commandPending = false
    private(set) var authorizing: MusicPlayer?
    @Published private(set) var error: String?
    var onAuthorizationPending: ((Bool) -> Void)?
    var onCurrentChange: ((MusicSnapshot?) -> Void)?
    private let provider: any MusicProviding
    private let lyricProvider: any MusicLyricsProviding
    private var preferred: MusicPlayer?
    private var observing = false
    private var epoch = UUID()
    private var mutation = 0
    private var refreshID: UUID?
    private var attemptedLyricsID: String?
    private var attemptedArtworkID: String?
    private var lyricCache: [String: MusicLyrics] = [:]
    private var artCache: [String: Data] = [:]
    private var polling: Task<Void, Never>?
    private var lyricTask: Task<Void, Never>?
    private var artTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?
    private var observedPlayers: Set<MusicPlayer> = []

    /**
     * Creates a dormant music store with replaceable native and lyric providers.
     *
     * Construction never opens players, requests permissions, or fetches lyrics.
     * The visible music screen explicitly starts and stops observation.
     *
     * @param {MusicProviding} [provider=MusicBridge()] - Native music application bridge.
     * @param {MusicLyricsProviding} [lyricProvider=MusicLyricsClient()] - Recording lyric lookup.
     * @example
     * let music = MusicStore()
     */
    init(provider: any MusicProviding = MusicBridge(), lyricProvider: any MusicLyricsProviding = MusicLyricsClient()) {
        self.provider = provider
        self.lyricProvider = lyricProvider
    }

    /**
     * Observes the supported players while the music screen is visible.
     *
     * Repeated starts share one poll loop. The first observation protects any
     * native automation dialog while direct player reads supply the metadata.
     *
     * @returns {Void} No value; published observations update the music view.
     * @example
     * music.start()
     */
    func start() {
        guard !observing else { return }
        observing = true
        hasLoaded = false
        epoch = UUID()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            }
        }
    }

    /**
     * Cancels observation and pending presentation work when music is hidden.
     *
     * In-flight responses are invalidated before cancellation. A late lyric,
     * artwork, or command result cannot replace the next screen's state.
     * Pending authorization also releases outside-click dismissal protection.
     *
     * @returns {Void} No value; cached successful metadata remains available.
     * @example
     * music.stop()
     */
    func stop() {
        let wasAuthorizing = authorizing != nil
        observing = false
        epoch = UUID()
        mutation += 1
        refreshID = nil
        polling?.cancel(); polling = nil
        attemptedLyricsID = nil
        attemptedArtworkID = nil
        lyricTask?.cancel(); lyricTask = nil
        artTask?.cancel(); artTask = nil
        commandTask?.cancel(); commandTask = nil
        commandPending = false
        authorizing = nil
        if wasAuthorizing { onAuthorizationPending?(false) }
    }

    /**
     * Reads fresh observations without overlapping polls or racing transport commands.
     *
     * A revision prevents an older poll from undoing a command. Brief transient
     * automation errors retain a recent observation without retaining closed apps.
     *
     * @async
     * @returns {Void} No value; the preferred valid source is published when complete.
     * @example
     * await music.refresh()
     */
    func refresh() async {
        guard observing, refreshID == nil, !commandPending else { return }
        let identifier = UUID()
        let token = epoch
        let revision = mutation
        refreshID = identifier
        defer { if refreshID == identifier { refreshID = nil } }
        var updates: [MusicSnapshot] = []
        for player in MusicPlayer.allCases {
            guard !Task.isCancelled, observing, epoch == token else { return }
            let firstObservation = !observedPlayers.contains(player)
            if firstObservation {
                authorizing = player
                onAuthorizationPending?(true)
            }
            var snapshot = await provider.snapshot(for: player)
            guard observing, epoch == token, !Task.isCancelled else { return }
            if firstObservation {
                authorizing = nil
                onAuthorizationPending?(false)
                if snapshot.access != .notRunning { observedPlayers.insert(player) }
            }
            if snapshot.access == .unavailable,
               let previous = snapshots.first(where: { $0.player == player && $0.track != nil }),
               Date().timeIntervalSince(previous.observedAt) < 2 { snapshot = previous }
            updates.append(snapshot)
        }
        guard observing, epoch == token, mutation == revision, !Task.isCancelled else { return }
        snapshots = updates
        hasLoaded = true
        install(MusicSnapshot.choose(updates, current: current?.player, preferred: preferred))
    }

    /**
     * Chooses a source explicitly when more than one player has a loaded track.
     *
     * @param {MusicPlayer?} player - A fixed source, or nil to follow playing music.
     * @returns {Void} No value; the source changes without controlling other apps.
     * @example
     * music.selectPlayer(.spotify)
     */
    func selectPlayer(_ player: MusicPlayer?) {
        preferred = player
        install(MusicSnapshot.choose(snapshots, current: current?.player, preferred: player))
    }

    /**
     * Sends one transport command to the source displayed when it was pressed.
     *
     * Controls remain disabled until completion. A source change during the
     * request cannot redirect the command to the newly selected player.
     *
     * @param {MusicCommand} command - Previous, play/pause, or next.
     * @returns {Void} No value; the next poll confirms the transport state.
     * @example
     * music.perform(.togglePlayback)
     */
    func perform(_ command: MusicCommand) {
        guard !commandPending, let player = current?.player else { return }
        let token = epoch
        mutation += 1
        commandPending = true
        error = nil
        commandTask = Task { [weak self, provider] in
            do { try await provider.perform(command, on: player) }
            catch {
                guard let self, self.epoch == token, !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
            guard let self, self.epoch == token, !Task.isCancelled else { return }
            self.commandPending = false
            self.commandTask = nil
            await self.refresh()
        }
    }

    /**
     * Retries a lyric lookup after a network failure without changing playback.
     *
     * @returns {Void} No value; stale lyric work is cancelled before the retry.
     * @example
     * music.retryLyrics()
     */
    func retryLyrics() {
        lyricTask?.cancel(); lyricTask = nil
        if let id = current?.identity { lyricCache[id] = nil }
        attemptedLyricsID = nil
        loadAssets()
    }

    /**
     * Publishes a source observation and resets assets only when the track changes.
     *
     * @param {MusicSnapshot?} snapshot - The chosen observation, or nil when idle.
     * @returns {Void} No value; continuous polling does not flicker the cover or lyrics.
     * @example
     * install(snapshot)
     */
    private func install(_ snapshot: MusicSnapshot?) {
        let changed = current?.identity != snapshot?.identity
        current = snapshot
        onCurrentChange?(snapshot)
        if changed {
            lyricTask?.cancel(); lyricTask = nil
            artTask?.cancel(); artTask = nil
            attemptedLyricsID = nil
            attemptedArtworkID = nil
            lyrics = nil
            artwork = nil
            error = nil
        }
        loadAssets()
    }

    /**
     * Loads lyrics and artwork independently so neither blocks playback observation.
     *
     * Track identity and the observation epoch reject responses from old songs.
     * Missing assets are attempted once per song; successful caches are bounded.
     *
     * @returns {Void} No value; metadata remains usable while assets are loading.
     * @example
     * loadAssets()
     */
    private func loadAssets() {
        guard observing, let snapshot = current, let track = snapshot.track, let identity = snapshot.identity else { return }
        let token = epoch
        if attemptedLyricsID != identity {
            attemptedLyricsID = identity
            if let cached = lyricCache[identity] { lyrics = cached }
            else {
                lyricTask = Task { [weak self, lyricProvider] in
                    let result = await lyricProvider.lyrics(for: track)
                    guard let self, self.observing, self.epoch == token, self.current?.identity == identity, !Task.isCancelled else { return }
                    self.lyrics = result
                    self.lyricTask = nil
                    if let result {
                        if self.lyricCache.count >= 32 { self.lyricCache.removeAll() }
                        self.lyricCache[identity] = result
                    }
                }
            }
        }
        if attemptedArtworkID != identity {
            attemptedArtworkID = identity
            if let data = artCache[identity] { artwork = NSImage(data: data) }
            else {
                artTask = Task { [weak self, provider] in
                    let data = await provider.artwork(for: snapshot)
                    guard let self, self.observing, self.epoch == token, self.current?.identity == identity, !Task.isCancelled else { return }
                    self.artTask = nil
                    if let data, let image = NSImage(data: data) {
                        self.artwork = image
                        if self.artCache.count >= 16 { self.artCache.removeAll() }
                        self.artCache[identity] = data
                    }
                }
            }
        }
    }
}
