import XCTest
@testable import Yobo

final class SpotifyToolTests: XCTestCase {
    /**
     * Confirms agent input cannot become arbitrary script code.
     *
     * Only validated identifiers may be inserted into the fixed command.
     * Status calls must leave the player's transport unchanged.
     *
     * @returns {Void} XCTest reports invalid commands or unsafe script generation.
     * @throws {Error} Script generation failed for a valid target.
     * @example
     * swift test --filter testSpotifyCommands
     */
    func testSpotifyCommands() throws {
        XCTAssertNil(YoboAction.decode("yobo_spotify", ["action": "play", "title": "", "artist": ""]))
        XCTAssertNil(YoboAction.decode("yobo_spotify", ["action": "next", "title": "Ditto", "artist": ""]))
        XCTAssertNil(YoboAction.decode("yobo_spotify", ["action": "play", "title": "https://example.org", "artist": ""]))
        let status = try XCTUnwrap(YoboAction.decode("yobo_spotify", ["action": "status", "title": "", "artist": ""]))
        XCTAssertTrue(status.isReadOnly)
        XCTAssertThrowsError(try MusicBridge.spotifyScript(.status, trackID: nil))
        XCTAssertThrowsError(try MusicBridge.spotifyScript(.play, trackID: "id\"\nquit"))
        XCTAssertThrowsError(try MusicBridge.spotifyScript(.another, trackID: "short"))
        let script = try MusicBridge.spotifyScript(.play, trackID: "3P3UA61WRQqwCXaoFOTENd")
        XCTAssertTrue(script.contains("play track \"spotify:track:3P3UA61WRQqwCXaoFOTENd\""))
        for action in [SpotifyRequest.Action.pause, .resume, .next, .previous] {
            let source = try MusicBridge.spotifyScript(action, trackID: nil)
            XCTAssertTrue(source.contains("com.spotify.client"))
            XCTAssertFalse(source.contains("playpause"))
        }
    }

    /**
     * Verifies artist and title matching and rejects stale playback observations.
     *
     * Searches can resolve collaborations but cannot replace a requested song
     * with a remix or report success while the previous song is still playing.
     *
     * @returns {Void} XCTest reports incorrect catalog or player matching.
     * @throws {Error} A valid tool request failed to decode.
     * @example
     * swift test --filter testSpotifyVerification
     */
    func testSpotifyVerification() throws {
        let song = SpotifySong(id: "3P3UA61WRQqwCXaoFOTENd", title: "밤편지", artist: "아이유")
        XCTAssertTrue(song.matches(title: "밤 편지", artist: "아이유"))
        XCTAssertFalse(song.matches(title: "밤편지 (Remix)", artist: "아이유"))
        XCTAssertFalse(song.matches(title: "밤편지", artist: "다른 가수"))
        let request = try XCTUnwrap(SpotifyRequest(arguments: ["action": "play", "artist": "아이유", "title": "밤편지"]))
        let old = MusicTrack(id: "old", title: "다른 곡", artist: "아이유", album: "", duration: 200)
        let before = MusicSnapshot(player: .spotify, track: old, playing: true)
        var after = before
        XCTAssertFalse(request.confirmed(before: before, after: after, target: song))
        after.track = MusicTrack(id: "spotify:track:" + song.id, title: "Through the Night", artist: "IU", album: "", duration: 200)
        XCTAssertTrue(request.confirmed(before: before, after: after, target: song))
        after.playing = false
        XCTAssertFalse(request.confirmed(before: before, after: after, target: song))
        let pause = try XCTUnwrap(SpotifyRequest(arguments: ["action": "pause", "artist": "", "title": ""]))
        XCTAssertTrue(pause.confirmed(before: before, after: after, target: nil))
        let next = try XCTUnwrap(SpotifyRequest(arguments: ["action": "next", "artist": "", "title": ""]))
        XCTAssertFalse(next.confirmed(before: before, after: before, target: nil))
        XCTAssertTrue(next.confirmed(before: before, after: after, target: nil))
    }
}
