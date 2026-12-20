import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ApplicationServices
import YoboCore

enum Utility: String, CaseIterable {
    case home, dropfile, focus, notes, music

    var symbol: String {
        switch self {
        case .home: return "house"
        case .dropfile: return "tray.and.arrow.down"
        case .focus: return "timer"
        case .notes: return "note.text"
        case .music: return "music.note"
        }
    }
    var title: String {
        switch self {
        case .home: return "Home"
        case .dropfile: return "Dropfile"
        case .focus: return "Focus"
        case .notes: return "Quick Note"
        case .music: return "Music"
        }
    }
    var height: CGFloat {
        switch self {
        case .home: return 172
        case .dropfile: return 176
        case .focus: return 172
        case .notes: return 172
        case .music: return 192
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
    let music: MusicStore
    static let navigationRevealHeight: CGFloat = 32 /** Additional bottom space revealed for the horizontal utility icons. */
    static let minimalCompactSize = CGSize(width: 48, height: 10) /** A small top-edge click target for displays without a physical notch. */
    static let compactFocusWingWidth: CGFloat = 40 /** Space beside the physical notch used only by an active focus readout. */
    static let aiConversationHeight: CGFloat = 264 /** Maximum thread height before scrolling, also used by history. */
    static let aiTranscriptTop: CGFloat = 44
    private static let aiTranscriptMinimum: CGFloat = 84 /** Keeps short replies clear of the follow-up field. */
    private static let aiTranscriptMaximum: CGFloat = 140
    static let compactAIWingWidth: CGFloat = 24 /** Keeps the status circle outside the camera cutout. */
    @Published private(set) var aiTranscriptHeight = YoboModel.aiTranscriptMinimum
    @Published var expanded = false {
        didSet {
            acknowledgeVisibleAIAnswer()
            synchronizeMusicObservation()
        }
    }
    @Published var navigationRevealed = false
    @Published var hovered = false
    @Published var selected: Utility {
        didSet {
            if fileDragReturnState == nil { defaults.set(selected.rawValue, forKey: "selectedUtility") }
            acknowledgeVisibleAIAnswer()
            synchronizeMusicObservation()
        }
    }
    @Published var items: [FileReference] = []
    @Published var note: String {
        didSet { defaults.set(note, forKey: "quickNote") }
    }
    @Published var aiDraft: String {
        didSet {
            defaults.set(aiDraft, forKey: "aiDraft")
            calculation = InstantCalculation.parse(aiDraft, target: targetCurrency)
        }
    }
    @Published private(set) var calculation: InstantCalculation?
    @Published var targetCurrency: String {
        didSet {
            defaults.set(targetCurrency, forKey: "targetCurrency")
            calculation = InstantCalculation.parse(aiDraft, target: targetCurrency)
        }
    }
    @Published var composing = false {
        didSet { synchronizeMusicObservation() }
    }
    @Published private(set) var homeShowsMusic = false
    @Published private(set) var fileDragActive = false
    @Published var aiQuestion = ""
    @Published var aiAnswer = ""
    @Published var aiError: String?
    @Published private(set) var aiActivity: String?
    @Published var isAskingAI = false {
        didSet {
            if !isAskingAI { aiActivity = nil }
            if !expanded && oldValue != isAskingAI { onResize?() }
        }
    }
    @Published var aiAnswerPresented = false {
        didSet {
            acknowledgeVisibleAIAnswer()
            synchronizeMusicObservation()
        }
    }
    @Published var hasUnreadAIAnswer = false {
        didSet { if !expanded && oldValue != hasUnreadAIAnswer { onResize?() } }
    }
    @Published private(set) var aiConversations: [AIConversation] = []
    @Published private(set) var activeAIConversationID: UUID?
    @Published var aiHistoryPresented = false {
        didSet { synchronizeMusicObservation(); onResize?() }
    }
    @Published var focus: FocusClock {
        didSet {
            if oldValue.running != focus.running || oldValue.completed != focus.completed { onResize?() }
        }
    }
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
    var compactSize = YoboModel.minimalCompactSize
    var onToggle: (() -> Void)?
    var onRevealForDrop: (() -> Void)?
    var onResize: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onSuspendCollapse: ((Bool) -> Void)?
    private let defaults: UserDefaults
    @Published var permissions: PermissionTable {
        didSet { defaults.set(try? JSONEncoder().encode(permissions), forKey: "agentPermissions") }
    }
    @Published var managedApps: [String] {
        didSet { defaults.set(managedApps, forKey: "managedApps") }
    }
    var apiProvider: String {
        guard let endpoint = try? apiConfiguration.endpoint() else { return AgentProvider.api.rawValue }
        return "API · " + endpoint.absoluteString
    }
    var permissionProvider: String { agent == .api ? apiProvider : agent.rawValue }
    @Published var agent: AgentProvider {
        didSet { defaults.set(agent.rawValue, forKey: "agentProvider") }
    }
    @Published var openRouterModel: String {
        didSet { defaults.set(openRouterModel, forKey: "openRouterModel") }
    }
    var openRouterConfiguration: APIConfiguration {
        var configuration = APIConfiguration.openRouter
        configuration.model = openRouterModel
        return configuration
    }
    @Published var apiConfiguration: APIConfiguration {
        didSet { defaults.set(try? JSONEncoder().encode(apiConfiguration), forKey: "agentAPI") }
    }
    private let injectedClient: (any AIResponding)?
    /**
     * Scopes local tool access to the active request and its selected provider.
     *
     * Late calls from a cancelled or replaced task cannot mutate utilities.
     *
     * @param {UUID} requestID - The turn that owns the tool.
     * @returns {AIResponding} A transport for this turn only.
     * @example
     * let client = aiClient(for: requestID)
     */
    private func aiClient(for requestID: UUID) -> any AIResponding {
        if let injectedClient { return injectedClient }
        let provider = permissionProvider
        let calendarSession = CalendarSession()
        let webPolicy = policy(.webSearch, for: provider)
        let router = agent == .openRouter ? openRouterConfiguration : nil
        let handle: YoboHandler = { [weak self] action in
            guard let self, self.aiRequestID == requestID, self.isAskingAI, !Task.isCancelled,
                  self.aiToolReceipt == nil || action.isReadOnly else { return nil }
            let result = try await self.performLocal(action, provider: provider, calendarSession: calendarSession, router: router)
            guard self.aiRequestID == requestID, self.isAskingAI else { throw CancellationError() }
            if !action.isReadOnly, let result {
                self.aiToolReceipt = result
                self.aiToolNavigated = action.navigates
            }
            return result
        }
        switch agent {
        case .codex:
            let webMode: CodexWebMode
            switch webPolicy {
            case .allow: webMode = .live
            case .ask: webMode = .ask
            case .deny: webMode = .disabled
            }
            return LocalAgentClient(webMode: webMode, macPolicy: { [weak self] bundle, access in
                guard let self, self.aiRequestID == requestID, self.isAskingAI else { return .deny }
                if !self.managedApps.contains(bundle), NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil {
                    self.managedApps.append(bundle)
                }
                return self.policy(.mac(bundle, access), for: provider)
            }, yoboHandler: handle)
        case .claude: return YoboToolClient(provider: LocalAgentClient(cli: .claude), webPolicy: webPolicy, handle: handle)
        case .openRouter: return YoboToolClient(provider: ChatAPIClient(configuration: openRouterConfiguration), webPolicy: webPolicy, handle: handle)
        case .api: return YoboToolClient(provider: ChatAPIClient(configuration: apiConfiguration), webPolicy: webPolicy, handle: handle)
        }
    }
    private var aiToolReceipt: String?
    private var aiToolNavigated = false
    private var aiTask: Task<Void, Never>?
    private var aiRequestID: UUID?
    private var timer: Timer?
    private var toastTask: Task<Void, Never>?
    private var accessedURLs: [URL] = []
    private var aiReturnState: (utility: Utility, homeMusic: Bool)?
    private var fileDragReturnState: (utility: Utility, expanded: Bool, homeMusic: Bool)?

    var homeHeight: CGFloat {
        if aiHistoryPresented { return Self.aiConversationHeight }
        if homeShowsMusic { return Utility.music.height }
        return aiThreadVisible ? Self.aiConversationHeight - Self.aiTranscriptMaximum + aiTranscriptHeight : Utility.home.height
    }
    var expandedSize: CGSize {
        return CGSize(width: 600, height: (selected == .home ? homeHeight : selected.height) + (navigationRevealed ? Self.navigationRevealHeight : 0))
    }
    var aiMessages: [AIMessage] { aiConversations.first(where: { $0.id == activeAIConversationID })?.messages ?? [] }
    var aiThreadVisible: Bool { !aiHistoryPresented && (composing || aiAnswerPresented) && (!aiMessages.isEmpty || isAskingAI || aiError != nil) }
    var aiEditorTop: CGFloat { selected == .home && aiThreadVisible ? Self.aiTranscriptTop + aiTranscriptHeight + 8 : 50 }
    var aiEditorHeight: CGFloat { selected == .home && aiThreadVisible ? 40 : 78 }

    /**
     * Fits the conversation to the rendered messages.
     *
     * Only changes within the visible range retarget the island spring. Once
     * the transcript fills its viewport, longer replies scroll in place.
     *
     * @param {CGFloat} height - Natural content height including bottom padding.
     * @returns {Void} No value.
     * @example
     * model.fitAITranscript(to: 110)
     */
    func fitAITranscript(to height: CGFloat) {
        let target = min(Self.aiTranscriptMaximum, max(Self.aiTranscriptMinimum, ceil(height)))
        guard target != aiTranscriptHeight else { return }
        aiTranscriptHeight = target
        if selected == .home && aiThreadVisible { onResize?() }
    }

    var showsCompactAIStatus: Bool { isAskingAI || hasUnreadAIAnswer }

    /**
     * Reserves only the space needed by live compact indicators.
     *
     * The camera stays centered between equal wings. Displays without a notch
     * can fit a single indicator inside the existing compact width.
     *
     * @returns {CGSize} The compact dimensions for the current display.
     * @example
     * let size = model.compactPresentationSize
     */
    var compactPresentationSize: CGSize {
        let readout = focus.running || focus.completed || (isAskingAI && ComputerApproval.shared.pending != nil)
        guard readout || showsCompactAIStatus else { return compactSize }
        if notchWidth > 0 {
            let wing = readout ? Self.compactFocusWingWidth : Self.compactAIWingWidth
            return CGSize(width: max(compactSize.width, notchWidth + 2 * wing), height: compactSize.height)
        }
        return CGSize(width: readout ? max(compactSize.width, showsCompactAIStatus ? 72 : 56) : compactSize.width,
                      height: max(compactSize.height, readout ? 24 : 16))
    }
    var secondsLeft: Int { Int(ceil(focus.secondsLeft(at: now))) }
    var timeLabel: String { String(format: "%02d:%02d", secondsLeft / 60, secondsLeft % 60) }
    var focusProgress: Double { 1 - focus.secondsLeft(at: now) / focus.duration }

    /**
     * Loads the user's utilities and starts a wall-clock-driven timer.
     *
     * Preferences, completed AI conversations, and file bookmarks stay local. Timer deadlines remain
     * accurate after display sleep or an application restart.
     * Legacy folder and file collections are merged once, preserving bookmark
     * identities and removing duplicate locations without modifying originals.
     *
     * @param {UserDefaults} [defaults=.standard] - The local preferences store.
     * @param {AIResponding} [aiClient=nil] - Optional transport override for isolated tests.
     * @param {MusicStore?} [musicStore=nil] - An optional store for observing native players.
     * @example
     * let model = YoboModel()
     */
    init(defaults: UserDefaults = .standard, aiClient: (any AIResponding)? = nil, musicStore: MusicStore? = nil) {
        self.music = musicStore ?? MusicStore()
        self.defaults = defaults
        injectedClient = aiClient
        permissions = Self.loadPermissions(from: defaults)
        managedApps = defaults.stringArray(forKey: "managedApps") ?? []
        agent = AgentProvider(rawValue: defaults.string(forKey: "agentProvider") ?? "") ?? .codex
        openRouterModel = defaults.string(forKey: "openRouterModel") ?? APIConfiguration.openRouter.model
        apiConfiguration = defaults.data(forKey: "agentAPI").flatMap { try? JSONDecoder().decode(APIConfiguration.self, from: $0) } ?? APIConfiguration()
        selected = Utility(rawValue: defaults.string(forKey: "selectedUtility") ?? "") ?? .home
        note = defaults.string(forKey: "quickNote") ?? ""
        let currency = defaults.string(forKey: "targetCurrency") ?? "KRW"
        targetCurrency = ExchangeRates.codes.contains(currency) ? currency : "KRW"
        aiDraft = defaults.string(forKey: "aiDraft") ?? ""
        aiConversations = defaults.data(forKey: "aiConversations").flatMap { try? JSONDecoder().decode([AIConversation].self, from: $0) } ?? []
        activeAIConversationID = defaults.string(forKey: "activeAIConversation").flatMap(UUID.init(uuidString:))
        speed = defaults.object(forKey: "motionSpeed") as? Double ?? 1
        doubleTapInterval = defaults.object(forKey: "doubleTapInterval") as? Double ?? 0.32
        reduceMotion = defaults.bool(forKey: "reduceMotion")
        focus = defaults.data(forKey: "focusClock").flatMap { try? JSONDecoder().decode(FocusClock.self, from: $0) } ?? FocusClock()
        if let active = aiConversations.first(where: { $0.id == activeAIConversationID }) {
            aiQuestion = active.messages.last(where: { $0.role == "user" })?.content ?? ""
            aiAnswer = active.messages.last(where: { $0.role == "assistant" })?.content ?? ""
        } else { activeAIConversationID = nil }
        calculation = InstantCalculation.parse(aiDraft, target: targetCurrency)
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
        music.onAuthorizationPending = { [weak self] pending in self?.onSuspendCollapse?(pending) }
        music.onCurrentChange = { [weak self] _ in self?.reconcileMusicHome() }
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
        music.stop()
        if isAskingAI && aiDraft.isEmpty && aiToolReceipt == nil { aiDraft = aiQuestion }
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
        guard selected != utility else { return }
        withAnimation(.easeInOut(duration: reduceMotion ? 0.08 : 0.22)) { selected = utility }
        onResize?()
    }

    /**
     * Toggles a footer utility without changing programmatic selection behavior.
     *
     * Leaving history clears its presentation so it cannot block typing in the
     * next utility. Selecting an active utility restores the idle surface.
     *
     * @param {Utility} utility - The footer destination that was pressed.
     * @returns {Void} No value.
     * @example
     * model.toggleUtility(.notes)
     */
    func toggleUtility(_ utility: Utility) {
        guard selected != utility else {
            returnToIdleHome()
            return
        }
        select(utility)
        if aiHistoryPresented { aiHistoryPresented = false }
    }

    /**
     * Returns to automatic music or eyes without clearing saved work.
     *
     * Dismisses the composer before switching surfaces to avoid briefly showing
     * an old draft. A pending response keeps its cancellation control available.
     *
     * @returns {Void} No value. Drafts, notes and conversation history survive.
     * @example
     * model.returnToIdleHome()
     */
    func returnToIdleHome() {
        if !isAskingAI && (composing || aiAnswerPresented) { endComposing() }
        if aiHistoryPresented { aiHistoryPresented = false }
        select(.home)
    }

    /**
     * Observes music for its dedicated view and an idle Home without interrupting work.
     *
     * SwiftUI may recreate a music view while switching between loading and track
     * content. Those layout changes must not stop native playback observation.
     * Drafts, answers, other utilities, and collapsed islands stop observation.
     *
     * @returns {Void} No value; the store starts and stops idempotently.
     * @example
     * synchronizeMusicObservation()
     */
    private func synchronizeMusicObservation() {
        reconcileMusicHome()
        let idleHome = selected == .home && !composing && !aiAnswerPresented && !aiHistoryPresented && !fileDragActive
        if expanded && (selected == .music || idleHome) { music.start() }
        else { music.stop() }
    }

    /**
     * Shows playing music on an idle Home while retaining controls after pausing.
     *
     * A draft, answer, or explicitly selected utility takes priority. Playback
     * observation never changes the saved utility or opens the collapsed island.
     *
     * @returns {Void} No value; size changes retarget the existing native spring.
     * @example
     * reconcileMusicHome()
     */
    private func reconcileMusicHome() {
        let available = music.current?.track != nil && (music.current?.playing == true || homeShowsMusic)
        let show = selected == .home && !composing && !aiAnswerPresented && !aiHistoryPresented && !fileDragActive && available
        guard homeShowsMusic != show else { return }
        withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.2)) { homeShowsMusic = show }
        onResize?()
    }

    /**
     * Reveals a temporary Dropfile target without changing the user's saved task.
     *
     * The original utility, expansion state, and idle music presentation return
     * when the file is dropped elsewhere. Revealing never pins or moves a file.
     *
     * @returns {Void} No value; the native reveal callback preserves source-app focus.
     * @example
     * model.beginFileDragPreview()
     */
    func beginFileDragPreview() {
        guard fileDragReturnState == nil else { return }
        fileDragReturnState = (selected, expanded, homeShowsMusic)
        fileDragActive = true
        navigationRevealed = false
        select(.dropfile)
        onRevealForDrop?()
    }

    /**
     * Restores the interrupted task or retains Dropfile after an accepted drop.
     *
     * Accepted providers keep the tray open for immediate dragging to another app.
     * Cancelling a drag restores its previous state without changing any originals.
     *
     * @param {Bool} [accepted=false] - Whether the files were dropped onto Yobo.
     * @returns {Void} No value; repeated drag-end callbacks are harmless.
     * @example
     * model.endFileDragPreview(accepted: true)
     */
    func endFileDragPreview(accepted: Bool = false) {
        guard let previous = fileDragReturnState else { return }
        fileDragReturnState = nil
        fileDragActive = false
        if accepted {
            defaults.set(selected.rawValue, forKey: "selectedUtility")
        } else {
            homeShowsMusic = previous.homeMusic
            selected = previous.utility
            expanded = previous.expanded
        }
        onResize?()
    }

    /**
     * Remembers the surface underneath AI before switching to the editor.
     *
     * Native text insertion and marked-text updates can both enter the composer
     * repeatedly. Only a new source surface replaces the original destination.
     *
     * @returns {Void} No value. Paused music on the automatic Home is retained.
     * @example
     * rememberAIOrigin()
     */
    private func rememberAIOrigin() {
        if selected != .home || (!composing && !aiAnswerPresented && !aiHistoryPresented) {
            aiReturnState = (selected, homeShowsMusic)
        }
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
        rememberAIOrigin()
        select(.home)
        aiHistoryPresented = false
        withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.22)) {
            if aiAnswerPresented { aiAnswerPresented = false }
            if !composing { composing = true }
        }
        onResize?()
    }

    /**
     * Hides the AI interface without discarding the draft or changing utilities.
     *
     * Further native typing resumes the retained draft after explicit dismissal.
     *
     * @returns {Void} No value; no message is sent or note content changed.
     * @example
     * model.endComposing()
     */
    func endComposing() {
        aiReturnState = nil
        withAnimation(.easeOut(duration: reduceMotion ? 0.08 : 0.22)) {
            composing = false
            aiAnswerPresented = false
        }
        onResize?()
    }

    /**
     * Restores the previous surface on a fresh Backspace in an empty composer.
     *
     * Only the active text composer is dismissed. Clearing the draft while sending
     * a question must not hide its pending or completed answer.
     *
     * @returns {Void} No value; nonempty drafts and other home modes are retained.
     * @example
     * model.finishEmptyDraft()
     */
    func finishEmptyDraft() {
        guard selected == .home, composing, !aiHistoryPresented, aiDraft.isEmpty else { return }
        dismissAI()
    }

    /**
     * Restores the surface that was visible before entering AI.
     *
     * Escape and an extra Backspace share the same return destination. A paused
     * track remains visible, and unsent text survives dismissal with Escape.
     *
     * @returns {Void} No value. Pending requests continue in the background.
     * @example
     * model.dismissAI()
     */
    func dismissAI() {
        let previous = aiReturnState
        if let previous { select(previous.utility) }
        endComposing()
        if previous?.homeMusic == true, music.current?.track != nil, !homeShowsMusic {
            homeShowsMusic = true
            onResize?()
        }
    }

    /**
     * Appends a chat request to the same note edited by the Quick Note panel.
     *
     * Existing lines are preserved. The receipt is based on reading the updated
     * value from the model's preferences suite, including in isolated tests.
     *
     * @param {String} text - The note body without its command suffix.
     * @returns {Bool} Whether the complete note is available in preferences.
     * @example
     * let saved = model.appendQuickNote("Meeting at 4")
     */
    func appendQuickNote(_ text: String) -> Bool {
        let separator = note.isEmpty || note.hasSuffix("\n") ? "" : "\n"
        note += separator + text
        return defaults.string(forKey: "quickNote") == note
    }

    /**
     * Sends a nonempty draft to the selected agent and presents its answer inside the island.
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
        let requestID = UUID()
        let conversationID = activeAIConversationID ?? UUID()
        activeAIConversationID = conversationID
        let priorMessages = aiMessages
        let messages = Array(priorMessages.suffix(40)) + [AIMessage(role: "user", content: question)]
        aiToolReceipt = nil
        aiToolNavigated = false
        let client = aiClient(for: requestID)
        aiRequestID = requestID
        aiQuestion = question
        aiAnswer = ""
        hasUnreadAIAnswer = false
        aiError = nil
        aiActivity = "\(agent.rawValue) 연결 중"
        isAskingAI = true
        aiDraft = ""
        composing = false
        aiAnswerPresented = true
        onResize?()
        aiTask = Task { [weak self] in
            do {
                guard self?.aiRequestID == requestID, !Task.isCancelled else { return }
                let reply: String
                do {
                    reply = try await client.answer(to: messages, onUpdate: { [weak self] partial in
                        Task { @MainActor [weak self] in
                            guard let self, self.aiRequestID == requestID, self.isAskingAI,
                                  partial.count >= self.aiAnswer.count else { return }
                            self.aiActivity = nil
                            self.aiAnswer = partial
                        }
                    }, onActivity: { [weak self] label in
                        Task { @MainActor [weak self] in
                            guard let self, self.aiRequestID == requestID, self.isAskingAI else { return }
                            self.aiActivity = label
                        }
                    })
                } catch {
                    guard let self, self.aiRequestID == requestID, let receipt = self.aiToolReceipt else { throw error }
                    reply = receipt
                }
                guard let self, self.aiRequestID == requestID, !Task.isCancelled else { return }
                self.aiAnswer = reply
                self.aiActivity = nil
                self.hasUnreadAIAnswer = !self.aiToolNavigated && !(self.expanded && self.selected == .home && self.aiAnswerPresented && !self.composing)
                self.aiConversations.removeAll(where: { $0.id == conversationID })
                self.aiConversations.insert(AIConversation(id: conversationID, updatedAt: Date(),
                    messages: Array((priorMessages + [AIMessage(role: "user", content: question), AIMessage(role: "assistant", content: reply)]).suffix(100))), at: 0)
                self.aiConversations = Array(self.aiConversations.prefix(50))
                self.saveAIConversations()
                self.isAskingAI = false
                self.aiRequestID = nil
                self.aiTask = nil
            } catch {
                guard let self, self.aiRequestID == requestID else { return }
                self.aiError = error.localizedDescription
                self.isAskingAI = false
                self.aiRequestID = nil
                self.aiTask = nil
                if self.aiDraft.isEmpty && self.aiToolReceipt == nil { self.aiDraft = question }
            }
        }
    }

    /**
     * Opens local conversation history without discarding the current draft.
     *
     * Active generation keeps its cancellation control available and cannot be
     * switched to a different conversation until it finishes or is cancelled.
     *
     * @returns {Void} No value; completed history stays local to this Mac.
     * @example
     * model.toggleAIHistory()
     */
    func toggleAIHistory() {
        guard !isAskingAI else { return }
        rememberAIOrigin()
        let showingHistory = selected == .home && aiHistoryPresented
        select(.home)
        aiHistoryPresented = !showingHistory
    }

    /**
     * Begins an independent conversation while retaining all completed history.
     *
     * In-flight requests cannot be replaced. The explicit new-conversation action
     * resets its draft and context; it never alters notes or original files.
     *
     * @returns {Void} No value; the next completed turn creates a history entry.
     * @example
     * model.startNewAIConversation()
     */
    func startNewAIConversation() {
        guard !isAskingAI else { return }
        activeAIConversationID = nil
        aiDraft = ""
        aiQuestion = ""
        aiAnswer = ""
        aiError = nil
        hasUnreadAIAnswer = false
        saveAIConversations()
        beginComposing()
    }

    /**
     * Restores a stored transcript as the context for the next question.
     *
     * Selecting history keeps an unfinished draft intact. Late responses cannot
     * cross conversations because switching is disabled during generation.
     *
     * @param {UUID} identifier - The local conversation to reopen.
     * @returns {Void} No value; missing or deleted entries leave the current task intact.
     * @example
     * model.openAIConversation(conversation.id)
     */
    func openAIConversation(_ identifier: UUID) {
        guard !isAskingAI, let conversation = aiConversations.first(where: { $0.id == identifier }) else { return }
        activeAIConversationID = identifier
        aiQuestion = conversation.messages.last(where: { $0.role == "user" })?.content ?? ""
        aiAnswer = conversation.messages.last(where: { $0.role == "assistant" })?.content ?? ""
        aiError = nil
        aiHistoryPresented = false
        select(.home)
        composing = false
        aiAnswerPresented = true
        hasUnreadAIAnswer = false
        saveAIConversations()
        onResize?()
    }

    /**
     * Removes a user-selected local conversation from history.
     *
     * Removing the active conversation starts a fresh draft. In-flight requests
     * cannot be deleted while they still own response state.
     *
     * @param {UUID} identifier - The history entry explicitly selected for deletion.
     * @returns {Void} No value; other conversations and utility data remain untouched.
     * @example
     * model.deleteAIConversation(conversation.id)
     */
    func deleteAIConversation(_ identifier: UUID) {
        guard !isAskingAI else { return }
        aiConversations.removeAll(where: { $0.id == identifier })
        if activeAIConversationID == identifier { startNewAIConversation() }
        saveAIConversations()
    }

    /**
     * Persists completed conversation pairs and the active local context.
     *
     * Partial, cancelled, and failed answers never become future model context.
     * History retains up to fifty conversations and one hundred messages each.
     *
     * @returns {Void} No value; corrupt prior storage is replaced only by valid completed history.
     * @example
     * saveAIConversations()
     */
    private func saveAIConversations() {
        if let data = try? JSONEncoder().encode(aiConversations) { defaults.set(data, forKey: "aiConversations") }
        defaults.set(activeAIConversationID?.uuidString, forKey: "activeAIConversation")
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
        if aiDraft.isEmpty && aiToolReceipt == nil { aiDraft = aiQuestion }
        beginComposing()
    }

    /**
     * Resumes the panel with its existing selection and editor state.
     *
     * The Command shortcut preserves the last surface even when a reply arrived
     * while hidden. A direct Home click may still open that reply.
     *
     * @param {Bool} revealUnread - Whether to prioritize an unread Home reply.
     * @returns {Void} No value. Expanding restarts observation for visible music.
     * @example
     * model.resumeIsland(revealUnread: false)
     */
    func resumeIsland(revealUnread: Bool) {
        if revealUnread && selected == .home && !aiHistoryPresented { revealUnreadAIAnswer() }
        expanded = true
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
        select(.home)
        composing = false
        aiAnswerPresented = true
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
        guard expanded, selected == .home, !aiHistoryPresented, aiAnswerPresented, !composing, !aiAnswer.isEmpty,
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
        finishFocusIfNeeded(at: current)
    }

    /**
     * Delivers completion feedback once even if a command arrives between ticks.
     *
     * @param {Date} current - The time used to reconcile the saved deadline.
     * @returns {Void} No value. Completed sessions are persisted immediately.
     * @example
     * finishFocusIfNeeded(at: Date())
     */
    func finishFocusIfNeeded(at current: Date) {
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
        if !matching.isEmpty { endFileDragPreview(accepted: true) }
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
