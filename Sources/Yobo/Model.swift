import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ApplicationServices
import YoboCore

enum Utility: String, CaseIterable {
    case home, dropfile, focus, notes

    var symbol: String {
        switch self {
        case .home: return "house"
        case .dropfile: return "tray.and.arrow.down"
        case .focus: return "timer"
        case .notes: return "note.text"
        }
    }
    var title: String {
        switch self {
        case .home: return "Home"
        case .dropfile: return "Dropfile"
        case .focus: return "Focus"
        case .notes: return "Quick Note"
        }
    }
    var height: CGFloat {
        switch self {
        case .home: return 172
        case .dropfile: return 176
        case .focus: return 172
        case .notes: return 172
        }
    }
}

struct FileReference: Identifiable, Codable {
    let id: UUID
    let bookmark: Data
    let path: String

    /**
     * Creates a durable reference without copying or moving the original item.
     *
     * Security-scoped bookmarks are preferred; ordinary bookmarks support locations
     * that do not allow a security scope in this non-sandboxed developer build.
     *
     * @param {URL} url - The existing file or directory to reference.
     * @throws {Error} A bookmark could not be created.
     * @example
     * let item = try FileReference(url: URL(fileURLWithPath: "/tmp/report.pdf"))
     */
    init(url: URL) throws {
        id = UUID()
        path = url.path
        bookmark = try (try? url.bookmarkData(options: .withSecurityScope))
            ?? url.bookmarkData(options: .minimalBookmark)
    }

    /**
     * Resolves the bookmark to the item's current location.
     *
     * If the original volume is unavailable, the original path is returned so the
     * caller can report a missing file instead of silently dropping the reference.
     *
     * @returns {URL} The resolved URL or the original location.
     * @example
     * let location = item.resolve()
     */
    func resolve() -> URL {
        var stale = false
        return (try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &stale))
            ?? (try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], bookmarkDataIsStale: &stale))
            ?? URL(fileURLWithPath: path)
    }
}

@MainActor
final class YoboModel: ObservableObject {
    static let navigationRevealHeight: CGFloat = 32 /** Additional bottom space revealed for the horizontal utility icons. */
    @Published var expanded = false {
        didSet {
            if !expanded { stopVoiceInput() }
            acknowledgeVisibleAIAnswer()
        }
    }
    @Published var navigationRevealed = false
    @Published var hovered = false
    @Published var selected: Utility {
        didSet {
            defaults.set(selected.rawValue, forKey: "selectedUtility")
            acknowledgeVisibleAIAnswer()
        }
    }
    @Published var items: [FileReference] = []
    @Published var note: String {
        didSet { defaults.set(note, forKey: "quickNote") }
    }
    @Published var aiDraft: String {
        didSet { defaults.set(aiDraft, forKey: "aiDraft") }
    }
    @Published var composing = false
    @Published var aiQuestion = ""
    @Published var aiAnswer = ""
    @Published var aiError: String?
    @Published var isAskingAI = false
    @Published var aiAnswerPresented = false {
        didSet { acknowledgeVisibleAIAnswer() }
    }
    @Published var hasUnreadAIAnswer = false
    @Published private(set) var voicePresented = false
    @Published private(set) var voiceState: VoiceInputState = .idle
    @Published private(set) var voiceLevel: Double = 0
    /**
     * Persists whether Home may start microphone input.
     *
     * Disabling capture also cancels pending speech submissions and preserves
     * recognized words in the keyboard composer. Enabling waits for invocation.
     *
     * @example
     * model.voiceInputEnabled = false
     */
    @Published var voiceInputEnabled: Bool {
        didSet {
            defaults.set(voiceInputEnabled, forKey: "voiceInputEnabled")
            guard !voiceInputEnabled, oldValue != voiceInputEnabled else { return }
            let wasPresented = voicePresented
            stopVoiceInput()
            if wasPresented && !aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                beginComposing()
            }
        }
    }
    @Published var focus: FocusClock
    @Published var now = Date()
    @Published var trusted = AXIsProcessTrusted()
    @Published var toast: String?
    @Published var dragging = false
    @Published var speed: Double {
        didSet { defaults.set(speed, forKey: "motionSpeed") }
    }
    @Published var doubleTapInterval: Double {
        didSet { defaults.set(doubleTapInterval, forKey: "doubleTapInterval") }
    }
    @Published var reduceMotion: Bool {
        didSet { defaults.set(reduceMotion, forKey: "reduceMotion") }
    }
    var notchWidth: CGFloat = 0
    var compactSize = CGSize(width: 128, height: 32)
    var onToggle: (() -> Void)?
    var onRevealForDrop: (() -> Void)?
    var onResize: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onSuspendCollapse: ((Bool) -> Void)?
    private let defaults: UserDefaults
    private let aiClient: any AIResponding
    private let voiceInput: any VoiceInputProviding
    private var voiceBaseDraft = ""
    private var voiceHasTranscript = false
    private var voiceLastActivity = ContinuousClock.now
    private var voiceSubmitTask: Task<Void, Never>?
    private static let voiceActivityThreshold = 0.32 /** Audio louder than approximately -44 dBFS extends the utterance deadline. */
    private static let voiceSilenceInterval: Duration = .milliseconds(1400) /** A short pause ends an utterance while allowing normal pauses between words. */
    private var aiTask: Task<Void, Never>?
    private var aiRequestID: UUID?
    private var aiConversation: [AIMessage] = []
    private var timer: Timer?
    private var toastTask: Task<Void, Never>?
    private var accessedURLs: [URL] = []

    var expandedSize: CGSize {
        CGSize(width: 600, height: selected.height + (navigationRevealed ? Self.navigationRevealHeight : 0))
    }
    var secondsLeft: Int { Int(ceil(focus.secondsLeft(at: now))) }
    var timeLabel: String { String(format: "%02d:%02d", secondsLeft / 60, secondsLeft % 60) }
    var focusProgress: Double { 1 - focus.secondsLeft(at: now) / focus.duration }

    /**
     * Loads the user's utilities and starts a wall-clock-driven timer.
     *
     * Only local preferences and file bookmarks are stored. Timer deadlines remain
     * accurate after display sleep or an application restart.
     * Legacy folder and file collections are merged once, preserving bookmark
     * identities and removing duplicate locations without modifying originals.
     *
     * @param {UserDefaults} [defaults=.standard] - The local preferences store.
     * @param {AIResponding} [aiClient=CodexClient()] - The authenticated AI transport.
     * @param {VoiceInputProviding?} [voiceInput=nil] - A capture service, or nil for native microphone input.
     * @example
     * let model = YoboModel()
     */
    init(defaults: UserDefaults = .standard, aiClient: any AIResponding = CodexClient(), voiceInput: (any VoiceInputProviding)? = nil) {
        self.defaults = defaults
        self.aiClient = aiClient
        self.voiceInput = voiceInput ?? VoiceInput()
        selected = Utility(rawValue: defaults.string(forKey: "selectedUtility") ?? "") ?? .home
        note = defaults.string(forKey: "quickNote") ?? ""
        aiDraft = defaults.string(forKey: "aiDraft") ?? ""
        voiceInputEnabled = defaults.object(forKey: "voiceInputEnabled") as? Bool ?? true
        speed = defaults.object(forKey: "motionSpeed") as? Double ?? 1
        doubleTapInterval = defaults.object(forKey: "doubleTapInterval") as? Double ?? 0.32
        reduceMotion = defaults.bool(forKey: "reduceMotion")
        focus = defaults.data(forKey: "focusClock").flatMap { try? JSONDecoder().decode(FocusClock.self, from: $0) } ?? FocusClock()
        composing = !aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let saved = defaults.data(forKey: "dropfileItems").flatMap { try? JSONDecoder().decode([FileReference].self, from: $0) }
        let oldFolders = defaults.data(forKey: "pinnedFolders").flatMap { try? JSONDecoder().decode([FileReference].self, from: $0) } ?? []
        let oldFiles = defaults.data(forKey: "shelfFiles").flatMap { try? JSONDecoder().decode([FileReference].self, from: $0) } ?? []
        var locations = Set<URL>()
        items = (saved ?? (oldFolders + oldFiles)).filter {
            locations.insert($0.resolve().standardizedFileURL).inserted
        }
        for reference in items {
            let url = reference.resolve()
            if url.startAccessingSecurityScopedResource() { accessedURLs.append(url) }
        }
        saveFiles()
        self.voiceInput.onState = { [weak self] state in self?.receiveVoiceState(state) }
        self.voiceInput.onLevel = { [weak self] level in
            guard let self, self.voicePresented, self.voiceState == .listening else { return }
            self.voiceLevel = self.voiceLevel * 0.65 + min(1, max(0, level.isFinite ? level : 0)) * 0.35
            if level.isFinite && level > Self.voiceActivityThreshold { self.voiceLastActivity = .now }
        }
        self.voiceInput.onTranscript = { [weak self] transcript in
            guard let self, self.expanded, self.selected == .home, self.voicePresented,
                  self.voiceState == .listening, !self.composing,
                  !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let separator = self.voiceBaseDraft.isEmpty || self.voiceBaseDraft.last?.isWhitespace == true ? "" : " "
            let draft = self.voiceBaseDraft + separator + transcript
            if self.aiDraft != draft || !self.voiceHasTranscript { self.voiceLastActivity = .now }
            self.aiDraft = draft
            self.voiceHasTranscript = true
            self.scheduleVoiceSubmission()
        }
        self.voiceInput.onFinished = { [weak self] in self?.finishVoiceUtterance() }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
    }

    /**
     * Releases file access and the utility timer before application termination.
     *
     * @returns {Void} No value.
     * @example
     * model.shutdown()
     */
    func shutdown() {
        stopVoiceInput()
        aiRequestID = nil
        aiTask?.cancel()
        aiTask = nil
        timer?.invalidate()
        accessedURLs.forEach { $0.stopAccessingSecurityScopedResource() }
        saveFiles()
        saveFocus()
    }

    /**
     * Selects a utility while preserving the shared panel and navigation bar.
     *
     * @param {Utility} utility - The utility that should become visible.
     * @returns {Void} No value.
     * @example
     * model.select(.notes)
     */
    func select(_ utility: Utility) {
        if utility != .home { stopVoiceInput() }
        guard selected != utility else { return }
        withAnimation(.easeInOut(duration: reduceMotion ? 0.08 : 0.22)) { selected = utility }
        onResize?()
        if utility == .home { prepareVoiceInput(startListening: false) }
    }

    /**
     * Reveals the AI draft when the island receives native text input.
     *
     * The editor stays mounted while utilities change, preserving the first input
     * event and any marked text owned by a Korean or other system input method.
     *
     * @returns {Void} No value; the existing draft and note are preserved.
     * @example
     * model.beginComposing()
     */
    func beginComposing() {
        select(.home)
        withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.22)) {
            stopVoiceInput()
            if aiAnswerPresented { aiAnswerPresented = false }
            if !composing { composing = true }
        }
    }

    /**
     * Returns to the eyes-only home without discarding the AI draft.
     *
     * Further native typing resumes the retained draft. Completed empty edits
     * return here after the native input method finishes its marked text.
     *
     * @returns {Void} No value; no message is sent or note content changed.
     * @example
     * model.endComposing()
     */
    func endComposing() {
        stopVoiceInput()
        withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.22)) {
            composing = false
            aiAnswerPresented = false
        }
    }

    /**
     * Restores the eyes-only home after a completed native edit empties the draft.
     *
     * Only the active text composer is dismissed. Clearing the draft while sending
     * a question must not hide its pending or completed answer or restart the mic.
     *
     * @returns {Void} No value; nonempty drafts and other home modes are retained.
     * @example
     * model.finishEmptyDraft()
     */
    func finishEmptyDraft() {
        guard selected == .home, composing,
              aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        endComposing()
    }

    /**
     * Sends a nonempty draft to Codex and presents its answer inside the island.
     *
     * Repeated Return presses cannot start duplicate requests. Successful messages
     * form recent conversation context; failures restore the submitted draft only
     * when the user has not already started another message.
     *
     * @returns {Void} No value; the request runs asynchronously and updates published state.
     * @example
     * model.submitAIQuestion()
     */
    func submitAIQuestion() {
        let question = aiDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAskingAI else { return }
        stopVoiceInput()
        let requestID = UUID()
        let messages = aiConversation + [AIMessage(role: "user", content: question)]
        let client = aiClient
        aiRequestID = requestID
        aiQuestion = question
        aiAnswer = ""
        hasUnreadAIAnswer = false
        aiError = nil
        isAskingAI = true
        aiDraft = ""
        composing = false
        aiAnswerPresented = true
        aiTask = Task { [weak self] in
            do {
                let reply = try await client.answer(to: messages)
                guard let self, self.aiRequestID == requestID, !Task.isCancelled else { return }
                self.aiAnswer = reply
                self.hasUnreadAIAnswer = !(self.expanded && self.selected == .home && self.aiAnswerPresented && !self.composing)
                self.aiConversation = Array((messages + [AIMessage(role: "assistant", content: reply)]).suffix(20))
                self.isAskingAI = false
                self.aiRequestID = nil
                self.aiTask = nil
            } catch {
                guard let self, self.aiRequestID == requestID else { return }
                self.aiError = error.localizedDescription
                self.isAskingAI = false
                self.aiRequestID = nil
                self.aiTask = nil
                if self.aiDraft.isEmpty { self.aiDraft = question }
            }
        }
    }

    /**
     * Cancels the active request and restores its question for editing.
     *
     * A request identifier prevents a late reply from replacing newer state.
     * Text already entered for another question is retained without replacement.
     *
     * @returns {Void} No value; the transport terminates its process asynchronously.
     * @example
     * model.cancelAIQuestion()
     */
    func cancelAIQuestion() {
        guard isAskingAI else { return }
        aiRequestID = nil
        aiTask?.cancel()
        aiTask = nil
        isAskingAI = false
        if aiDraft.isEmpty { aiDraft = aiQuestion }
        beginComposing()
    }

    /**
     * Opens an unread reply while preserving any unfinished next question.
     *
     * A collapsed island keeps its unread state until expansion actually reveals
     * the answer. File-drop reveals can bypass this action and retain Dropfile.
     *
     * @returns {Void} No value; an absent unread answer leaves navigation unchanged.
     * @example
     * model.revealUnreadAIAnswer()
     */
    func revealUnreadAIAnswer() {
        guard hasUnreadAIAnswer, !aiAnswer.isEmpty else { return }
        stopVoiceInput()
        select(.home)
        composing = false
        aiAnswerPresented = true
    }

    /**
     * Presents microphone input when an empty Home is opened explicitly.
     *
     * Unread answers take precedence and saved draft text is retained. Automatic
     * launch and file drags can present the app without starting capture. A
     * disabled microphone preference leaves the keyboard workflow untouched.
     *
     * @param {Bool} startListening - Whether the opening came from an explicit voice action.
     * @returns {Void} No value; permissions are requested only when capture starts.
     * @example
     * model.prepareVoiceInput(startListening: true)
     */
    func prepareVoiceInput(startListening: Bool) {
        guard voiceInputEnabled, expanded, selected == .home, !aiAnswerPresented, !isAskingAI else { return }
        if startListening { beginVoiceInput(); return }
        guard !composing else { return }
        withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.2)) { voicePresented = true }
    }

    /**
     * Starts dictation while retaining text already present in the draft.
     *
     * Each partial transcript replaces only this dictation segment. It is not
     * appended repeatedly. A final recognition result or a pause after speech
     * submits the completed utterance automatically.
     * Capture cannot start while microphone input is disabled in settings.
     *
     * @returns {Void} No value; the voice service publishes permission and audio states.
     * @example
     * model.beginVoiceInput()
     */
    func beginVoiceInput() {
        guard voiceInputEnabled, expanded, selected == .home, !isAskingAI else { return }
        stopVoiceInput()
        voiceBaseDraft = aiDraft
        withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.2)) {
            composing = false
            aiAnswerPresented = false
            voicePresented = true
        }
        voiceInput.start()
    }

    /**
     * Ends microphone capture immediately while preserving recognized text.
     *
     * Typing, collapsing, switching utilities, and quitting all use this path.
     * A visible microphone can remain ready when application focus changes.
     *
     * @param {Bool} [hide=true] - Whether to also dismiss the microphone UI.
     * @returns {Void} No value; no audio is saved or implicitly submitted.
     * @example
     * model.stopVoiceInput()
     */
    func stopVoiceInput(hide: Bool = true) {
        voiceSubmitTask?.cancel()
        voiceSubmitTask = nil
        voiceHasTranscript = false
        guard voicePresented || voiceState != .idle || voiceLevel != 0 else { return }
        voiceInput.stop()
        receiveVoiceState(.idle)
        voiceLevel = 0
        if hide { voicePresented = false }
    }

    /**
     * Waits for silence after a nonempty recognition result before sending it.
     *
     * Audio activity and revised words extend the deadline. Cancellation on
     * typing, closing, or a capture failure prevents a stale automatic send.
     *
     * @returns {Void} No value; one pending task observes the current utterance.
     * @example
     * scheduleVoiceSubmission()
     */
    private func scheduleVoiceSubmission() {
        guard voiceSubmitTask == nil else { return }
        voiceSubmitTask = Task { [weak self] in
            var remaining = Self.voiceSilenceInterval
            while !Task.isCancelled {
                do { try await Task.sleep(for: remaining) } catch { return }
                guard let self, self.voiceState == .listening else { return }
                remaining = Self.voiceSilenceInterval - self.voiceLastActivity.duration(to: .now)
                if remaining <= .zero {
                    self.finishVoiceUtterance()
                    return
                }
            }
        }
    }

    /**
     * Sends a recognized utterance once, stopping capture before the AI request.
     *
     * Final callbacks without recognized speech and callbacks arriving after a
     * keyboard edit or a closed island are ignored. Saved drafts alone never send.
     *
     * @returns {Void} No value; accepted speech uses the existing AI transport.
     * @example
     * finishVoiceUtterance()
     */
    private func finishVoiceUtterance() {
        guard expanded, selected == .home, voicePresented, voiceState == .listening,
              voiceHasTranscript, !composing, !isAskingAI else { return }
        submitAIQuestion()
    }

    /**
     * Opens the relevant macOS privacy pane after the user denies voice access.
     *
     * @returns {Void} No value; only the system can grant microphone or speech access.
     * @example
     * model.openVoiceSettings()
     */
    func openVoiceSettings() {
        let pane = voiceState == .speechDenied ? "Privacy_SpeechRecognition" : "Privacy_Microphone"
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    /**
     * Publishes native capture state and protects active permission dialogs.
     *
     * Outside-click dismissal is suspended only while a voice permission decision
     * is pending, and is restored immediately on completion or cancellation.
     *
     * @param {VoiceInputState} state - The latest voice-service state.
     * @returns {Void} No value; no transcript is changed by a status update.
     * @example
     * receiveVoiceState(.listening)
     */
    private func receiveVoiceState(_ state: VoiceInputState) {
        guard voiceState != state else { return }
        let wasRequesting = voiceState == .requestingPermission
        voiceState = state
        if state != .listening {
            voiceLevel = 0
            voiceSubmitTask?.cancel()
            voiceSubmitTask = nil
            voiceHasTranscript = false
        }
        if wasRequesting != (state == .requestingPermission) { onSuspendCollapse?(state == .requestingPermission) }
    }

    /**
     * Clears the reply indicator only when the answer is visible in the open island.
     *
     * Opening another utility or composing a new draft does not mark an unseen
     * answer as read. No notification or badge state changes the utility contents.
     *
     * @returns {Void} No value; hidden answers remain unread.
     * @example
     * acknowledgeVisibleAIAnswer()
     */
    private func acknowledgeVisibleAIAnswer() {
        guard expanded, selected == .home, aiAnswerPresented, !composing, !aiAnswer.isEmpty,
              hasUnreadAIAnswer else { return }
        hasUnreadAIAnswer = false
    }

    /**
     * Updates real time, permission status, and one-time timer completion feedback.
     *
     * @returns {Void} No value.
     * @example
     * model.tick()
     */
    private func tick() {
        let current = Date()
        if focus.running && Int(ceil(focus.secondsLeft(at: current))) != secondsLeft { now = current }
        let permission = AXIsProcessTrusted()
        if permission != trusted { trusted = permission }
        if focus.running && focus.secondsLeft(at: current) <= 0 && focus.tick(at: current) {
            NSSound(named: "Glass")?.play()
            saveFocus()
            showToast("타이머 완료")
        }
    }

    /**
     * Starts or pauses the active focus session and persists its deadline.
     *
     * @returns {Void} No value.
     * @example
     * model.toggleFocus()
     */
    func toggleFocus() {
        now = Date()
        if focus.running { focus.pause(at: now) } else { focus.start(at: now) }
        saveFocus()
    }

    /**
     * Resets a session, optionally selecting a new duration.
     *
     * @param {Int?} [minutes=nil] - A preset duration; nil retains the current preset.
     * @returns {Void} No value.
     * @example
     * model.resetFocus(minutes: 15)
     */
    func resetFocus(minutes: Int? = nil) {
        focus.reset(minutes: minutes)
        now = Date()
        saveFocus()
    }

    /**
     * Saves the timer state for accurate restoration across launches.
     *
     * @returns {Void} No value.
     * @example
     * saveFocus()
     */
    private func saveFocus() { defaults.set(try? JSONEncoder().encode(focus), forKey: "focusClock") }

    /**
     * Requests Accessibility access for the global double-Command shortcut.
     *
     * The system owns the approval UI; the app never changes the user's permission.
     * Clicking the island remains available without this permission.
     *
     * @returns {Void} No value.
     * @example
     * model.requestKeyboardPermission()
     */
    func requestKeyboardPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /**
     * Opens one native picker for files and folders in the unified pinned collection.
     *
     * @returns {Void} No value. Cancelling the picker leaves all items unchanged.
     * @example
     * model.chooseFiles()
     */
    func chooseFiles() {
        onSuspendCollapse?(true)
        defer { onSuspendCollapse?(false) }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = true
        picker.prompt = "고정"
        picker.message = "파일·폴더 선택"
        if picker.runModal() == .OK { add(picker.urls) }
    }

    /**
     * Adds unique local references to Dropfile without modifying their originals.
     *
     * @param {URL[]} urls - Local file URLs from a picker or drag operation.
     * @returns {Void} No value. Invalid or missing items are reported in the panel.
     * @example
     * model.add([URL(fileURLWithPath: "/tmp")])
     */
    func add(_ urls: [URL]) {
        var added = 0
        var failed = 0
        for url in urls where url.isFileURL {
            guard FileManager.default.fileExists(atPath: url.path) else {
                failed += 1
                continue
            }
            guard !items.contains(where: { $0.resolve().standardizedFileURL == url.standardizedFileURL }) else { continue }
            do {
                let item = try FileReference(url: url)
                if url.startAccessingSecurityScopedResource() { accessedURLs.append(url) }
                items.append(item)
                added += 1
            } catch { failed += 1 }
        }
        saveFiles()
        if failed > 0 { showToast("\(failed)개 항목을 담을 수 없어요. 접근 권한을 확인해 주세요.") }
        else if added > 0 { showToast("\(added)개 고정됨") }
    }

    /**
     * Reads file URL drag providers and adds their references on the main actor.
     *
     * Provider callbacks can arrive in any order. Each item is deduplicated by its
     * resolved location, including items dropped repeatedly from Finder.
     *
     * @param {NSItemProvider[]} providers - Providers advertising file URLs.
     * @returns {Bool} Whether at least one provider was accepted for loading.
     * @example
     * let accepted = model.acceptDrop(providers)
     */
    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        for provider in matching {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                let url: URL?
                if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else if let value = item as? URL { url = value }
                else if let value = item as? String { url = URL(string: value) }
                else { url = nil }
                Task { @MainActor [weak self] in
                    if let url { self?.add([url]) }
                    else { self?.showToast("파일을 읽을 수 없어요. 다시 놓아주세요.") }
                }
            }
        }
        return !matching.isEmpty
    }

    /**
     * Removes a Dropfile reference while leaving the original item untouched.
     *
     * @param {FileReference} item - The reference to remove.
     * @returns {Void} No value.
     * @example
     * model.remove(item)
     */
    func remove(_ item: FileReference) {
        items.removeAll { $0.id == item.id }
        saveFiles()
    }

    /**
     * Opens a referenced file or directory with its default macOS application.
     *
     * @param {FileReference} item - The file reference to open.
     * @returns {Void} No value. Missing files produce an inline message.
     * @example
     * model.open(item)
     */
    func open(_ item: FileReference) {
        let url = item.resolve()
        guard FileManager.default.fileExists(atPath: url.path) else {
            showToast("파일을 찾을 수 없어요. 이동하거나 삭제되었을 수 있어요.")
            return
        }
        if !NSWorkspace.shared.open(url) { showToast("이 항목을 열 수 없어요.") }
    }

    /**
     * Reveals a referenced item in Finder.
     *
     * @param {FileReference} item - The reference to reveal.
     * @returns {Void} No value.
     * @example
     * model.reveal(item)
     */
    func reveal(_ item: FileReference) { NSWorkspace.shared.activateFileViewerSelecting([item.resolve()]) }

    /**
     * Persists unified file and folder bookmarks without altering legacy backups.
     *
     * An explicitly saved empty collection takes precedence over legacy data, so
     * removed items do not reappear after restarting or repeating a migration.
     *
     * @returns {Void} No value.
     * @example
     * saveFiles()
     */
    private func saveFiles() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: "dropfileItems")
    }

    /**
     * Presents transient, non-modal feedback and replaces any previous dismissal.
     *
     * @param {String} message - The short user-facing message.
     * @returns {Void} No value.
     * @example
     * model.showToast("저장했어요")
     */
    func showToast(_ message: String) {
        toastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) { toast = message }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation { self?.toast = nil }
        }
    }
}
