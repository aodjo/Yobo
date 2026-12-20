import AppKit
import XCTest
@testable import Yobo

final class MusicTests: XCTestCase {
    /**
     * Verifies native first-key delivery from music Home without pre-focusing a draft.
     *
     * Music layout and controls can leave the panel as its first responder. The
     * original key must still reveal the composer, retain the first character,
     * and submit on Return without sending real AI requests or controlling players.
     * A file preview must continue to suppress the same keyboard receiver.
     *
     * @async
     * @returns {Void} No value; XCTest reports lost keys or a missing reply.
     * @throws {Error} Native event construction or fixture waiting fails.
     * @example
     * swift test --filter testMusicHomeRoutesFirstKeyAndSubmits
     */
    @MainActor func testMusicHomeRoutesFirstKeyAndSubmits() async throws {
        _ = NSApplication.shared
        let suite = "dev.aodjo.Yobo.music-native-input.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let provider = FixtureMusicProvider()
        await provider.setSnapshot(MusicSnapshot(player: .spotify, track: fixtureTrack("keyboard"), playing: true))
        let model = YoboModel(defaults: defaults, aiClient: MusicHomeReplyClient(),
                              musicStore: MusicStore(provider: provider, lyricProvider: FixtureLyricsProvider()))
        let window = IslandPanel(contentRect: NSRect(x: -10000, y: -10000, width: 624, height: 248),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close(); model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        let canvas = IslandCanvas(model: model)
        window.contentView = canvas
        canvas.setIslandSize(model.expandedSize)
        model.expanded = true
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(window.isKeyWindow)
        XCTAssertTrue(model.homeShowsMusic)
        XCTAssertTrue(window.makeFirstResponder(window))
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                               timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                               characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        model.beginFileDragPreview()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(window.makeFirstResponder(window))
        window.sendEvent(key)
        XCTAssertEqual(model.aiDraft, "")
        XCTAssertEqual(model.selected, .dropfile)
        model.endFileDragPreview()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(window.makeFirstResponder(window))
        window.sendEvent(key)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(model.aiDraft, "a")
        XCTAssertTrue(model.composing)
        XCTAssertFalse(model.homeShowsMusic)
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                 timestamp: 0.1, windowNumber: window.windowNumber, context: nil,
                                                 characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        window.sendEvent(enter)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(model.aiQuestion, "a")
        XCTAssertEqual(model.aiAnswer, "Music home reply")
        XCTAssertTrue(model.aiAnswerPresented)
    }

    /**
     * Verifies source priority and playback projection without controlling real apps.
     *
     * A playing source wins over a paused one; explicit selection remains stable.
     * Invalid positions cannot propagate NaN into progress or lyric geometry.
     *
     * @returns {Void} No value; XCTest reports incorrect source or timing behavior.
     * @example
     * swift test --filter testMusicSourceSelectionAndPlaybackClock
     */
    func testMusicSourceSelectionAndPlaybackClock() {
        let now = Date()
        let track = MusicTrack(id: "a", title: "Track", artist: "Artist", album: "Album", duration: 100)
        let apple = MusicSnapshot(player: .appleMusic, track: track, playing: false, position: 20, observedAt: now)
        let spotify = MusicSnapshot(player: .spotify, track: track, playing: true, position: 95, observedAt: now)
        XCTAssertEqual(MusicSnapshot.choose([apple, spotify], current: .appleMusic, preferred: nil)?.player, .spotify)
        XCTAssertEqual(MusicSnapshot.choose([apple, spotify], current: nil, preferred: .appleMusic)?.player, .appleMusic)
        XCTAssertEqual(apple.position(at: now.addingTimeInterval(10)), 20)
        XCTAssertEqual(spotify.position(at: now.addingTimeInterval(10)), 100)
        var invalid = spotify
        invalid.position = .nan
        XCTAssertEqual(invalid.position(at: now), 0)
        XCTAssertNil(MusicSnapshot.choose([MusicSnapshot(player: .spotify, access: .notRunning)], current: .spotify, preferred: .spotify))
    }

    /**
     * Verifies LRC offsets, repeated timestamps, and explicit instrumental gaps.
     *
     * Empty timestamped entries end the preceding line without becoming visible
     * lyrics. The final highlight also ends at the recording's duration.
     *
     * @returns {Void} No value; XCTest reports shifted or fabricated lyric timing.
     * @example
     * swift test --filter testLRCParsingPreservesOffsetsAndGaps
     */
    func testLRCParsingPreservesOffsetsAndGaps() {
        let lines = MusicLyricsClient.parseLRC("[offset:500]\n[00:01.00]First\n[00:02.00]\n[00:03.00][00:04.00]Repeat\n[00:99.00]Invalid", duration: 10)
        XCTAssertEqual(lines.map(\.text), ["First", "Repeat", "Repeat"])
        XCTAssertEqual(lines.map(\.start), [1.5, 3.5, 4.5])
        XCTAssertEqual(lines.map(\.end), [2.5, 4.5, 10])
        let lyrics = MusicLyrics(lines: lines, source: "fixture")
        XCTAssertEqual([0, 1.5, 2.5, 3.6, 4.6, 10, 2].map { lyrics.focusIndex(at: $0) }, [0, 0, 0, 1, 2, 2, 0])
        XCTAssertNil(lyrics.activeIndex(at: 0))
        XCTAssertEqual(lyrics.activeIndex(at: 1.5), 0)
        XCTAssertNil(lyrics.activeIndex(at: 2.5))
        XCTAssertEqual(lyrics.activeIndex(at: 4.6), 2)
        XCTAssertNil(lyrics.activeIndex(at: 10))
        let plain = MusicLyrics(lines: [MusicLyricLine(id: 0, start: nil, end: nil, text: "Untimed")], source: "fixture")
        XCTAssertFalse(plain.synchronized)
        XCTAssertNil(plain.activeIndex(at: 20))
        XCTAssertNil(plain.focusIndex(at: 20))
    }

    /**
     * Verifies that VIBE blank lines never shift text onto another timestamp.
     *
     * Default-language text is preferred over translations. A mismatched provider
     * response must be rejected rather than displaying an incorrect alignment.
     *
     * @returns {Void} No value; XCTest reports corrupt line alignment.
     * @throws {Error} The fixture cannot be parsed as XML.
     * @example
     * swift test --filter testVibeParallelArraysAndRecordingMatching
     */
    func testVibeParallelArraysAndRecordingMatching() throws {
        let xml = """
        <response><hasSyncLyric>true</hasSyncLyric><syncLyric>
        <startTimeIndex><startTimeIndex>0</startTimeIndex><startTimeIndex>2</startTimeIndex><startTimeIndex>4</startTimeIndex></startTimeIndex>
        <endTimeIndex><endTimeIndex>1</endTimeIndex><endTimeIndex>3</endTimeIndex><endTimeIndex>5</endTimeIndex></endTimeIndex>
        <contents><contents><languageType>default</languageType><text><text>First</text><text></text><text>Last</text></text></contents></contents>
        </syncLyric></response>
        """
        let lyrics = try XCTUnwrap(MusicLyricsClient.parseVibe(Data(xml.utf8)))
        XCTAssertEqual(lyrics.lines.map(\.text), ["First", "Last"])
        XCTAssertEqual(lyrics.lines.map(\.start), [0, 4])
        XCTAssertNil(lyrics.activeIndex(at: 3))
        let broken = xml.replacingOccurrences(of: "<text></text>", with: "")
        XCTAssertNil(try MusicLyricsClient.parseVibe(Data(broken.utf8)))
        let track = MusicTrack(id: "a", title: "제목", artist: "가수 (Artist)", album: "Album", duration: 180)
        XCTAssertTrue(MusicLyricsClient.matches(title: "제목", artist: "가수", duration: 181, track: track))
        XCTAssertFalse(MusicLyricsClient.matches(title: "다른 제목", artist: "가수", duration: 180, track: track))
        XCTAssertFalse(MusicLyricsClient.matches(title: "제목", artist: "다른 가수", duration: 240, track: track))
    }

    /**
     * Compiles production scripts against the installed player dictionaries.
     *
     * Compilation sends no playback command and does not execute Apple events.
     * Optional players that are not installed are skipped.
     *
     * @returns {Void} No value; XCTest reports invalid native scripting terminology.
     * @example
     * swift test --filter testNativePlayerScriptsCompileWithoutExecution
     */
    @MainActor func testNativePlayerScriptsCompileWithoutExecution() {
        for player in MusicPlayer.allCases {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) != nil else { continue }
            let sources = [MusicBridge.snapshotScript(for: player)] + [MusicCommand.previous, .togglePlayback, .next].map {
                MusicBridge.commandScript($0, player: player)
            }
            for source in sources {
                let script = NSAppleScript(source: source)!
                var error: NSDictionary?
                XCTAssertTrue(script.compileAndReturnError(&error), "\(player.title): \(String(describing: error))")
            }
        }
    }

    /**
     * Verifies dormant construction and correctly targeted direct playback observation.
     *
     * Construction stays dormant. Direct observations follow the playing source,
     * and duplicate presses cannot enqueue more than one transport action.
     *
     * @async
     * @returns {Void} No value; XCTest reports unsolicited access or wrong-player control.
     * @throws {Error} The asynchronous fixture wait is interrupted.
     * @example
     * swift test --filter testMusicObservationAndCommandTargeting
     */
    @MainActor func testMusicObservationAndCommandTargeting() async throws {
        let provider = FixtureMusicProvider()
        let lyricProvider = FixtureLyricsProvider()
        let store = MusicStore(provider: provider, lyricProvider: lyricProvider)
        defer { store.stop() }
        let initialRequests = await provider.requests
        XCTAssertTrue(initialRequests.isEmpty)
        await provider.setSnapshot(MusicSnapshot(player: .appleMusic, track: fixtureTrack("apple")))
        await provider.setSnapshot(MusicSnapshot(player: .spotify, track: fixtureTrack("spotify"), playing: true))
        store.start()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(store.current?.player, .spotify)
        store.perform(.next)
        store.perform(.next)
        try await Task.sleep(for: .milliseconds(80))
        let commands = await provider.commands
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(commands.first?.0, .next)
        XCTAssertEqual(commands.first?.1, .spotify)
        let requests = await provider.requests
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(Array(requests.suffix(2)), MusicPlayer.allCases)
        store.stop()
        let count = await provider.requests.count
        try await Task.sleep(for: .milliseconds(100))
        let after = await provider.requests.count
        XCTAssertEqual(after, count)
    }

    /**
     * Verifies that automatic first-use access protects its native permission dialog.
     *
     * No application-level connection action is required. Hiding the view releases
     * protection, and a cancelled callback cannot restore stale authorization state.
     *
     * @async
     * @returns {Void} No value; XCTest reports a stuck or unprotected authorization.
     * @throws {Error} The asynchronous fixture wait is interrupted.
     * @example
     * swift test --filter testAutomaticMusicAuthorizationProtectsPermissionDialog
     */
    @MainActor func testAutomaticMusicAuthorizationProtectsPermissionDialog() async throws {
        let provider = FixtureMusicProvider(authorizationDelay: .milliseconds(100))
        await provider.setSnapshot(MusicSnapshot(player: .spotify, access: .denied))
        let store = MusicStore(provider: provider, lyricProvider: FixtureLyricsProvider())
        defer { store.stop() }
        var protection: [Bool] = []
        store.onAuthorizationPending = { protection.append($0) }
        store.start()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(protection.last, true)
        XCTAssertEqual(store.authorizing, .spotify)
        store.stop()
        XCTAssertEqual(protection.last, false)
        let stopped = protection
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertNil(store.authorizing)
        XCTAssertEqual(protection, stopped)
        let requests = await provider.requests
        XCTAssertEqual(requests, MusicPlayer.allCases)
    }

    /**
     * Verifies that model visibility starts native observation without mounting a view.
     *
     * Music remains dormant while collapsed, starts whenever an expanded island
     * selects Music, and stops when another utility is selected. Reopening resumes
     * observation without relying on SwiftUI appearance callbacks.
     *
     * @async
     * @returns {Void} No value; XCTest reports missing observations or background polling.
     * @throws {Error} The asynchronous lifecycle wait is interrupted.
     * @example
     * swift test --filter testMusicObservationFollowsModelVisibility
     */
    @MainActor func testMusicObservationFollowsModelVisibility() async throws {
        let suite = "dev.aodjo.Yobo.music-lifecycle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let provider = FixtureMusicProvider()
        await provider.setSnapshot(MusicSnapshot(player: .spotify, track: fixtureTrack("visible"), playing: true))
        let store = MusicStore(provider: provider, lyricProvider: FixtureLyricsProvider())
        let model = YoboModel(defaults: defaults, musicStore: store)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.select(.music)
        try await Task.sleep(for: .milliseconds(30))
        let dormant = await provider.requests
        XCTAssertTrue(dormant.isEmpty)
        XCTAssertFalse(store.hasLoaded)
        model.expanded = true
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(store.hasLoaded)
        XCTAssertEqual(store.current?.track?.id, "visible")
        model.expanded = false
        let stopped = await provider.requests.count
        try await Task.sleep(for: .milliseconds(800))
        let hidden = await provider.requests.count
        XCTAssertEqual(hidden, stopped)
        model.expanded = true
        try await Task.sleep(for: .milliseconds(80))
        let reopened = await provider.requests.count
        XCTAssertGreaterThan(reopened, hidden)
        model.select(.notes)
        let home = await provider.requests.count
        try await Task.sleep(for: .milliseconds(800))
        let afterHome = await provider.requests.count
        XCTAssertEqual(afterHome, home)
    }

    /**
     * Verifies automatic Home music without replacing drafts or the saved utility.
     *
     * Playing music appears on an idle Home, pausing retains its controls, and
     * typing immediately restores the composer. Other tasks remain authoritative.
     *
     * @async
     * @returns {Void} No value; XCTest reports a forced task switch or missing music.
     * @throws {Error} The asynchronous observation wait is interrupted.
     * @example
     * swift test --filter testIdleHomeShowsMusicAndTypingKeepsPriority
     */
    @MainActor func testIdleHomeShowsMusicAndTypingKeepsPriority() async throws {
        let suite = "dev.aodjo.Yobo.ambient-music.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let provider = FixtureMusicProvider()
        var snapshot = MusicSnapshot(player: .spotify, track: fixtureTrack("ambient"), playing: true)
        await provider.setSnapshot(snapshot)
        let store = MusicStore(provider: provider, lyricProvider: FixtureLyricsProvider())
        let model = YoboModel(defaults: defaults, musicStore: store)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.expanded = true
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(model.selected, .home)
        XCTAssertTrue(model.homeShowsMusic)
        XCTAssertEqual(model.expandedSize.height, Utility.music.height)
        model.toggleUtility(.focus)
        XCTAssertFalse(model.homeShowsMusic)
        model.toggleUtility(.focus)
        for _ in 0..<100 where !store.hasLoaded {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(store.hasLoaded)
        XCTAssertTrue(model.homeShowsMusic)
        snapshot.playing = false
        await provider.setSnapshot(snapshot)
        await store.refresh()
        XCTAssertEqual(store.current?.playing, false)
        XCTAssertTrue(model.homeShowsMusic)
        model.beginComposing()
        model.finishEmptyDraft()
        XCTAssertTrue(model.homeShowsMusic)
        model.toggleUtility(.music)
        model.beginComposing()
        model.finishEmptyDraft()
        XCTAssertEqual(model.selected, .music)
        model.toggleUtility(.music)
        model.beginComposing()
        model.aiDraft = "작성 중인 질문"
        XCTAssertFalse(model.homeShowsMusic)
        model.expanded = false
        model.expanded = true
        XCTAssertTrue(model.composing)
        XCTAssertEqual(model.aiDraft, "작성 중인 질문")
        model.note = "이어 쓸 메모"
        model.select(.notes)
        model.expanded = false
        model.expanded = true
        XCTAssertEqual(model.selected, .notes)
        XCTAssertEqual(model.note, "이어 쓸 메모")
        XCTAssertFalse(model.homeShowsMusic)
        model.toggleUtility(.notes)
        XCTAssertEqual(model.selected, .home)
        XCTAssertFalse(model.composing)
        XCTAssertFalse(model.homeShowsMusic)
        XCTAssertEqual(model.note, "이어 쓸 메모")
        XCTAssertEqual(model.aiDraft, "작성 중인 질문")
        model.toggleAIHistory()
        model.toggleUtility(.dropfile)
        XCTAssertFalse(model.aiHistoryPresented)
        model.toggleAIHistory()
        XCTAssertTrue(model.aiHistoryPresented)
        model.returnToIdleHome()
        XCTAssertFalse(model.aiHistoryPresented)
        XCTAssertEqual(model.homeHeight, Utility.home.height)
        XCTAssertEqual(model.aiDraft, "작성 중인 질문")
    }

    /**
     * Verifies that delayed lyrics from a previous track cannot replace the new song.
     *
     * The old provider deliberately finishes after cancellation, reproducing a
     * network callback that could otherwise attach stale lyrics to a new cover.
     *
     * @async
     * @returns {Void} No value; XCTest reports a stale lyric or source identity.
     * @throws {Error} The asynchronous fixture wait is interrupted.
     * @example
     * swift test --filter testTrackChangesRejectStaleLyrics
     */
    @MainActor func testTrackChangesRejectStaleLyrics() async throws {
        let provider = FixtureMusicProvider()
        let store = MusicStore(provider: provider, lyricProvider: FixtureLyricsProvider())
        defer { store.stop() }
        await provider.setSnapshot(MusicSnapshot(player: .spotify, track: fixtureTrack("slow"), playing: true))
        store.start()
        try await Task.sleep(for: .milliseconds(30))
        await provider.setSnapshot(MusicSnapshot(player: .spotify, track: fixtureTrack("new"), playing: true))
        await store.refresh()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.current?.track?.id, "new")
        XCTAssertEqual(store.lyrics?.lines.first?.text, "Lyric new")
        store.stop()
        store.start()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(store.lyrics?.lines.first?.text, "Lyric new")
    }

    /**
     * Verifies exact-miss fallback, plain lyrics, and a real identifying User-Agent.
     *
     * The URL transport is isolated from the network. A wrong recording is
     * included alongside the match to ensure catalogue search is validated.
     *
     * @async
     * @returns {Void} No value; XCTest reports missing fallback or fabricated timing.
     * @throws {Error} The asynchronous provider lookup fails unexpectedly.
     * @example
     * swift test --filter testLyricNetworkFallbackAndPlainText
     */
    func testLyricNetworkFallbackAndPlainText() async throws {
        FixtureLyricsURLProtocol.reset(rateLimited: false)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureLyricsURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = MusicLyricsClient(session: session)
        let lyrics = await client.lyrics(for: fixtureTrack("network"))
        XCTAssertEqual(lyrics?.lines.map(\.text), ["A plain line", "Another line"])
        XCTAssertFalse(lyrics?.synchronized ?? true)
        let requests = FixtureLyricsURLProtocol.recordedRequests()
        XCTAssertEqual(requests.count, 3)
        XCTAssertTrue(requests.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent")?.contains("Yobo") == true })
    }

    /**
     * Verifies that provider throttling prevents both fallback and immediate retries.
     *
     * A Retry-After response blocks subsequent requests to that host while the
     * other provider remains independently usable.
     *
     * @async
     * @returns {Void} No value; XCTest reports a request sent during the cooldown.
     * @example
     * swift test --filter testLyricProviderRetryAfterIsHonored
     */
    func testLyricProviderRetryAfterIsHonored() async {
        FixtureLyricsURLProtocol.reset(rateLimited: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureLyricsURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = MusicLyricsClient(session: session)
        let track = fixtureTrack("limited")
        let first = await client.lyrics(for: track)
        let second = await client.lyrics(for: track)
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertEqual(FixtureLyricsURLProtocol.recordedRequests().filter { $0.url?.host == "lrclib.net" }.count, 1)
    }

    /**
     * Builds isolated metadata shared by lifecycle and provider tests.
     *
     * @param {String} identifier - The test recording identity.
     * @returns {MusicTrack} A recording with predictable title and duration.
     * @example
     * let track = fixtureTrack("new")
     */
    private func fixtureTrack(_ identifier: String) -> MusicTrack {
        MusicTrack(id: identifier, title: "Track", artist: "Artist", album: "Album", duration: 180)
    }
}

private struct MusicHomeReplyClient: AIResponding {
    /**
     * Supplies an isolated reply for the native music-to-composer transition.
     *
     * @async
     * @param {AIMessage[]} conversation - The submitted test messages.
     * @returns {String} A deterministic reply without invoking a logged-in provider.
     * @example
     * let reply = try await client.answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String { "Music home reply" }
}

private actor FixtureMusicProvider: MusicProviding {
    private var snapshots: [MusicPlayer: MusicSnapshot] = [:]
    private let authorizationDelay: Duration
    private(set) var requests: [MusicPlayer] = []
    private var observedPlayers: Set<MusicPlayer> = []
    private(set) var commands: [(MusicCommand, MusicPlayer)] = []

    /**
     * Creates a fixture with optional native-authorization latency.
     *
     * @param {Duration} [authorizationDelay=.zero] - Delay for first-use access to a running source.
     * @example
     * let provider = FixtureMusicProvider(authorizationDelay: .milliseconds(100))
     */
    init(authorizationDelay: Duration = .zero) { self.authorizationDelay = authorizationDelay }

    /**
     * Replaces one fixture observation without launching an application.
     *
     * @param {MusicSnapshot} snapshot - The next observation for this source.
     * @returns {Void} No value; future reads receive the new recording.
     * @example
     * await provider.setSnapshot(snapshot)
     */
    func setSnapshot(_ snapshot: MusicSnapshot) { snapshots[snapshot.player] = snapshot }

    /**
     * Records direct observations and optionally delays the first running source.
     *
     * @async
     * @param {MusicPlayer} player - The requested fixture source.
     * @returns {MusicSnapshot} The current fixture observation or an unavailable source.
     * @example
     * let snapshot = await provider.snapshot(for: .spotify)
     */
    func snapshot(for player: MusicPlayer) async -> MusicSnapshot {
        requests.append(player)
        let snapshot = snapshots[player] ?? MusicSnapshot(player: player, access: .notRunning)
        if snapshot.access != .notRunning && observedPlayers.insert(player).inserted {
            try? await Task.sleep(for: authorizationDelay)
        }
        return snapshot
    }

    /**
     * Records a transport action with its original target source.
     *
     * @async
     * @param {MusicCommand} command - The requested playback command.
     * @param {MusicPlayer} player - The target captured by the store.
     * @returns {Void} No value; no real playback is changed.
     * @throws {Error} The simulated command is cancelled.
     * @example
     * try await provider.perform(.next, on: .spotify)
     */
    func perform(_ command: MusicCommand, on player: MusicPlayer) async throws {
        commands.append((command, player))
        try await Task.sleep(for: .milliseconds(20))
    }

    /**
     * Returns no fabricated cover when the fixture has no artwork.
     *
     * @async
     * @param {MusicSnapshot} snapshot - The recording requesting cover bytes.
     * @returns {Data?} Nil for this artwork-free fixture.
     * @example
     * let data = await provider.artwork(for: snapshot)
     */
    func artwork(for snapshot: MusicSnapshot) async -> Data? { nil }
}

private actor FixtureLyricsProvider: MusicLyricsProviding {
    /**
     * Returns a delayed test lyric even if the requesting task was cancelled.
     *
     * @async
     * @param {MusicTrack} track - The recording whose test line is requested.
     * @returns {MusicLyrics?} One clearly identified test-only lyric line.
     * @example
     * let lyrics = await provider.lyrics(for: track)
     */
    func lyrics(for track: MusicTrack) async -> MusicLyrics? {
        await withCheckedContinuation { continuation in
            Task {
                try? await Task.sleep(for: track.id == "slow" ? .milliseconds(150) : .milliseconds(10))
                continuation.resume(returning: MusicLyrics(lines: [MusicLyricLine(id: 0, start: 0, end: 180, text: "Lyric " + track.id)], source: "fixture"))
            }
        }
    }
}

private final class FixtureLyricsURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var requests: [URLRequest] = []
    private static var limited = false

    /**
     * Resets the isolated HTTP fixture between provider tests.
     *
     * @param {Bool} rateLimited - Whether LRCLIB should return a cooldown response.
     * @returns {Void} No value; prior recorded requests are discarded.
     * @example
     * FixtureLyricsURLProtocol.reset(rateLimited: false)
     */
    static func reset(rateLimited: Bool) {
        lock.lock(); defer { lock.unlock() }
        requests = []
        limited = rateLimited
    }

    /**
     * Returns recorded provider requests under the fixture lock.
     *
     * @returns {URLRequest[]} Requests captured by the current test.
     * @example
     * let requests = FixtureLyricsURLProtocol.recordedRequests()
     */
    static func recordedRequests() -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    /**
     * Intercepts every request made by the isolated lyrics test session.
     *
     * @param {URLRequest} request - The outgoing provider request.
     * @returns {Bool} Always true for the isolated session.
     * @example
     * let intercepted = FixtureLyricsURLProtocol.canInit(with: request)
     */
    override class func canInit(with request: URLRequest) -> Bool { true }

    /**
     * Preserves the provider request for deterministic routing and assertions.
     *
     * @param {URLRequest} request - The outgoing provider request.
     * @returns {URLRequest} The unchanged request.
     * @example
     * let canonical = FixtureLyricsURLProtocol.canonicalRequest(for: request)
     */
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /**
     * Supplies deterministic VIBE misses and LRCLIB fallback or throttle responses.
     *
     * @returns {Void} No value; URLSession receives an ordinary HTTP response.
     * @example
     * protocolInstance.startLoading()
     */
    override func startLoading() {
        Self.lock.lock()
        Self.requests.append(request)
        let limited = Self.limited
        Self.lock.unlock()
        let url = request.url!
        let isVibe = url.host == "apis.naver.com"
        let status = isVibe ? 200 : limited ? 429 : url.lastPathComponent == "get" ? 404 : 200
        let body = isVibe ? "<response/>" : status == 200 ? """
        [{"trackName":"Wrong","artistName":"Artist","duration":180,"plainLyrics":"Wrong recording"},
         {"trackName":"Track","artistName":"Artist","duration":180,"plainLyrics":"A plain line\\nAnother line"}]
        """ : "{}"
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "120"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /**
     * Ends the synchronous fixture request without additional network work.
     *
     * @returns {Void} No value; all fixture data is already delivered synchronously.
     * @example
     * protocolInstance.stopLoading()
     */
    override func stopLoading() {}
}
