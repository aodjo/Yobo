import Foundation
import YoboCore

enum FocusCommand: String, CaseIterable, Sendable {
    case start, pause, resume, reset, status

    static let definition: [String: Any] = [
        "type": "function", "name": "yobo_timer",
        "description": "Control Yobo's own Focus countdown only on the user's direct request. Use status to read remaining time. start with 1–86400 seconds replaces the timer. Use 0 seconds for all other actions or to start the current session. Pause preserves remaining time, reset stops and restores the full duration.",
        "inputSchema": [
            "type": "object", "additionalProperties": false,
            "properties": [
                "action": ["type": "string", "enum": allCases.map(\.rawValue)],
                "seconds": ["type": "integer", "minimum": 0, "maximum": 86400]
            ], "required": ["action", "seconds"]
        ] as [String: Any]
    ]
}

typealias TimerHandler = @MainActor @Sendable (FocusCommand, Int) -> String?

enum YoboAction {
    case timer(FocusCommand, Int)
    case open(Utility)
    case settings
    case append(String)
    case invalidDuration

    var navigates: Bool {
        switch self {
        case .open, .settings: return true
        default: return false
        }
    }

    /**
     * Recognizes complete utility commands in the latest user input.
     *
     * Anchored patterns leave explanations, quotations and compound requests
     * to the provider. Note contents retain their original spacing and case.
     *
     * @param {String} input - The trimmed user message.
     * @param {Bool} [timerContext=false] - Accept short follow-ups after a timer receipt.
     * @returns {YoboAction?} A local action, or nil for normal agent handling.
     * @example
     * let action = YoboAction.parse("10분 타이머 맞춰줘")
     */
    static func parse(_ input: String, timerContext: Bool = false) -> YoboAction? {
        if let match = input.wholeMatch(of: #/(?:메모|노트)(?:해\s*(?:줘|주세요))?\s*[:：]\s*(.+)/#.dotMatchesNewlines()) {
            let text = match.1.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : .append(text)
        }
        if let match = input.wholeMatch(of: #/(?:요보야[,\s]+)?(.+?)\s+메모(\s*해(?:\s*(?:줘|주세요|둬|둬줘|놔|놔줘|둘래))?|\s*부탁해)?[!.~]*/#.dotMatchesNewlines()) {
            let body = match.1.trimmingCharacters(in: .whitespacesAndNewlines)
            let references = ["내", "이전", "최근", "마지막", "기존", "저장된", "저장한", "모든", "전체", "이", "그", "새", "빠른", "퀵", "이거", "그거", "위 내용", "방금 말한 거"]
            guard !body.isEmpty, !references.contains(body), !body.hasSuffix("하지 마") else { return nil }
            return .append(body)
        }
        let text = input.lowercased().filter { !$0.isWhitespace }
            .replacingOccurrences(of: #"^(?:요보야?|yobo),?|[?!.~]+$"#, with: "", options: .regularExpression)
        if let match = text.wholeMatch(of: #/(타이머|집중|포커스|음악|노래|메모|노트|드롭파일|dropfile|설정)(?:화면|창)?(?:열어|보여)(?:줘|주세요)?/#) {
            switch match.1 {
            case "설정": return .settings
            case "메모", "노트": return .open(.notes)
            case "음악", "노래": return .open(.music)
            case "드롭파일", "dropfile": return .open(.dropfile)
            default: return .open(.focus)
            }
        }
        if timerContext, let next = parse("타이머" + text), case .timer = next { return next }
        if let match = text.wholeMatch(of: #/(?:집중타이머|타이머|집중|포커스|timer|focus)(?:를|가|는)?(시작|켜|일시정지|중지|정지|멈춰|멈추|잠깐멈춰|재개|계속|다시시작|초기화|리셋|취소|꺼|상태|남은시간|얼마남았어|몇분남았어|start|pause|resume|reset|status)(?:해|해줘|해주세요|줘|주세요|알려줘)?/#) {
            switch match.1 {
            case "시작", "켜", "start": return .timer(.start, 0)
            case "재개", "계속", "다시시작", "resume": return .timer(.resume, 0)
            case "초기화", "리셋", "취소", "꺼", "reset": return .timer(.reset, 0)
            case "상태", "남은시간", "얼마남았어", "몇분남았어", "status": return .timer(.status, 0)
            default: return .timer(.pause, 0)
            }
        }
        guard let match = text.wholeMatch(of: #/(집중타이머|타이머|집중|포커스)?(?:를)?(?:([0-9]{1,5})시간)?(?:([0-9]{1,5})분)?(?:([0-9]{1,5})초)?(?:으로|로|동안|짜리)?(집중타이머|타이머|집중|포커스)?(?:를)?(?:시작|설정|맞춰|잡아|돌려|켜|해|할래|하자)?(?:해|해줘|해주세요|줘|주세요)?/#),
              match.1 != nil || match.5 != nil,
              match.2 != nil || match.3 != nil || match.4 != nil else { return nil }
        let hours = match.2.flatMap { Int($0) } ?? 0
        let minutes = match.3.flatMap { Int($0) } ?? 0
        let seconds = hours * 3600 + minutes * 60 + (match.4.flatMap { Int($0) } ?? 0)
        return (1...86400).contains(seconds) ? .timer(.start, seconds) : .invalidDuration
    }
}

extension YoboModel {
    /**
     * Applies a direct request without sending its contents to an external agent.
     *
     * Navigation uses the normal utility animation and notes are append-only.
     *
     * @param {YoboAction} action - A command parsed from the submitted draft.
     * @returns {String} A receipt to retain in the conversation.
     * @example
     * let receipt = model.performLocal(.timer(.status, 0))
     */
    func performLocal(_ action: YoboAction) -> String {
        switch action {
        case let .timer(command, seconds): return controlFocus(command, seconds: seconds)
        case .invalidDuration: return "타이머는 1초부터 24시간까지 설정할 수 있어요."
        case .settings:
            onOpenSettings?()
            return "설정을 열었어요."
        case .open(let utility):
            endComposing()
            select(utility)
            return "\(utility.title) 화면을 열었어요."
        case .append(let text):
            return appendQuickNote(text) ? "Quick Note에 저장했어요." : "Quick Note 저장을 확인하지 못했어요."
        }
    }

    /**
     * Controls the same persisted Focus clock used by the island buttons.
     *
     * The current deadline is reconciled before each action. Repeated pause
     * and resume requests never toggle the session in the opposite direction.
     *
     * @param {FocusCommand} command - The requested clock operation.
     * @param {Int} seconds - A replacement duration for start, or zero to keep the session.
     * @returns {String} The resulting state and live remaining time.
     * @example
     * let result = model.controlFocus(.start, seconds: 600)
     */
    func controlFocus(_ command: FocusCommand, seconds: Int) -> String {
        guard seconds == 0 || (command == .start && (1...86400).contains(seconds)) else {
            return "타이머 설정을 확인해 주세요."
        }
        now = Date()
        finishFocusIfNeeded(at: now)
        switch command {
        case .start:
            if seconds > 0 { focus = FocusClock(seconds: seconds) }
            if !focus.running { toggleFocus() }
        case .pause:
            if focus.running { toggleFocus() }
        case .resume:
            if !focus.running && !focus.completed { toggleFocus() }
        case .reset: resetFocus()
        case .status: break
        }
        if focus.completed { return "타이머가 끝났어요." }
        if focus.running { return "타이머 진행 중 · \(timeLabel) 남았어요." }
        if command == .reset { return "타이머를 \(timeLabel)로 초기화했어요." }
        return "타이머 정지 중 · \(timeLabel) 남았어요."
    }
}
