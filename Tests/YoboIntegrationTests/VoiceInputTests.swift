import AppKit
import AVFoundation
import XCTest
@testable import Yobo

final class VoiceInputTests: XCTestCase {
    /**
     * Verifies that waveform amplitude comes from actual sample energy.
     *
     * Silent and invalid buffers must remain at zero, while clipping input must
     * produce a finite bounded value suitable for drawing.
     *
     * @returns {Void} No value; XCTest reports invalid metering results.
     * @example
     * swift test --filter testAudioMeterUsesRealSampleEnergy
     */
    func testAudioMeterUsesRealSampleEnergy() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 64)!
        buffer.frameLength = 64
        let samples = buffer.floatChannelData!.pointee
        for index in 0..<64 { samples[index] = 0 }
        XCTAssertEqual(VoiceInput.level(of: buffer), 0)
        for index in 0..<64 { samples[index] = 0.1 }
        XCTAssertEqual(VoiceInput.level(of: buffer), 0.8, accuracy: 0.001)
        for index in 0..<64 { samples[index] = .nan }
        XCTAssertEqual(VoiceInput.level(of: buffer), 0)
        for index in 0..<64 { samples[index] = 1 }
        XCTAssertEqual(VoiceInput.level(of: buffer), 1)
    }

    /**
     * Verifies that native typing stops dictation without losing the first character.
     *
     * The production editor remains mounted while the waveform disappears. Late
     * recognition results must not overwrite the user's correction.
     *
     * @returns {Void} No value; XCTest reports lost text or continued capture.
     * @throws {Error} The mounted native editor cannot be found.
     * @example
     * swift test --filter testTypingStopsVoiceAndRetainsTranscription
     */
    @MainActor func testTypingStopsVoiceAndRetainsTranscription() throws {
        _ = NSApplication.shared
        let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let voice = TestVoiceInput()
        let model = YoboModel(defaults: defaults, voiceInput: voice)
        let window = IslandPanel(contentRect: NSRect(x: 0, y: 0, width: 624, height: 240),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let canvas = IslandCanvas(model: model)
        window.contentView = canvas
        defer { window.close(); model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        canvas.setIslandSize(model.expandedSize)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        model.expanded = true
        model.prepareVoiceInput(startListening: true)
        XCTAssertTrue(voice.capturing)
        voice.onLevel?(0.9)
        voice.onTranscript?("안")
        voice.onTranscript?("안녕")
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(model.aiDraft, "안녕")
        XCTAssertGreaterThan(model.voiceLevel, 0)
        let editor = try XCTUnwrap(findEditor(in: canvas))
        XCTAssertTrue(window.makeFirstResponder(editor))
        editor.insertText(" 요보", replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(model.aiDraft, "안녕 요보")
        XCTAssertTrue(model.composing)
        XCTAssertFalse(model.voicePresented)
        XCTAssertFalse(voice.capturing)
        XCTAssertEqual(model.voiceLevel, 0)
        voice.onTranscript?("늦게 도착한 인식 결과")
        voice.onLevel?(1)
        XCTAssertEqual(model.aiDraft, "안녕 요보")
        XCTAssertEqual(model.voiceLevel, 0)
    }

    /**
     * Verifies explicit activation and immediate capture cleanup on utility changes.
     *
     * Automatic presentation must not request microphone access. Closing the
     * island, switching utilities, and losing focus all stop the active service.
     *
     * @returns {Void} No value; XCTest reports unexpected or lingering capture.
     * @example
     * swift test --filter testVoiceCaptureFollowsIslandLifecycle
     */
    @MainActor func testVoiceCaptureFollowsIslandLifecycle() {
        let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let voice = TestVoiceInput()
        let model = YoboModel(defaults: defaults, voiceInput: voice)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.expanded = true
        model.prepareVoiceInput(startListening: false)
        XCTAssertTrue(model.voicePresented)
        XCTAssertEqual(voice.starts, 0)
        model.prepareVoiceInput(startListening: true)
        XCTAssertTrue(voice.capturing)
        voice.onTranscript?("보존할 문장")
        model.select(.focus)
        XCTAssertFalse(voice.capturing)
        XCTAssertEqual(model.aiDraft, "보존할 문장")
        model.select(.home)
        model.beginVoiceInput()
        XCTAssertTrue(voice.capturing)
        voice.onLevel?(1)
        voice.stop()
        XCTAssertEqual(model.voiceLevel, 0)
        model.beginVoiceInput()
        model.expanded = false
        XCTAssertFalse(voice.capturing)
        XCTAssertFalse(model.voicePresented)
        model.expanded = true
        model.prepareVoiceInput(startListening: true)
        model.stopVoiceInput(hide: false)
        XCTAssertFalse(voice.capturing)
        XCTAssertTrue(model.voicePresented)
        XCTAssertEqual(model.voiceState, .idle)
        XCTAssertEqual(model.aiDraft, "보존할 문장")
    }

    /**
     * Verifies cancellation of pending permissions and keyboard fallback after denial.
     *
     * Permission protection must be released when typing replaces voice mode.
     * Denied permissions do not prevent the existing native text workflow.
     *
     * @returns {Void} No value; XCTest reports stuck dismissal or discarded drafts.
     * @example
     * swift test --filter testVoicePermissionDoesNotBlockTyping
     */
    @MainActor func testVoicePermissionDoesNotBlockTyping() {
        let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let voice = TestVoiceInput(startState: .requestingPermission)
        let model = YoboModel(defaults: defaults, voiceInput: voice)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        var protected: [Bool] = []
        model.onSuspendCollapse = { protected.append($0) }
        model.expanded = true
        model.prepareVoiceInput(startListening: true)
        XCTAssertEqual(protected, [true])
        model.beginComposing()
        XCTAssertEqual(protected, [true, false])
        XCTAssertFalse(model.voicePresented)
        voice.startState = .microphoneDenied
        model.beginVoiceInput()
        XCTAssertEqual(model.voiceState, .microphoneDenied)
        XCTAssertNotNil(model.voiceState.message)
        model.beginComposing()
        XCTAssertTrue(model.composing)
        XCTAssertFalse(model.voicePresented)
    }

    /**
     * Finds the production draft editor inside the native island hierarchy.
     *
     * @param {NSView} view - The native subtree to inspect.
     * @returns {AIComposerTextView?} The editor if mounted, otherwise nil.
     * @example
     * let editor = findEditor(in: canvas)
     */
    @MainActor private func findEditor(in view: NSView) -> AIComposerTextView? {
        if let editor = view as? AIComposerTextView { return editor }
        for child in view.subviews {
            if let editor = findEditor(in: child) { return editor }
        }
        return nil
    }
}

@MainActor
private final class TestVoiceInput: VoiceInputProviding {
    var onState: ((VoiceInputState) -> Void)?
    var onLevel: ((Double) -> Void)?
    var onTranscript: ((String) -> Void)?
    var startState: VoiceInputState
    private(set) var starts = 0
    private(set) var capturing = false

    /**
     * Creates a permission-free capture fixture for model and native editor tests.
     *
     * @param {VoiceInputState} [startState=.listening] - The state to publish on start.
     * @example
     * let voice = TestVoiceInput(startState: .microphoneDenied)
     */
    init(startState: VoiceInputState = .listening) { self.startState = startState }

    /**
     * Records an explicit voice start without accessing the real microphone.
     *
     * @returns {Void} No value; the configured test state is published.
     * @example
     * voice.start()
     */
    func start() {
        starts += 1
        capturing = startState == .listening
        onState?(startState)
    }

    /**
     * Ends the fixture session and publishes its idle state.
     *
     * @returns {Void} No value; no audio or permission dialog is created.
     * @example
     * voice.stop()
     */
    func stop() { capturing = false; onLevel?(0); onState?(.idle) }
}
