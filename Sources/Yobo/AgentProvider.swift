import Foundation
import Security

enum AgentProvider: String, CaseIterable, Codable, Sendable {
    case codex = "Codex"
    case claude = "Claude"
    case openRouter = "OpenRouter"
    case api = "API"

    static let instructions = "You are Yobo. Answer the latest user message using the provided conversation as context. Respond concisely in Korean unless requested otherwise."
}

struct AgentError: LocalizedError {
    let errorDescription: String?

    /**
     * Wraps a display-safe message without exposing provider payloads or credentials.
     *
     * @param {String} message - The actionable explanation for the user.
     * @example
     * throw AgentError("모델을 입력해 주세요.")
     */
    init(_ message: String) { errorDescription = message }
}

struct APIConfiguration: Codable, Equatable, Sendable {
    var address = "https://api.openai.com/v1"
    var model = ""
    var provider: AgentProvider?

    static let openRouter = APIConfiguration(address: "https://openrouter.ai/api/v1", model: "openrouter/auto", provider: .openRouter)
    var keychainService: String { provider == .openRouter ? "dev.aodjo.Yobo.openrouter" : "dev.aodjo.Yobo.api" }

    /**
     * Resolves a base URL or a complete Chat Completions endpoint.
     *
     * Transport is restricted to HTTPS except for local development servers.
     * Credentials and query parameters cannot be embedded in saved addresses.
     *
     * @returns {URL} The endpoint used for requests and Keychain scoping.
     * @throws {AgentError} The address is missing or invalid.
     * @example
     * let url = try configuration.endpoint()
     */
    func endpoint() throws -> URL {
        guard provider != .openRouter || address == Self.openRouter.address else {
            throw AgentError("OpenRouter 주소를 확인해 주세요.")
        }
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased(), !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { throw AgentError("HTTPS 주소 또는 로컬 서버 주소를 입력해 주세요.") }
        return url.path.hasSuffix("/chat/completions") ? url : url.appendingPathComponent("chat/completions")
    }

    /**
     * Looks up an optional bearer token for this exact endpoint.
     *
     * Missing credentials allow keyless local servers. A locked or unavailable
     * Keychain is reported separately from an intentionally absent token.
     *
     * @returns {String?} The token, if present.
     * @throws {Error} Address validation or Keychain access failed.
     * @example
     * let saved = try configuration.key() != nil
     */
    func key() throws -> String? {
        var query = try keyQuery()
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw AgentError("키체인에서 API 키를 읽을 수 없어요.") }
        return String(data: data, encoding: .utf8)
    }

    /**
     * Updates an endpoint's credential without writing it to preferences.
     *
     * Empty input preserves an existing token. Only explicit removal deletes it.
     *
     * @param {String?} token - A new token, or nil to delete the saved token.
     * @returns {Void} No value.
     * @throws {Error} Endpoint validation or a Keychain operation failed.
     * @example
     * try configuration.saveKey(token)
     */
    func saveKey(_ token: String?) throws {
        let query = try keyQuery()
        var status: OSStatus
        if let token {
            guard !token.isEmpty else { return }
            guard !token.contains(where: \.isNewline) else { throw AgentError("API 키를 확인해 주세요.") }
            let update = [kSecValueData as String: Data(token.utf8)]
            status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(update) { _, new in new } as CFDictionary, nil)
            }
        } else {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        guard status == errSecSuccess else { throw AgentError("키체인에서 API 키를 변경할 수 없어요.") }
    }

    /**
     * Identifies the credential belonging to one configured server.
     *
     * @returns {Object} A generic-password query scoped to Yobo and the endpoint.
     * @throws {AgentError} The endpoint is invalid.
     * @example
     * let query = try keyQuery()
     */
    private func keyQuery() throws -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService,
         kSecAttrAccount as String: try endpoint().absoluteString]
    }
}

struct ChatAPIClient: AIResponding {
    let configuration: APIConfiguration
    var enableSearch = false

    /**
     * Builds the streaming payload without attaching any credential.
     *
     * Only an authorized OpenRouter request may register its server-side search
     * tool. The legacy online suffix must not bypass an approval or a denial.
     *
     * @param {AIMessage[]} messages - System prompt and conversation for this call.
     * @returns {Data} The encoded Chat Completions body.
     * @throws {Error} Search was requested through an unauthorized model suffix or encoding failed.
     * @example
     * let body = try client.payload(messages)
     */
    func payload(_ messages: [AIMessage]) throws -> Data {
        var body: [String: Any] = [
            "model": configuration.model, "stream": true,
            "messages": messages.map { ["role": $0.role, "content": $0.content] }
        ]
        if configuration.provider == .openRouter {
            if enableSearch {
                body["tools"] = [["type": "openrouter:web_search"]]
            } else if configuration.model.lowercased().split(separator: ":").dropFirst().contains("online") {
                throw AgentError("웹 검색 권한을 적용하려면 모델 ID에서 :online을 제거해 주세요.")
            }
        }
        return try JSONSerialization.data(withJSONObject: body)
    }

    /**
     * Obtains a completed reply using the same transport as live conversations.
     *
     * @async
     * @param {AIMessage[]} conversation - Recent context and the latest question.
     * @returns {String} The completed reply.
     * @throws {Error} Configuration, network or response processing failed.
     * @example
     * let reply = try await client.answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String {
        try await answer(to: conversation, onUpdate: { _ in }, onActivity: { _ in })
    }

    /**
     * Streams a Chat Completions response into the native transcript.
     *
     * Only visible text is forwarded. A dropped connection before a finish
     * marker fails the turn instead of committing incomplete history.
     *
     * @async
     * @param {AIMessage[]} conversation - User and assistant messages in order.
     * @param {Function} onUpdate - Receives cumulative visible output.
     * @param {Function} onActivity - Receives request progress.
     * @returns {String} The final answer.
     * @throws {Error} Invalid settings, cancellation or an incomplete response.
     * @example
     * let reply = try await client.answer(to: messages, onUpdate: update, onActivity: status)
     */
    func answer(to conversation: [AIMessage], onUpdate: @escaping @Sendable (String) -> Void,
                onActivity: @escaping @Sendable (String) -> Void) async throws -> String {
        guard !configuration.model.isEmpty else { throw AgentError("설정 → Agent에서 API 주소와 모델을 저장해 주세요.") }
        let url = try configuration.endpoint()
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if let token = try configuration.key() {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        } else if configuration.provider == .openRouter {
            throw AgentError("설정 → Agent → OpenRouter에서 API 키를 저장해 주세요.")
        } else if url.host == "api.openai.com" {
            throw AgentError("설정 → Agent에서 API 키를 저장해 주세요.")
        }
        let extra = conversation.first?.role == "system" ? conversation[0].content : ""
        let messages = [AIMessage(role: "system", content: AgentProvider.instructions + "\n" + extra)] + conversation.dropFirst(extra.isEmpty ? 0 : 1)
        request.httpBody = try payload(Array(messages))
        let session = URLSession(configuration: .ephemeral, delegate: DirectEndpoint(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if configuration.provider == .openRouter {
            switch code {
            case 401: throw AgentError("OpenRouter API 키를 확인해 주세요.")
            case 402: throw AgentError("OpenRouter 크레딧이 부족해요. 모델이나 잔액을 확인해 주세요.")
            case 429: throw AgentError("OpenRouter 요청 한도에 도달했어요. 잠시 후 다시 시도해 주세요.")
            default: break
            }
        }
        guard (200...299).contains(code) else {
            throw AgentError("API 요청 실패 (HTTP \(code)) · 주소, 모델, 키를 확인해 주세요.")
        }
        onActivity("답변 수신 중")
        var answer = ""
        var finished = false
        var lastUpdate = Date.distantPast
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if data == "[DONE]" { finished = true; break }
            guard let event = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any],
                  event["error"] == nil, let choices = event["choices"] as? [[String: Any]] else { throw AgentError("API 응답 형식을 확인해 주세요.") }
            guard let choice = choices.first else { continue }
            if let delta = choice["delta"] as? [String: Any], let text = delta["content"] as? String {
                answer += text
                if Date().timeIntervalSince(lastUpdate) >= 0.035 {
                    onUpdate(answer)
                    lastUpdate = Date()
                }
            }
            if choice["finish_reason"] as? String == "error" { throw AgentError("모델이 응답을 끝내지 못했어요. 다시 시도해 주세요.") }
            if choice["finish_reason"] is String { finished = true; break }
        }
        guard finished else { throw AgentError("API 스트리밍 응답이 완료되지 않았어요.") }
        guard !answer.isEmpty else { throw CodexClientError.emptyReply }
        onUpdate(answer)
        return answer
    }
}

private final class DirectEndpoint: NSObject, URLSessionTaskDelegate {
    /**
     * Prevents redirection of private conversations to another endpoint.
     *
     * @param {URLSession} session - The ephemeral API session.
     * @param {URLSessionTask} task - The original POST request.
     * @param {HTTPURLResponse} response - The redirect response.
     * @param {URLRequest} request - The proposed destination.
     * @param {Function} completionHandler - Receives nil to reject the redirect.
     * @returns {Void} No value.
     * @example
     * session.bytes(for: request)
     */
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
