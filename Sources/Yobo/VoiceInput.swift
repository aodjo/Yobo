import AVFoundation
import AppKit
import Foundation
import Speech

enum VoiceInputState: Equatable {
    case idle, requestingPermission, listening, microphoneDenied, speechDenied, unavailable

    var message: String? {
        switch self {
        case .microphoneDenied: return "마이크 접근을 허용해 주세요."
        case .speechDenied: return "음성 인식 접근을 허용해 주세요."
        case .unavailable: return "음성 입력을 사용할 수 없습니다. 다시 시도해 주세요."
        case .requestingPermission: return "마이크·음성 인식 권한을 확인해 주세요."
        case .idle, .listening: return nil
        }
    }
}

@MainActor
protocol VoiceInputProviding: AnyObject {
    var onState: ((VoiceInputState) -> Void)? { get set }
    var onLevel: ((Double) -> Void)? { get set }
    var onTranscript: ((String) -> Void)? { get set }
    var onFinished: (() -> Void)? { get set }

    /**
     * Starts a user-requested microphone and recognition session.
     *
     * @returns {Void} No value; permission and capture results arrive through callbacks.
     * @example
     * voice.start()
     */
    func start()

    /**
     * Stops capture and invalidates callbacks from the previous session.
     *
     * @returns {Void} No value; captured audio is not saved to a file.
     * @example
     * voice.stop()
     */
    func stop()
}

@MainActor
final class VoiceInput: VoiceInputProviding {
    var onState: ((VoiceInputState) -> Void)?
    var onLevel: ((Double) -> Void)?
    var onTranscript: ((String) -> Void)?
    var onFinished: (() -> Void)?
    private var engine: AVAudioEngine?
    private var recognition: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var authorization: Task<Void, Never>?
    private var session: UUID?

    /**
     * Requests native permissions and starts capture only for the current session.
     *
     * Permission dialogs are shown only after an explicit voice action. Cancelling
     * or typing during authorization prevents a later grant from starting capture.
     *
     * @returns {Void} No value; state changes are delivered on the main actor.
     * @example
     * voice.start()
     */
    func start() {
        stop()
        let identifier = UUID()
        session = identifier
        onState?(.requestingPermission)
        authorization = Task { [weak self] in
            let microphone = await Self.microphonePermission()
            guard let self, self.session == identifier, !Task.isCancelled else { return }
            guard microphone else { self.session = nil; self.onState?(.microphoneDenied); return }
            let speech = await Self.speechPermission()
            guard self.session == identifier, !Task.isCancelled else { return }
            guard speech else { self.session = nil; self.onState?(.speechDenied); return }
            for _ in 0..<20 {
                guard self.session == identifier, !Task.isCancelled else { return }
                if NSApp.isActive { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard self.session == identifier, !Task.isCancelled else { return }
            self.authorization = nil
            self.startCapture(session: identifier)
        }
    }

    /**
     * Stops the audio engine and cancels provisional speech recognition.
     *
     * The session identifier is cleared before cancellation so queued transcripts
     * cannot overwrite text entered after switching to the keyboard.
     *
     * @returns {Void} No value; all microphone activity ends synchronously.
     * @example
     * voice.stop()
     */
    func stop() {
        session = nil
        authorization?.cancel()
        authorization = nil
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil
        request?.endAudio()
        request = nil
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        onLevel?(0)
        onState?(.idle)
    }

    /**
     * Connects real microphone samples to Apple speech recognition and level metering.
     *
     * Invalid or disconnected input devices are rejected before installing a tap.
     * On-device recognition is preferred when the selected recognizer supports it.
     *
     * @param {UUID} identifier - The capture session allowed to publish results.
     * @returns {Void} No value; capture failures become an unavailable state.
     * @example
     * startCapture(session: identifier)
     */
    private func startCapture(session identifier: UUID) {
        guard NSApp.isActive else { stop(); return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR")), recognizer.isAvailable else {
            session = nil
            onState?(.unavailable)
            return
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            session = nil
            onState?(.unavailable)
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.engine = engine
        self.request = request
        self.recognizer = recognizer
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let transcript = result?.bestTranscription.formattedString
            let finished = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self, self.session == identifier else { return }
                if let transcript, !transcript.isEmpty { self.onTranscript?(transcript) }
                if finished && !failed { self.onFinished?() }
                guard self.session == identifier else { return }
                if finished || failed {
                    self.stop()
                    if failed && transcript == nil { self.onState?(.unavailable) }
                }
            }
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = Self.level(of: buffer)
            Task { @MainActor [weak self] in
                guard let self, self.session == identifier else { return }
                self.onLevel?(level)
            }
        }
        do {
            engine.prepare()
            try engine.start()
            onState?(.listening)
        } catch {
            stop()
            onState?(.unavailable)
        }
    }

    /**
     * Converts actual microphone energy into a bounded glow amplitude.
     *
     * The decibel floor suppresses quiet device noise. Empty, silent, and invalid
     * samples produce zero rather than non-finite geometry in the glow.
     *
     * @param {AVAudioPCMBuffer} buffer - A real input tap's PCM samples.
     * @returns {Double} A normalized amplitude between zero and one.
     * @example
     * let amplitude = VoiceInput.level(of: buffer)
     */
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard buffer.frameLength > 0, let channel = buffer.floatChannelData?.pointee else { return 0 }
        var energy: Double = 0
        for index in 0..<Int(buffer.frameLength) {
            let value = Double(channel[index * buffer.stride])
            if value.isFinite { energy += value * value }
        }
        let rms = sqrt(energy / Double(buffer.frameLength))
        let decibels = 20 * log10(max(rms, 0.000_01))
        return max(0, min(1, (decibels + 60) / 50))
    }

    /**
     * Requests microphone access only when the system has not recorded a decision.
     *
     * @async
     * @returns {Bool} Whether microphone capture is authorized.
     * @example
     * let allowed = await microphonePermission()
     */
    private static func microphonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
            }
        default: return false
        }
    }

    /**
     * Requests the system's speech-recognition permission at the point of use.
     *
     * @async
     * @returns {Bool} Whether speech recognition is authorized.
     * @example
     * let allowed = await speechPermission()
     */
    private static func speechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
}
