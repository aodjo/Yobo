import Foundation
@testable import Yobo

/**
 * Creates an isolated music store for tests unrelated to native playback.
 *
 * Home may observe music automatically, so editor and persistence tests must
 * never contact installed applications or lyric services.
 *
 * @returns {MusicStore} A store whose sources are consistently unavailable.
 * @example
 * let model = YoboModel(defaults: defaults, musicStore: isolatedMusicStore())
 */
@MainActor func isolatedMusicStore() -> MusicStore {
    MusicStore(provider: SilentMusicProvider(), lyricProvider: SilentLyricsProvider())
}

private struct SilentMusicProvider: MusicProviding {
    /**
     * Returns an unopened source without sending Apple events.
     *
     * @async
     * @param {MusicPlayer} player - The test source to read.
     * @returns {MusicSnapshot} An unavailable application observation.
     * @example
     * let snapshot = await provider.snapshot(for: .spotify)
     */
    func snapshot(for player: MusicPlayer) async -> MusicSnapshot { MusicSnapshot(player: player, access: .notRunning) }

    /**
     * Ignores transport requests in tests that do not exercise playback.
     *
     * @async
     * @param {MusicCommand} command - The ignored transport action.
     * @param {MusicPlayer} player - The ignored target application.
     * @returns {Void} No value; no real application is contacted.
     * @example
     * await provider.perform(.next, on: .spotify)
     */
    func perform(_ command: MusicCommand, on player: MusicPlayer) async {}

    /**
     * Returns no cover data without performing network or automation work.
     *
     * @async
     * @param {MusicSnapshot} snapshot - The ignored recording observation.
     * @returns {Data?} Nil for this isolated source.
     * @example
     * let data = await provider.artwork(for: snapshot)
     */
    func artwork(for snapshot: MusicSnapshot) async -> Data? { nil }
}

private struct SilentLyricsProvider: MusicLyricsProviding {
    /**
     * Returns no lyrics without contacting catalogue services.
     *
     * @async
     * @param {MusicTrack} track - The ignored recording metadata.
     * @returns {MusicLyrics?} Nil for this isolated source.
     * @example
     * let lyrics = await provider.lyrics(for: track)
     */
    func lyrics(for track: MusicTrack) async -> MusicLyrics? { nil }
}
