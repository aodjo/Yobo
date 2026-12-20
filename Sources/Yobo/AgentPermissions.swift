import AppKit
import Foundation

enum PermissionPolicy: String, Codable, CaseIterable, Sendable {
    case ask, allow, deny

    var label: String {
        switch self {
        case .ask: return "항상 묻기"
        case .allow: return "계속 허용"
        case .deny: return "차단"
        }
    }
}

enum MacAccess: String, Codable, CaseIterable, Sendable {
    case launch, inspect, control
}

enum AgentPermission: Hashable, Codable, Sendable {
    case calendar(CalendarOperation)
    case utility(MacOperation)
    case webSearch
    case spotifyStatus, spotifyPlayback
    case timer, note, panels
    case mac(String, MacAccess)

    /**
     * Keeps existing Codex search behavior while requiring opt-in on new providers.
     *
     * @param {String} provider - Agent name or custom endpoint.
     * @returns {PermissionPolicy} The decision when no override has been stored.
     * @example
     * let policy = AgentPermission.webSearch.initial(for: "OpenRouter")
     */
    func initial(for provider: String) -> PermissionPolicy {
        switch self {
        case .webSearch: return provider == AgentProvider.codex.rawValue ? .allow : .ask
        case .calendar, .mac, .utility: return .ask
        default: return .allow
        }
    }

    var label: String {
        switch self {
        case .utility(let operation): return operation.label
        case .webSearch: return "웹 검색"
        case .calendar(let operation): return operation.label
        case .spotifyStatus: return "재생 상태 조회"
        case .spotifyPlayback: return "곡 검색 및 재생 제어"
        case .timer: return "집중 타이머"
        case .note: return "Quick Note에 추가"
        case .panels: return "화면 및 설정 열기"
        case .mac(_, .launch): return "앱 열기"
        case .mac(_, .inspect): return "창 내용 읽기"
        case .mac(_, .control): return "버튼 누르기 및 텍스트 교체"
        }
    }

    /**
     * Applies the live permission before an agent can access a utility.
     *
     * A decision only persists for the displayed operation and destination.
     * Revocation during a pending preview takes priority over stale clicks.
     *
     * @async
     * @param {String} provider - Agent or exact API endpoint for this turn.
     * @param {String} detail - Values to preview before processing.
     * @param {YoboModel} model - The active permission store.
     * @returns {Void} Returns after authorization.
     * @throws {Error} A blocked, cancelled or concurrent approval.
     * @example
     * try await AgentPermission.timer.authorize(provider: "Codex", detail: "25분", model: model)
     */
    @MainActor func authorize(provider: String, detail: String, model: YoboModel) async throws {
        try Task.checkCancellation()
        let blocked = AgentError("설정 → 권한에서 ‘\(label)’ 작업이 차단되어 있어요.")
        switch model.policy(self, for: provider) {
        case .allow: return
        case .deny: throw blocked
        case .ask: break
        }
        let approval = ComputerApproval.shared
        guard approval.pending == nil else { throw AgentError("다른 작업의 승인을 기다리고 있어요.") }
        let app: String
        switch self {
        case .webSearch: app = "Yobo"
        case .calendar: app = "Apple 캘린더"
        case .spotifyStatus, .spotifyPlayback: app = "Spotify"
        default: app = "Yobo"
        }
        let preview = ComputerApproval.Request(title: "\(app) · \(label) · \(provider)", detail: detail, allowsPersistence: true)
        approval.pending = preview
        defer { if approval.pending === preview { approval.resolve(preview, allow: false) } }
        while approval.pending === preview { try await Task.sleep(for: .milliseconds(80)) }
        try Task.checkCancellation()
        guard preview.allowed else { throw AgentError("요청을 취소했어요.") }
        guard model.policy(self, for: provider) != .deny else { throw blocked }
        if preview.remembered { model.setPolicy(.allow, for: self, provider: provider) }
    }
}

typealias PermissionTable = [String: [AgentPermission: PermissionPolicy]]
typealias MacPolicyLookup = @MainActor @Sendable (String, MacAccess) -> PermissionPolicy

extension YoboModel {
    /**
     * Resolves a provider-specific permission without changing the active agent.
     *
     * @param {AgentPermission} permission - Operation about to execute.
     * @param {String} provider - Agent or API endpoint.
     * @returns {PermissionPolicy} Saved preference or the original product default.
     * @example
     * let decision = model.policy(.note, for: "Codex")
     */
    func policy(_ permission: AgentPermission, for provider: String) -> PermissionPolicy {
        permissions[provider]?[permission] ?? permission.initial(for: provider)
    }

    /**
     * Persists only deviations from the default for the selected recipient.
     *
     * @param {PermissionPolicy} policy - The new decision.
     * @param {AgentPermission} permission - The affected operation.
     * @param {String} provider - Agent or endpoint whose permission changes.
     * @returns {Void} Updates settings and subsequent tool checks.
     * @example
     * model.setPolicy(.deny, for: .calendar(.delete), provider: "Codex")
     */
    func setPolicy(_ policy: PermissionPolicy, for permission: AgentPermission, provider: String) {
        var row = permissions[provider] ?? [:]
        row[permission] = policy == permission.initial(for: provider) ? nil : policy
        permissions[provider] = row.isEmpty ? nil : row
    }

    /**
     * Restores the scoped permission table or imports original calendar grants.
     *
     * An existing empty table is authoritative, so revoked grants cannot return.
     *
     * @param {UserDefaults} defaults - Settings domain owned by the model.
     * @returns {PermissionTable} Agent-specific overrides.
     * @example
     * let permissions = YoboModel.loadPermissions(from: .standard)
     */
    static func loadPermissions(from defaults: UserDefaults) -> PermissionTable {
        if let data = defaults.data(forKey: "agentPermissions") {
            return (try? JSONDecoder().decode(PermissionTable.self, from: data)) ?? [:]
        }
        let grants = defaults.data(forKey: "calendarGrants").flatMap {
            try? JSONDecoder().decode([CalendarGrant].self, from: $0)
        } ?? []
        var table: PermissionTable = [:]
        for grant in grants { table[grant.provider, default: [:]][.calendar(grant.operation)] = .allow }
        return table
    }
}
