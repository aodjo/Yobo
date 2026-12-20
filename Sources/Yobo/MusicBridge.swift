import AppKit

actor MusicBridge: MusicProviding {
    private var scripts: [MusicPlayer: NSAppleScript] = [:]

    /**
     * Reads metadata using each application's native scripting interface.
     *
     * Direct Apple events let macOS manage native automation access. A separate
     * permission preflight can hang and is deliberately avoided. Unopened apps
     * are never launched, and each script has a bounded response timeout.
     *
     * @async
     * @param {MusicPlayer} player - The Music or Spotify application to inspect.
     * @returns {MusicSnapshot} A current observation or actionable connection state.
     * @example
     * let snapshot = await bridge.snapshot(for: .spotify)
     */
    func snapshot(for player: MusicPlayer) async -> MusicSnapshot {
        guard !Task.isCancelled, !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty else {
            return MusicSnapshot(player: player, access: .notRunning)
        }
        do {
            let script: NSAppleScript
            if let cached = scripts[player] { script = cached }
            else {
                guard let compiled = NSAppleScript(source: Self.snapshotScript(for: player)) else { throw MusicBridgeError.unavailable }
                scripts[player] = compiled
                script = compiled
            }
            let result = try execute(script)
            let state = result.atIndex(1)?.stringValue ?? "stopped"
            let title = result.atIndex(3)?.stringValue ?? ""
            guard !title.isEmpty else { return MusicSnapshot(player: player) }
            let artist = result.atIndex(4)?.stringValue ?? ""
            let album = result.atIndex(5)?.stringValue ?? ""
            let identifier = result.atIndex(2)?.stringValue ?? ""
            let duration = result.atIndex(6)?.doubleValue ?? 0
            let position = result.atIndex(7)?.doubleValue ?? 0
            let url = URL(string: result.atIndex(8)?.stringValue ?? "")
            let track = MusicTrack(id: identifier.isEmpty ? [title, artist, album].joined(separator: "\u{0}") : identifier,
                                   title: title, artist: artist, album: album,
                                   duration: duration.isFinite ? max(0, duration / (player == .spotify ? 1000 : 1)) : 0,
                                   artworkURL: url)
            return MusicSnapshot(player: player, track: track, playing: state == "playing",
                                 position: position.isFinite ? max(0, position) : 0)
        } catch MusicBridgeError.denied {
            return MusicSnapshot(player: player, access: .denied)
        }
        catch { return MusicSnapshot(player: player, access: .unavailable) }
    }

    /**
     * Runs a whitelisted transport command without starting an application.
     *
     * Commands use the same direct Apple-event path as observations. Their
     * timeout bounds the effect of an unresponsive external application.
     *
     * @async
     * @param {MusicCommand} command - The requested transport action.
     * @param {MusicPlayer} player - The exact player to control.
     * @returns {Void} No value; callers refresh the observation afterwards.
     * @throws {MusicBridgeError} Automation is denied or the application cannot respond.
     * @example
     * try await bridge.perform(.togglePlayback, on: .spotify)
     */
    func perform(_ command: MusicCommand, on player: MusicPlayer) async throws {
        try Task.checkCancellation()
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty else { throw MusicBridgeError.unavailable }
        guard let script = NSAppleScript(source: Self.commandScript(command, player: player)) else { throw MusicBridgeError.unavailable }
        _ = try execute(script)
    }

    /**
     * Issues a Spotify-only command without activating the desktop player.
     *
     * Playback targets must be base62 identifiers. No search terms, arbitrary
     * URIs or model-generated scripts are passed to AppleScript.
     *
     * @async
     * @param {SpotifyRequest.Action} action - Validated transport command.
     * @param {String?} trackID - Resolved Spotify ID for play or another.
     * @returns {Void} The caller verifies the actual playback state.
     * @throws {Error} The request was cancelled, invalid or not authorized.
     * @example
     * try await bridge.controlSpotify(.resume, trackID: nil)
     */
    func controlSpotify(_ action: SpotifyRequest.Action, trackID: String?) async throws {
        try Task.checkCancellation()
        let command = try Self.spotifyScript(action, trackID: trackID)
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: MusicPlayer.spotify.bundleID).isEmpty,
              let script = NSAppleScript(source: command) else { throw MusicBridgeError.unavailable }
        _ = try execute(script)
    }

    /**
     * Produces fixed transport commands and validates the only interpolated ID.
     *
     * @param {SpotifyRequest.Action} action - The requested operation.
     * @param {String?} trackID - A 22-character track identifier.
     * @returns {String} A timeout-bounded AppleScript.
     * @throws {MusicBridgeError} The action or identifier is invalid.
     * @example
     * let script = try MusicBridge.spotifyScript(.pause, trackID: nil)
     */
    static func spotifyScript(_ action: SpotifyRequest.Action, trackID: String?) throws -> String {
        let command: String
        switch action {
        case .play, .another:
            guard let trackID, trackID.wholeMatch(of: #/[A-Za-z0-9]{22}/#) != nil else { throw MusicBridgeError.unavailable }
            command = "play track \"spotify:track:\(trackID)\""
        case .resume: command = "play"
        case .pause: command = "pause"
        case .next: command = "next track"
        case .previous: command = "previous track"
        case .status: throw MusicBridgeError.unavailable
        }
        return "with timeout of 3 seconds\n tell application id \"\(MusicPlayer.spotify.bundleID)\" to \(command)\nend timeout"
    }

    /**
     * Downloads Spotify art or reads Music's embedded cover for the observed track.
     *
     * Metadata is checked before and after embedded-art extraction so a track
     * change cannot attach the next song's cover to the previous song.
     *
     * @async
     * @param {MusicSnapshot} snapshot - The track observation requesting a cover.
     * @returns {Data?} Original artwork bytes, or nil on a missing or changed cover.
     * @example
     * let cover = await bridge.artwork(for: snapshot)
     */
    func artwork(for snapshot: MusicSnapshot) async -> Data? {
        guard let track = snapshot.track, !Task.isCancelled else { return nil }
        if snapshot.player == .spotify {
            guard let url = track.artworkURL, url.scheme == "https" else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  data.count <= 8_000_000, !Task.isCancelled else { return nil }
            return data
        }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: MusicPlayer.appleMusic.bundleID).isEmpty else { return nil }
        let before = await self.snapshot(for: .appleMusic)
        guard before.identity == snapshot.identity else { return nil }
        let source = """
        with timeout of 3 seconds
            tell application id "com.apple.Music"
                if (count of artworks of current track) > 0 then
                    return raw data of artwork 1 of current track
                end if
            end tell
        end timeout
        """
        guard let script = NSAppleScript(source: source), let result = try? execute(script) else { return nil }
        let data = result.data
        let after = await self.snapshot(for: .appleMusic)
        return after.identity == snapshot.identity && !data.isEmpty && data.count <= 8_000_000 ? data : nil
    }

    /**
     * Executes a compiled script on the automation actor rather than the UI actor.
     *
     * @param {NSAppleScript} script - A fixed application script containing no user text.
     * @returns {NSAppleEventDescriptor} The native result descriptor.
     * @throws {MusicBridgeError} The user denies access or the target fails to respond.
     * @example
     * let result = try execute(script)
     */
    private func execute(_ script: NSAppleScript) throws -> NSAppleEventDescriptor {
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            if error[NSAppleScript.errorNumber] as? Int == -1743 { throw MusicBridgeError.denied }
            throw MusicBridgeError.unavailable
        }
        return result
    }

    /**
     * Builds one fixed metadata script for a supported native player.
     *
     * Spotify reports milliseconds while Music reports seconds. Numeric values
     * remain native descriptors to avoid locale-dependent decimal parsing.
     *
     * @param {MusicPlayer} player - The scripting dictionary to target.
     * @returns {String} The script source returning state and track metadata.
     * @example
     * let source = snapshotScript(for: .spotify)
     */
    static func snapshotScript(for player: MusicPlayer) -> String {
        let identifier = player == .spotify ? "id" : "persistent ID"
        let artwork = player == .spotify ? "try\nset coverURL to artwork url of yoboSongTrack as text\nend try" : ""
        return """
        with timeout of 3 seconds
            tell application id "\(player.bundleID)"
                set stateName to "stopped"
                if player state is playing then set stateName to "playing"
                if player state is paused then set stateName to "paused"
                if stateName is "stopped" then return {stateName, "", "", "", "", 0, 0, ""}
                set yoboSongTrack to current track
                set trackID to ""
                try
                    set trackID to \(identifier) of yoboSongTrack as text
                end try
                set coverURL to ""
                \(artwork)
                return {stateName, trackID, name of yoboSongTrack as text, artist of yoboSongTrack as text, album of yoboSongTrack as text, duration of yoboSongTrack, player position, coverURL}
            end tell
        end timeout
        """
    }

    /**
     * Builds a fixed transport command that can be compiled without executing it.
     *
     * Only enum-defined commands and bundled player identifiers enter the script;
     * titles, artists, and other external metadata are never interpolated.
     *
     * @param {MusicCommand} command - The requested playback action.
     * @param {MusicPlayer} player - The native application receiving the action.
     * @returns {String} A bounded AppleScript transport command.
     * @example
     * let source = MusicBridge.commandScript(.next, player: .spotify)
     */
    static func commandScript(_ command: MusicCommand, player: MusicPlayer) -> String {
        let action: String
        switch command {
        case .previous: action = "previous track"
        case .togglePlayback: action = "playpause"
        case .next: action = "next track"
        }
        return "with timeout of 3 seconds\n tell application id \"\(player.bundleID)\" to \(action)\nend timeout"
    }
}

enum MusicBridgeError: LocalizedError {
    case denied, unavailable
    var errorDescription: String? {
        switch self {
        case .denied: return "시스템 설정에서 음악 앱 제어를 허용해 주세요."
        case .unavailable: return "음악 앱에 연결할 수 없습니다."
        }
    }
}
