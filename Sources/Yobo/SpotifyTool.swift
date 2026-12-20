import AppKit
import WebKit

struct SpotifyRequest: Sendable {
    enum Action: String, CaseIterable, Sendable {
        case play, another, pause, resume, next, previous, status

        var label: String {
            switch self {
            case .play: return "곡 재생"
            case .another: return "현재 가수의 다른 곡 재생"
            case .pause: return "일시 정지"
            case .resume: return "재생"
            case .next: return "다음 곡"
            case .previous: return "이전 곡"
            case .status: return "현재 곡과 재생 상태 확인"
            }
        }
    }

    let action: Action
    let title: String
    let artist: String

    static let definition: [String: Any] = [
        "type": "function", "name": "yobo_spotify",
        "description": "Search and play music in Spotify on this Mac. play: supply the exact song title and artist if known. Use the user's language. For a mood request choose a real suitable song yourself. For artist-only playback leave title empty. another: play a different song by the current artist. For another, status and transport controls set both text fields to empty strings. Never send URLs, lyrics or full user messages.",
        "inputSchema": [
            "type": "object", "additionalProperties": false,
            "properties": ["action": ["type": "string", "enum": Action.allCases.map(\.rawValue)],
                           "title": ["type": "string"], "artist": ["type": "string"]],
            "required": ["action", "title", "artist"]
        ] as [String: Any]
    ]

    /**
     * Accepts a bounded song query or a parameter-free player command.
     *
     * Empty play requests must use resume. Search words never become script text.
     *
     * @param {Object} arguments - Agent-supplied tool parameters.
     * @example
     * let request = SpotifyRequest(arguments: ["action": "play", "artist": "IU", "title": "밤편지"])
     */
    init?(arguments: [String: Any]) {
        guard arguments.count == 3, let name = arguments["action"] as? String, let action = Action(rawValue: name),
              let title = arguments["title"] as? String, let artist = arguments["artist"] as? String else { return nil }
        self.action = action
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard [self.title, self.artist].allSatisfy({ $0.count <= 160 && !$0.contains("://") && !$0.contains(where: \.isNewline) }),
              (action == .play) == (!self.title.isEmpty || !self.artist.isEmpty) else { return nil }
    }

    /**
     * Resolves a song in the public catalog and verifies the native player state.
     *
     * Read-only requests never launch Spotify. A separate actor sends only
     * fixed commands or validated track IDs, leaving the foreground app alone.
     *
     * @async
     * @returns {String} Observed artist, title and playback state.
     * @throws {Error} Missing app, authorization, lookup, cancellation or playback failure.
     * @example
     * let receipt = try await request.run()
     */
    @MainActor func run() async throws -> String {
        let bridge = MusicBridge()
        var before = await bridge.snapshot(for: .spotify)
        if before.access == .denied { throw MusicBridgeError.denied }
        if action == .status { return try Self.receipt(before) }
        var target: SpotifySong?
        if action == .another {
            guard let current = before.track else { throw AgentError("Spotify에서 듣던 곡이 없어요. 가수를 알려 주세요.") }
            let lead = current.artist.components(separatedBy: ", ").first ?? current.artist
            target = try await SpotifySong.search(title: "", artist: lead, excluding: current)
        } else if action == .play {
            target = try await SpotifySong.search(title: title, artist: artist)
        }
        try Task.checkCancellation()
        if before.access == .notRunning {
            guard target != nil || action == .resume else { throw AgentError("Spotify가 실행 중이 아니에요.") }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MusicPlayer.spotify.bundleID) else {
                throw AgentError("이 Mac에 Spotify 앱을 설치해 주세요.")
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            for _ in 0..<20 {
                try await Task.sleep(for: .milliseconds(250))
                before = await bridge.snapshot(for: .spotify)
                if before.access == .denied { throw MusicBridgeError.denied }
                if before.access == .ready { break }
            }
        }
        try await bridge.controlSpotify(action, trackID: target?.id)
        for _ in 0..<24 {
            try await Task.sleep(for: .milliseconds(250))
            let after = await bridge.snapshot(for: .spotify)
            if after.access == .denied { throw MusicBridgeError.denied }
            if confirmed(before: before, after: after, target: target) { return try Self.receipt(after) }
        }
        throw AgentError("Spotify에서 요청한 재생 상태를 확인하지 못했어요. 로그인과 재생 기기를 확인해 주세요.")
    }

    /**
     * Rejects stale observations, including an old song still playing after a skip.
     *
     * Spotify can relink a recording by market, so matching metadata is accepted
     * when the returned track URI differs from the search result.
     *
     * @param {MusicSnapshot} before - State before dispatch.
     * @param {MusicSnapshot} after - Fresh observation.
     * @param {SpotifySong?} target - Resolved track for a play command.
     * @returns {Bool} Whether the observed transition matches the request.
     * @example
     * let done = request.confirmed(before: old, after: new, target: song)
     */
    func confirmed(before: MusicSnapshot, after: MusicSnapshot, target: SpotifySong?) -> Bool {
        guard after.access == .ready, let song = after.track else { return false }
        switch action {
        case .play, .another:
            guard after.playing, let target else { return false }
            return song.id == "spotify:track:" + target.id || song.id == target.id ||
                target.matches(title: song.title, artist: song.artist)
        case .pause: return !after.playing
        case .resume: return after.playing
        case .next: return before.identity != after.identity
        case .previous: return before.identity != after.identity || (before.position > 2 && after.position < 2)
        case .status: return true
        }
    }

    /**
     * Formats a verified observation as a tool receipt.
     *
     * @param {MusicSnapshot} snapshot - Actual Spotify metadata.
     * @returns {String} A short playback description.
     * @throws {MusicBridgeError} Spotify is inaccessible.
     * @example
     * let text = try SpotifyRequest.receipt(snapshot)
     */
    static func receipt(_ snapshot: MusicSnapshot) throws -> String {
        if snapshot.access == .unavailable { throw MusicBridgeError.unavailable }
        guard let track = snapshot.track else { return "Spotify에서 재생 중인 곡이 없어요." }
        return "Spotify \(snapshot.playing ? "재생 중" : "일시 정지") · \(track.artist) — \(track.title)"
    }
}

struct SpotifySong: Sendable {
    let id: String
    let title: String
    let artist: String

    /**
     * Compares visible catalog labels with the requested title and artist.
     *
     * Ignore spacing, case and punctuation, but do not silently substitute a
     * remix, cover or unrelated artist for an exact song request.
     *
     * @param {String} title - Requested song, empty for artist-only searches.
     * @param {String} artist - Requested performer, empty when unknown.
     * @returns {Bool} Whether both specified fields match the candidate.
     * @example
     * let match = song.matches(title: "밤편지", artist: "아이유")
     */
    func matches(title: String, artist: String) -> Bool {
        let key: (String) -> String = { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        let artists = self.artist.components(separatedBy: " | ") + [self.artist]
        return (title.isEmpty || key(title) == key(self.title)) &&
            (artist.isEmpty || artists.contains { key($0) == key(artist) })
    }

    /**
     * Reads public search result labels from an isolated, short-lived web view.
     *
     * Only song rows and track links are eligible. No browser profile, account
     * session, or internal Spotify endpoints are used. The page is discarded
     * on cancellation, timeout or completion.
     *
     * @async
     * @param {String} title - Track name chosen by the agent.
     * @param {String} artist - Artist name or an empty string.
     * @param {MusicTrack?} [excluding=nil] - Skip the current song when requesting another.
     * @returns {SpotifySong} A matched recording with a validated Spotify identifier.
     * @throws {Error} No matching song, invalid input, timeout or cancellation.
     * @example
     * let song = try await SpotifySong.search(title: "밤편지", artist: "아이유")
     */
    @MainActor static func search(title: String, artist: String, excluding: MusicTrack? = nil) async throws -> SpotifySong {
        let query = [artist, title].filter { !$0.isEmpty }.joined(separator: " ")
        guard !query.isEmpty, let path = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "https://open.spotify.com/search/tracks/" + path) else {
            throw AgentError("검색할 곡이나 가수를 알려 주세요.")
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 840), configuration: config)
        defer { view.stopLoading() }
        view.load(URLRequest(url: url, timeoutInterval: 12))
        let script = #"""
        (() => {
          const rows = [];
          for (const row of document.querySelectorAll('[aria-labelledby^="listrow-title-"]')) {
            const parts = row.innerText.split('\n').map(s => s.trim()).filter(Boolean);
            const subtitle = parts.find(s => /^(곡|Song|Track|曲|Canción|Titre|Titel)\s*[•·]/i.test(s));
            if (subtitle) rows.push([row.getAttribute('aria-labelledby').slice(14), parts[0], subtitle.replace(/^[^•·]+[•·]\s*/, '')]);
          }
          for (const link of document.querySelectorAll('a[href*="/track/"]')) {
            const row = link.closest('[role="row"], [data-testid="tracklist-row"]');
            if (row) rows.push([link.pathname.split('/track/')[1], link.innerText, Array.from(row.querySelectorAll('a[href*="/artist/"]'), a => a.innerText).join(' | ')]);
          }
          return rows.slice(0, 30);
        })()
        """#
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(300))
            guard view.url?.host == "open.spotify.com",
                  let rows = try? await view.evaluateJavaScript(script) as? [[String]], !rows.isEmpty else { continue }
            let songs = rows.compactMap { row -> SpotifySong? in
                guard row.count == 3, row[0].wholeMatch(of: #/[A-Za-z0-9]{22}/#) != nil else { return nil }
                let song = SpotifySong(id: row[0], title: row[1], artist: row[2])
                if let excluding, excluding.id.hasSuffix(song.id) || song.matches(title: excluding.title, artist: "") { return nil }
                return song
            }
            if let song = songs.first(where: { $0.matches(title: title, artist: artist) }) { return song }
            for song in songs.prefix(3) {
                try Task.checkCancellation()
                if let english = await song.englishLabels(),
                   (song.matches(title: title, artist: "") || english.matches(title: title, artist: "")),
                   (song.matches(title: "", artist: artist) || english.matches(title: "", artist: artist)),
                   excluding.map({ !english.matches(title: $0.title, artist: "") }) ?? true { return song }
            }
            break
        }
        try Task.checkCancellation()
        throw AgentError("Spotify에서 ‘\(query)’와 일치하는 곡을 찾지 못했어요. 곡명과 가수를 확인해 주세요.")
    }

    /**
     * Checks public English track labels when regional search labels differ.
     *
     * @async
     * @returns {SpotifySong?} Alternate metadata for this same track ID.
     * @example
     * let alternate = await song.englishLabels()
     */
    func englishLabels() async -> SpotifySong? {
        guard let url = URL(string: "https://open.spotify.com/track/" + id) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.setValue("en-US", forHTTPHeaderField: "Accept-Language")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let page = String(data: data, encoding: .utf8),
              let title = page.firstMatch(of: #/<meta property="og:title" content="([^"]+)"/#),
              let summary = page.firstMatch(of: #/<meta property="og:description" content="([^"]+)"/#),
              let artist = summary.1.components(separatedBy: " · ").first else { return nil }
        return SpotifySong(id: id, title: String(title.1), artist: artist)
    }
}
