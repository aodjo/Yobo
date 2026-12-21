import Foundation

actor MusicLyricsClient: MusicLyricsProviding {
    private let session: URLSession
    private var blockedUntil: [String: Date] = [:]
    private static let vibeURL = URL(string: "https://apis.naver.com/vibeWeb/musicapiweb")! /** VIBE provides timed lyrics for Korean recordings. */
    private static let lrcURL = URL(string: "https://lrclib.net/api")! /** LRCLIB supplies timed and plain lyrics as a fallback. */

    /**
     * Creates a lyrics client without initiating any network requests.
     *
     * @param {URLSession} [session=.shared] - The transport used for provider requests.
     * @example
     * let client = MusicLyricsClient()
     */
    init(session: URLSession = .shared) { self.session = session }

    /**
     * Looks up the actual recording through VIBE and then LRCLIB.
     *
     * Cancellation between providers prevents a previous song's lookup from
     * starting more work. Unmatched and instrumental tracks return no lyrics.
     *
     * @async
     * @param {MusicTrack} track - Metadata of the recording currently displayed.
     * @returns {MusicLyrics?} Matched lyrics, or nil on absence or provider failure.
     * @example
     * let lyrics = await client.lyrics(for: track)
     */
    func lyrics(for track: MusicTrack) async -> MusicLyrics? {
        if let lyrics = await vibeLyrics(for: track) { return lyrics }
        guard !Task.isCancelled else { return nil }
        let metadata = [URLQueryItem(name: "track_name", value: track.title),
                        URLQueryItem(name: "artist_name", value: track.artist)]
        var exact = metadata
        if !track.album.isEmpty { exact.append(URLQueryItem(name: "album_name", value: track.album)) }
        if track.duration.isFinite && (1...3600).contains(track.duration) {
            exact.append(URLQueryItem(name: "duration", value: String(Int(track.duration.rounded()))))
        }
        if let data = try? await request(base: Self.lrcURL, path: "get", query: exact),
           let result = try? JSONDecoder().decode(LRCRecord.self, from: data),
           Self.matches(title: result.trackName, artist: result.artistName, duration: result.duration, track: track),
           let lyrics = Self.convert(result, duration: track.duration) { return lyrics }
        guard !Task.isCancelled,
              let data = try? await request(base: Self.lrcURL, path: "search", query: metadata),
              let results = try? JSONDecoder().decode([LRCRecord].self, from: data) else { return nil }
        let matched = results.filter {
            Self.matches(title: $0.trackName, artist: $0.artistName, duration: $0.duration, track: track)
        }.sorted { abs($0.duration - track.duration) < abs($1.duration - track.duration) }
        for result in matched {
            if let lyrics = Self.convert(result, duration: track.duration) { return lyrics }
        }
        return nil
    }

    /**
     * Resolves a VIBE recording identifier before fetching its timed lyric arrays.
     *
     * Title, artist, and known duration must agree so a loose catalogue search
     * cannot show a different recording's lyrics.
     *
     * @async
     * @param {MusicTrack} track - The observed recording metadata.
     * @returns {MusicLyrics?} Timed lyrics from VIBE when a reliable match exists.
     * @example
     * let lyrics = await vibeLyrics(for: track)
     */
    private func vibeLyrics(for track: MusicTrack) async -> MusicLyrics? {
        do {
            let data = try await request(base: Self.vibeURL, path: "v3/search/track", query: [
                URLQueryItem(name: "query", value: track.title + " " + track.artist),
                URLQueryItem(name: "display", value: "10"), URLQueryItem(name: "sort", value: "RELEVANCE")
            ])
            let candidates = try Self.vibeCandidates(data).filter {
                Self.matches(title: $0.title, artist: $0.artist, duration: $0.duration, track: track)
            }.sorted { abs($0.duration - track.duration) < abs($1.duration - track.duration) }
            guard let match = candidates.first, !Task.isCancelled else { return nil }
            let lyrics = try await request(base: Self.vibeURL, path: "vibe/v4/lyric/" + match.id, query: [])
            return try Self.parseVibe(lyrics)
        } catch { return nil }
    }

    /**
     * Performs a bounded HTTPS request with provider-specific query parameters.
     *
     * @async
     * @param {URL} base - The fixed provider endpoint.
     * @param {String} path - The API path relative to the provider.
     * @param {URLQueryItem[]} query - Encoded recording metadata or search parameters.
     * @returns {Data} A successful provider response, capped at two megabytes.
     * @throws {Error} Invalid URLs, HTTP failures, cancellation, or network errors.
     * @example
     * let data = try await request(base: Self.lrcURL, path: "get", query: metadata)
     */
    private func request(base: URL, path: String, query: [URLQueryItem]) async throws -> Data {
        try Task.checkCancellation()
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw URLError(.badURL) }
        if let deadline = blockedUntil[url.host ?? ""], deadline > Date() { throw URLError(.resourceUnavailable) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Yobo/\(Bundle.main.yoboVersion) (https://github.com/aodjo/Yobo)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 429 || http.statusCode == 503 {
            let delay = Self.retryDelay(http.value(forHTTPHeaderField: "Retry-After"))
            blockedUntil[url.host ?? ""] = Date().addingTimeInterval(delay + Double.random(in: 0...1))
            throw URLError(.resourceUnavailable)
        }
        guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count <= 2_000_000 else {
            throw URLError(.badServerResponse)
        }
        try Task.checkCancellation()
        return data
    }

    /**
     * Interprets a provider's retry deadline before allowing another request.
     *
     * Both delta seconds and HTTP dates are supported. Missing or malformed
     * values impose a conservative minute-long pause rather than retrying at once.
     *
     * @param {String?} value - The Retry-After response header.
     * @returns {TimeInterval} A positive delay in seconds.
     * @example
     * let delay = retryDelay("60")
     */
    private static func retryDelay(_ value: String?) -> TimeInterval {
        guard let value else { return 60 }
        if let seconds = Double(value), seconds.isFinite { return max(1, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value).map { max(1, $0.timeIntervalSinceNow) } ?? 60
    }

    /**
     * Parses timed LRC text, including repeated timestamps and global offsets.
     *
     * Empty timestamped lines end the preceding line, preserving instrumental
     * gaps. Metadata and malformed timestamps cannot become visible lyric lines.
     *
     * @param {String} text - Provider-supplied LRC text.
     * @param {TimeInterval} duration - Recording length used to end the final line.
     * @returns {MusicLyricLine[]} Sorted, nonempty lyric lines with bounded intervals.
     * @example
     * let lines = MusicLyricsClient.parseLRC("[00:12.50]A line", duration: 180)
     */
    static func parseLRC(_ text: String, duration: TimeInterval) -> [MusicLyricLine] {
        let timestamps = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2}(?:\.\d{1,3})?)\]"#)
        let offsetPattern = try! NSRegularExpression(pattern: #"(?i)\[offset:([+-]?\d+)\]"#)
        let fullRange = NSRange(text.startIndex..., in: text)
        let offsetMatch = offsetPattern.firstMatch(in: text, range: fullRange)
        let offset = offsetMatch.flatMap { Range($0.range(at: 1), in: text) }.flatMap { Double(text[$0]) }.map { $0 / 1000 } ?? 0
        var entries: [(time: Double, text: String, order: Int)] = []
        for raw in text.components(separatedBy: .newlines) {
            let range = NSRange(raw.startIndex..., in: raw)
            let matches = timestamps.matches(in: raw, range: range)
            let body = timestamps.stringByReplacingMatches(in: raw, range: range, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
            for match in matches {
                guard let minuteRange = Range(match.range(at: 1), in: raw),
                      let secondRange = Range(match.range(at: 2), in: raw),
                      let minutes = Double(raw[minuteRange]), let seconds = Double(raw[secondRange]), seconds < 60 else { continue }
                entries.append((max(0, minutes * 60 + seconds + offset), body, entries.count))
            }
        }
        entries.sort { $0.time == $1.time ? $0.order < $1.order : $0.time < $1.time }
        return entries.enumerated().compactMap { index, entry in
            guard !entry.text.isEmpty else { return nil }
            let end = entries.dropFirst(index + 1).first(where: { $0.time > entry.time })?.time
                ?? (duration > entry.time ? duration : nil)
            return MusicLyricLine(id: index, start: entry.time, end: end, text: entry.text)
        }
    }

    /**
     * Decodes VIBE's parallel arrays without dropping blank entries out of alignment.
     *
     * Explicit end times preserve instrumental gaps. XML external entities are
     * disabled, and mismatched timestamp/text counts reject the response.
     *
     * @param {Data} data - The provider's lyric XML response.
     * @returns {MusicLyrics?} Timed nonempty lines or nil when none are usable.
     * @throws {Error} The provider returned malformed XML.
     * @example
     * let lyrics = try MusicLyricsClient.parseVibe(data)
     */
    static func parseVibe(_ data: Data) throws -> MusicLyrics? {
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        guard text(document, path: "//hasSyncLyric") == "true",
              let sync = try document.nodes(forXPath: "//syncLyric").first else { return nil }
        let starts = try sync.nodes(forXPath: "./startTimeIndex/startTimeIndex").map { Double($0.stringValue ?? "") }
        let ends = try sync.nodes(forXPath: "./endTimeIndex/endTimeIndex").map { Double($0.stringValue ?? "") }
        let variants = try sync.nodes(forXPath: "./contents/contents")
        guard let content = variants.first(where: { text($0, path: "./languageType") == "default" }) ?? variants.first else { return nil }
        let texts = try content.nodes(forXPath: "./text/text").map { ($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard starts.count == texts.count else { return nil }
        let lines = texts.enumerated().compactMap { index, body -> MusicLyricLine? in
            guard !body.isEmpty, let start = starts[index], start.isFinite, start >= 0 else { return nil }
            let end = ends.indices.contains(index) ? ends[index] : starts.dropFirst(index + 1).compactMap { $0 }.first
            return MusicLyricLine(id: index, start: start, end: end.flatMap { $0.isFinite && $0 > start ? $0 : nil }, text: body)
        }
        return lines.isEmpty ? nil : MusicLyrics(lines: lines, source: "VIBE")
    }

    /**
     * Reads searchable VIBE metadata for entries with synchronized lyrics.
     *
     * @param {Data} data - The search API's XML response.
     * @returns {VibeRecording[]} Candidate recordings retaining their artist credits.
     * @throws {Error} The provider returned malformed XML.
     * @example
     * let records = try MusicLyricsClient.vibeCandidates(data)
     */
    static func vibeCandidates(_ data: Data) throws -> [VibeRecording] {
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        return try document.nodes(forXPath: "//tracks[trackId]").compactMap { node in
            let id = text(node, path: "./trackId")
            let title = text(node, path: "./trackTitle")
            guard !id.isEmpty, !title.isEmpty, text(node, path: "./hasSyncLyric") == "true" else { return nil }
            let artist = (try? node.nodes(forXPath: "./artists//artistName"))?.compactMap(\.stringValue).joined(separator: ", ") ?? ""
            let clock = text(node, path: "./playTime").split(separator: ":").compactMap { Double($0) }
            let duration = clock.count == 2 ? clock[0] * 60 + clock[1] : 0
            return VibeRecording(id: id, title: title, artist: artist, duration: duration)
        }
    }

    /**
     * Requires matching titles and artist credits before trusting a catalogue result.
     *
     * Known durations also reject different-length versions of the same song.
     *
     * @param {String} title - The provider's title.
     * @param {String} artist - The provider's artist credit.
     * @param {TimeInterval} duration - The provider's recording length.
     * @param {MusicTrack} track - The observed recording.
     * @returns {Bool} Whether the result reliably identifies the same song.
     * @example
     * let same = MusicLyricsClient.matches(title: "Song", artist: "Artist", duration: 180, track: track)
     */
    static func matches(title: String, artist: String, duration: TimeInterval, track: MusicTrack) -> Bool {
        let titleKey = normalized(title)
        let artistKey = normalized(artist)
        let expectedArtist = normalized(track.artist)
        guard !titleKey.isEmpty, titleKey == normalized(track.title), !artistKey.isEmpty, !expectedArtist.isEmpty,
              artistKey == expectedArtist || artistKey.contains(expectedArtist) || expectedArtist.contains(artistKey) else { return false }
        return track.duration <= 0 || duration <= 0 || abs(track.duration - duration) <= 12
    }

    /**
     * Normalizes catalogue text without discarding Korean or other Unicode letters.
     *
     * @param {String} value - Title or artist credit to compare.
     * @returns {String} Case-folded alphanumeric text suitable for catalogue matching.
     * @example
     * let key = normalized("Artist (Live)")
     */
    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /**
     * Reads a fixed XML path as trimmed text.
     *
     * @param {XMLNode} node - The provider document or one candidate element.
     * @param {String} path - A fixed, application-defined XPath expression.
     * @returns {String} Its text, or an empty string when the node is absent.
     * @example
     * let title = text(node, path: "./trackTitle")
     */
    private static func text(_ node: XMLNode, path: String) -> String {
        ((try? node.nodes(forXPath: path))?.first?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /**
     * Prefers valid timed lyrics and falls back to actual plain lyric text.
     *
     * @param {LRCRecord} record - A decoded LRCLIB result.
     * @param {TimeInterval} duration - The player's recording length.
     * @returns {MusicLyrics?} Usable lyric lines, or nil for an instrumental recording.
     * @example
     * let lyrics = convert(record, duration: 180)
     */
    private static func convert(_ record: LRCRecord, duration: TimeInterval) -> MusicLyrics? {
        guard record.instrumental != true else { return nil }
        let timed = parseLRC(record.syncedLyrics ?? "", duration: duration > 0 ? duration : record.duration)
        if !timed.isEmpty { return MusicLyrics(lines: timed, source: "LRCLIB") }
        let plain = (record.plainLyrics ?? "").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .enumerated().map { MusicLyricLine(id: $0.offset, start: nil, end: nil, text: $0.element) }
        return plain.isEmpty ? nil : MusicLyrics(lines: plain, source: "LRCLIB")
    }

    struct VibeRecording: Equatable, Sendable {
        var id: String
        var title: String
        var artist: String
        var duration: TimeInterval
    }

    private struct LRCRecord: Decodable {
        var trackName: String
        var artistName: String
        var duration: Double
        var syncedLyrics: String?
        var plainLyrics: String?
        var instrumental: Bool?
    }
}
