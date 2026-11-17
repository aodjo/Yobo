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
     * The production editor remains mounted while the glow settles. Late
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
     * Verifies that a final recognition result sends exactly one complete question.
     *
     * Final events without speech must not send saved drafts. Duplicate callbacks
     * after submission cannot create another request or overwrite the answer.
     *
     * @async
     * @returns {Void} No value; XCTest reports missing or duplicate AI requests.
     * @throws {Error} The asynchronous test wait is interrupted.
     * @example
     * swift test --filter testFinalSpeechAutomaticallySubmitsOnce
     */
    @MainActor func testFinalSpeechAutomaticallySubmitsOnce() async throws {
        let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let voice = TestVoiceInput()
        let client = VoiceAIClient()
        let model = YoboModel(defaults: defaults, aiClient: client, voiceInput: voice)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.expanded = true
        model.aiDraft = "기존 초안"
        model.beginVoiceInput()
        voice.onFinished?()
        XCTAssertFalse(model.isAskingAI)
        voice.onTranscript?("오늘")
        voice.onTranscript?("오늘 날씨 알려줘")
        voice.onFinished?()
        XCTAssertTrue(model.isAskingAI)
        XCTAssertFalse(voice.capturing)
        voice.onFinished?()
        voice.onTranscript?("늦은 결과")
        try await Task.sleep(for: .milliseconds(80))
        let requests = await client.questions
        XCTAssertEqual(requests, ["기존 초안 오늘 날씨 알려줘"])
        XCTAssertEqual(model.aiAnswer, "음성 질문을 받았습니다.")
        XCTAssertTrue(model.aiAnswerPresented)
        XCTAssertTrue(model.aiDraft.isEmpty)
    }

    /**
     * Verifies automatic submission after silence without a recognizer final event.
     *
     * Continuing audio extends the deadline, and repeated identical partial
     * results do not indefinitely postpone a completed utterance.
     *
     * @async
     * @returns {Void} No value; XCTest reports premature or missing submission.
     * @throws {Error} The asynchronous test wait is interrupted.
     * @example
     * swift test --filter testSilenceAutomaticallySubmitsAfterSpeech
     */
    @MainActor func testSilenceAutomaticallySubmitsAfterSpeech() async throws {
        let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let voice = TestVoiceInput()
        let client = VoiceAIClient()
        let model = YoboModel(defaults: defaults, aiClient: client, voiceInput: voice)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.expanded = true
        model.beginVoiceInput()
        voice.onLevel?(1)
        voice.onTranscript?("  ")
        try await Task.sleep(for: .milliseconds(1500))
        let silentQuestions = await client.questions
        XCTAssertTrue(silentQuestions.isEmpty)
        voice.onTranscript?("일정 알려줘")
        try await Task.sleep(for: .milliseconds(1000))
        voice.onLevel?(0.8)
        voice.onLevel?(0)
        try await Task.sleep(for: .milliseconds(600))
        let prematureQuestions = await client.questions
        XCTAssertTrue(prematureQuestions.isEmpty)
        voice.onTranscript?("일정 알려줘")
        try await Task.sleep(for: .milliseconds(1000))
        let questions = await client.questions
        XCTAssertEqual(questions, ["일정 알려줘"])
        XCTAssertFalse(voice.capturing)
    }

    /**
     * Verifies that leaving dictation cancels a pending automatic submission.
     *
     * Keyboard edits, closing, and capture failures retain the recognized text
     * without sending it later, even if a stale final callback follows.
     *
     * @async
     * @returns {Void} No value; XCTest reports unintended background requests.
     * @throws {Error} The asynchronous test wait is interrupted.
     * @example
     * swift test --filter testLeavingVoiceCancelsAutomaticSubmission
     */
    @MainActor func testLeavingVoiceCancelsAutomaticSubmission() async throws {
        for action in ["typing", "closing", "failure"] {
            let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            let voice = TestVoiceInput()
            let client = VoiceAIClient()
            let model = YoboModel(defaults: defaults, aiClient: client, voiceInput: voice)
            defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
            model.expanded = true
            model.beginVoiceInput()
            voice.onTranscript?("보존할 말")
            switch action {
            case "typing": model.beginComposing(); model.aiDraft += " 수정"
            case "closing": model.expanded = false
            default: voice.onState?(.unavailable)
            }
            voice.onFinished?()
            try await Task.sleep(for: .milliseconds(1550))
            let questions = await client.questions
            XCTAssertTrue(questions.isEmpty, action)
            XCTAssertEqual(model.aiDraft, action == "typing" ? "보존할 말 수정" : "보존할 말")
        }
    }

    /**
     * Verifies that the saved microphone preference blocks every capture entry.
     *
     * Existing installations retain voice input by default. Opting out survives
     * model recreation and leaves normal keyboard submission available.
     *
     * @async
     * @returns {Void} No value; XCTest reports unintended capture or lost preferences.
     * @throws {Error} The asynchronous reply wait is interrupted.
     * @example
     * swift test --filter testMicrophonePreferencePersistsAndAllowsKeyboardInput
     */
    @MainActor func testMicrophonePreferencePersistsAndAllowsKeyboardInput() async throws {
        let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let initial = YoboModel(defaults: defaults, voiceInput: TestVoiceInput())
        XCTAssertTrue(initial.voiceInputEnabled)
        initial.voiceInputEnabled = false
        initial.shutdown()
        let voice = TestVoiceInput()
        let client = VoiceAIClient()
        let model = YoboModel(defaults: defaults, aiClient: client, voiceInput: voice)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(model.voiceInputEnabled)
        model.expanded = true
        model.prepareVoiceInput(startListening: false)
        model.prepareVoiceInput(startListening: true)
        model.beginVoiceInput()
        XCTAssertEqual(voice.starts, 0)
        XCTAssertFalse(model.voicePresented)
        model.beginComposing()
        model.aiDraft = "키보드 질문"
        model.submitAIQuestion()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(model.aiAnswer, "음성 질문을 받았습니다.")
        XCTAssertEqual(voice.starts, 0)
        model.voiceInputEnabled = true
        XCTAssertEqual(voice.starts, 0)
        model.beginVoiceInput()
        XCTAssertTrue(voice.capturing)
    }

    /**
     * Verifies that disabling the microphone stops an utterance without sending it.
     *
     * Recognized words become an editable draft, queued final events are ignored,
     * and the silence deadline cannot submit after the preference changes.
     *
     * @async
     * @returns {Void} No value; XCTest reports continued capture or automatic sends.
     * @throws {Error} The asynchronous silence wait is interrupted.
     * @example
     * swift test --filter testDisablingMicrophoneCancelsSpeechAndKeepsDraft
     */
    @MainActor func testDisablingMicrophoneCancelsSpeechAndKeepsDraft() async throws {
        let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let voice = TestVoiceInput()
        let client = VoiceAIClient()
        let model = YoboModel(defaults: defaults, aiClient: client, voiceInput: voice)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        model.expanded = true
        model.beginVoiceInput()
        voice.onTranscript?("수정할 문장")
        model.voiceInputEnabled = false
        XCTAssertFalse(voice.capturing)
        XCTAssertFalse(model.voicePresented)
        XCTAssertTrue(model.composing)
        XCTAssertEqual(model.aiDraft, "수정할 문장")
        XCTAssertEqual(model.voiceLevel, 0)
        voice.onFinished?()
        voice.onTranscript?("늦은 인식 결과")
        try await Task.sleep(for: .milliseconds(1550))
        let questions = await client.questions
        XCTAssertTrue(questions.isEmpty)
        XCTAssertEqual(model.aiDraft, "수정할 문장")
    }

    /**
     * Verifies that disabling voice releases permission-dialog dismissal protection.
     *
     * Re-enabling the preference does not resume a cancelled permission request
     * or start recording while the user is still in settings.
     *
     * @returns {Void} No value; XCTest reports stuck permission or capture state.
     * @example
     * swift test --filter testMicrophonePreferenceCancelsPendingPermission
     */
    @MainActor func testMicrophonePreferenceCancelsPendingPermission() {
        let suite = "dev.aodjo.Yobo.voice-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let voice = TestVoiceInput(startState: .requestingPermission)
        let model = YoboModel(defaults: defaults, voiceInput: voice)
        defer { model.shutdown(); defaults.removePersistentDomain(forName: suite) }
        var protected: [Bool] = []
        model.onSuspendCollapse = { protected.append($0) }
        model.expanded = true
        model.beginVoiceInput()
        XCTAssertEqual(protected, [true])
        model.voiceInputEnabled = false
        XCTAssertEqual(protected, [true, false])
        XCTAssertEqual(model.voiceState, .idle)
        XCTAssertFalse(model.voicePresented)
        model.voiceInputEnabled = true
        XCTAssertEqual(voice.starts, 1)
        XCTAssertFalse(voice.capturing)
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

private actor VoiceAIClient: AIResponding {
    private(set) var questions: [String] = []

    /**
     * Records automatic voice submissions without using a live AI account.
     *
     * @async
     * @param {AIMessage[]} conversation - The submitted conversation.
     * @returns {String} A fixed reply for observing the production request lifecycle.
     * @example
     * let reply = await client.answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async -> String {
        questions.append(conversation.last?.content ?? "")
        return "음성 질문을 받았습니다."
    }
}

@MainActor
private final class TestVoiceInput: VoiceInputProviding {
    var onState: ((VoiceInputState) -> Void)?
    var onLevel: ((Double) -> Void)?
    var onTranscript: ((String) -> Void)?
    var onFinished: (() -> Void)?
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
