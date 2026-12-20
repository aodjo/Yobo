import Foundation

enum MusicPlayer: String, CaseIterable, Identifiable, Sendable {
    case appleMusic, spotify

    var id: String { rawValue }
    var title: String { self == .appleMusic ? "Apple Music" : "Spotify" }
    var bundleID: String { self == .appleMusic ? "com.apple.Music" : "com.spotify.client" }
    var symbol: String { self == .appleMusic ? "music.note" : "waveform.circle" }
}

enum MusicAccess: Equatable, Sendable { case ready, notRunning, denied, unavailable }
enum MusicCommand: Equatable, Sendable { case previous, togglePlayback, next }

struct MusicTrack: Equatable, Sendable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var artworkURL: URL? = nil
}

struct MusicSnapshot: Equatable, Sendable {
    var player: MusicPlayer
    var access: MusicAccess = .ready
    var track: MusicTrack? = nil
    var playing = false
    var position: TimeInterval = 0
    var observedAt = Date()

    var identity: String? { track.map { player.rawValue + ":" + $0.id } }

    /**
     * Projects the last playback observation without repeatedly querying the player.
     *
     * Paused tracks stay still, and invalid timing values cannot reach geometry.
     *
     * @param {Date} date - The instant to estimate playback for.
     * @returns {TimeInterval} A finite position clamped to the track duration.
     * @example
     * let elapsed = snapshot.position(at: Date())
     */
    func position(at date: Date) -> TimeInterval {
        guard position.isFinite else { return 0 }
        let elapsed = playing ? max(0, date.timeIntervalSince(observedAt)) : 0
        let value = max(0, position + elapsed)
        guard let duration = track?.duration, duration.isFinite, duration > 0 else { return value }
        return min(duration, value)
    }

    /**
     * Chooses the playing source while retaining a stable source when both play.
     *
     * A manual choice takes precedence when it has a track. An inactive or closed
     * source cannot hide a different player that has started playback.
     *
     * @param {MusicSnapshot[]} snapshots - Current observations of supported players.
     * @param {MusicPlayer?} current - The source currently displayed.
     * @param {MusicPlayer?} preferred - An optional explicit source choice.
     * @returns {MusicSnapshot?} The playable observation to display, if available.
     * @example
     * let active = MusicSnapshot.choose(snapshots, current: .spotify, preferred: nil)
     */
    static func choose(_ snapshots: [MusicSnapshot], current: MusicPlayer?, preferred: MusicPlayer?) -> MusicSnapshot? {
        let usable = snapshots.filter { $0.access == .ready && $0.track != nil }
        if let preferred, let selected = usable.first(where: { $0.player == preferred }) { return selected }
        return usable.first(where: { $0.playing && $0.player == current })
            ?? usable.first(where: \.playing)
            ?? usable.first(where: { $0.player == current })
            ?? usable.first
    }
}

struct MusicLyricLine: Identifiable, Equatable, Sendable {
    var id: Int
    var start: TimeInterval?
    var end: TimeInterval?
    var text: String
}

struct MusicLyrics: Equatable, Sendable {
    var lines: [MusicLyricLine]
    var source: String
    var synchronized: Bool { lines.contains { $0.start != nil } }

    /**
     * Keeps the last sung row centered during breaks, even after a seek.
     *
     * The intro anchors the first timed row without highlighting it early.
     * Plain lyrics retain manual scrolling without a playback target.
     *
     * @param {TimeInterval} position - Current playback time in seconds.
     * @returns {Int?} The row to center, or nil when timing is unavailable.
     * @example
     * let center = lyrics.focusIndex(at: 42)
     */
    func focusIndex(at position: TimeInterval) -> Int? {
        guard position.isFinite else { return nil }
        return lines.lastIndex { ($0.start ?? .infinity) <= position }
            ?? lines.firstIndex { $0.start != nil }
    }

    /**
     * Locates the current timed line, preserving instrumental gaps and introductions.
     *
     * Untimed lyrics never invent a playback alignment. Explicit end times clear
     * the highlight between sung lines rather than extending it indefinitely.
     *
     * @param {TimeInterval} position - Current playback time in seconds.
     * @returns {Int?} The active line index, or nil during a gap or for plain lyrics.
     * @example
     * let index = lyrics.activeIndex(at: 42)
     */
    func activeIndex(at position: TimeInterval) -> Int? {
        guard synchronized, position.isFinite else { return nil }
        return lines.lastIndex { line in
            guard let start = line.start else { return false }
            return start <= position && (line.end == nil || position < line.end!)
        }
    }
}

protocol MusicProviding: Sendable {
    /**
     * Reads a running player through its native automation interface without launching it.
     *
     * @async
     * @param {MusicPlayer} player - The supported music application to read.
     * @returns {MusicSnapshot} Metadata or a recoverable connection state.
     * @example
     * let snapshot = await provider.snapshot(for: .spotify)
     */
    func snapshot(for player: MusicPlayer) async -> MusicSnapshot

    /**
     * Sends a playback action to the specified running and authorized player.
     *
     * @async
     * @param {MusicCommand} command - Previous, play/pause, or next.
     * @param {MusicPlayer} player - The exact source displayed when the action began.
     * @returns {Void} No value; a following observation confirms playback state.
     * @throws {Error} The player is unavailable or refuses the automation command.
     * @example
     * try await provider.perform(.next, on: .appleMusic)
     */
    func perform(_ command: MusicCommand, on player: MusicPlayer) async throws

    /**
     * Fetches original cover art for a specific observed track.
     *
     * @async
     * @param {MusicSnapshot} snapshot - The track whose artwork is requested.
     * @returns {Data?} Encoded image bytes, or nil when unavailable or stale.
     * @example
     * let data = await provider.artwork(for: snapshot)
     */
    func artwork(for snapshot: MusicSnapshot) async -> Data?
}

protocol MusicLyricsProviding: Sendable {
    /**
     * Looks up real lyrics for the observed recording.
     *
     * @async
     * @param {MusicTrack} track - Title, artist, album, and duration used for matching.
     * @returns {MusicLyrics?} Timed or plain lyrics, or nil when no reliable match exists.
     * @example
     * let lyrics = await provider.lyrics(for: track)
     */
    func lyrics(for track: MusicTrack) async -> MusicLyrics?
}
