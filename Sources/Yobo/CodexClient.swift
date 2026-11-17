import Darwin
import Foundation

struct AIMessage: Codable, Equatable, Sendable {
    let role: String
    let content: String
}

protocol AIResponding: Sendable {
    /**
     * Answers the latest question using the supplied conversation context.
     *
     * @async
     * @param {AIMessage[]} conversation - The recent user questions and assistant replies.
     * @returns {String} The completed assistant reply.
     * @throws {Error} Authentication, transport, cancellation, or generation failed.
     * @example
     * let reply = try await client.answer(to: [AIMessage(role: "user", content: "안녕")])
     */
    func answer(to conversation: [AIMessage]) async throws -> String
}

enum CodexClientError: LocalizedError {
    case notInstalled, loginRequired, usageLimit, timedOut, failed, emptyReply

    var errorDescription: String? {
        switch self {
        case .notInstalled: return "Codex를 찾을 수 없습니다. 설치한 뒤 다시 시도해 주세요."
        case .loginRequired: return "Codex 로그인이 필요합니다. 터미널에서 codex login을 실행해 주세요."
        case .usageLimit: return "Codex 사용 한도에 도달했습니다. 잠시 후 다시 시도해 주세요."
        case .timedOut: return "답변을 기다리는 시간이 길어졌습니다. 다시 시도해 주세요."
        case .failed: return "Codex에 연결하지 못했습니다. 연결 상태를 확인하고 다시 시도해 주세요."
        case .emptyReply: return "답변을 받지 못했습니다. 다시 시도해 주세요."
        }
    }
}

struct CodexClient: AIResponding {
    let executableURL: URL?

    /**
     * Creates a client that uses the local Codex CLI's existing login.
     *
     * Authentication is handled entirely by Codex; Yobo never reads or copies its
     * credentials. An explicit executable supports isolated transport tests.
     *
     * @param {URL?} [executableURL=nil] - A CLI location, or nil for automatic discovery.
     * @example
     * let client = CodexClient()
     */
    init(executableURL: URL? = nil) { self.executableURL = executableURL }

    /**
     * Runs a cancellable, temporary Codex question without blocking the UI.
     *
     * The invocation uses the CLI's login and default model. Tools, project
     * instructions, and persistent Codex sessions are disabled for this chat.
     *
     * @async
     * @param {AIMessage[]} conversation - The recent conversation to answer.
     * @returns {String} The completed answer from Codex.
     * @throws {Error} The CLI is unavailable, fails, times out, or is cancelled.
     * @example
     * let reply = try await CodexClient().answer(to: messages)
     */
    func answer(to conversation: [AIMessage]) async throws -> String {
        let executable = try executableURL ?? Self.findExecutable()
        let invocation = CodexInvocation()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try invocation.run(executable: executable, conversation: conversation) })
                }
            }
        } onCancel: {
            invocation.cancel()
        }
    }

    /**
     * Finds Codex in standard CLI locations, including NVM installations used by GUI apps.
     *
     * Finder-launched applications usually lack the user's interactive shell PATH.
     * The newest installed NVM version is tried after explicit PATH locations.
     *
     * @returns {URL} An executable Codex launcher.
     * @throws {CodexClientError} No supported executable was found.
     * @example
     * let executable = try CodexClient.findExecutable()
     */
    static func findExecutable() throws -> URL {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var directories = paths.map { URL(fileURLWithPath: $0) }
        directories += [URL(fileURLWithPath: "/opt/homebrew/bin"), URL(fileURLWithPath: "/usr/local/bin"),
                        home.appendingPathComponent(".local/bin"), home.appendingPathComponent(".bun/bin"),
                        home.appendingPathComponent(".volta/bin")]
        let versions = (try? manager.contentsOfDirectory(at: home.appendingPathComponent(".nvm/versions/node"),
                                                        includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        directories += versions.sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
            .map { $0.appendingPathComponent("bin") }
        for directory in directories {
            let executable = directory.appendingPathComponent("codex")
            if manager.isExecutableFile(atPath: executable.path) { return executable }
        }
        throw CodexClientError.notInstalled
    }
}

private final class CodexInvocation: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    private var timedOut = false
    private var finished = false

    /**
     * Executes one CLI request inside a private temporary directory.
     *
     * Prompt and reply files are removed on every exit path. Standard streams use
     * files rather than undrained pipes, preventing a large answer from deadlocking.
     *
     * @param {URL} executable - The local Codex launcher.
     * @param {AIMessage[]} conversation - Recent messages, without unrelated utility data.
     * @returns {String} The final assistant message.
     * @throws {Error} Process launch, login, generation, timeout, or cancellation failed.
     * @example
     * let reply = try invocation.run(executable: executable, conversation: messages)
     */
    func run(executable: URL, conversation: [AIMessage]) throws -> String {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent("Yobo-AI-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: directory) }
        let prompt = directory.appendingPathComponent("question.json")
        let answer = directory.appendingPathComponent("answer.txt")
        let diagnostics = directory.appendingPathComponent("diagnostics.txt")
        let encoded = try JSONEncoder().encode(conversation)
        try encoded.write(to: prompt)
        _ = manager.createFile(atPath: diagnostics.path, contents: nil, attributes: [.posixPermissions: 0o600])
        let input = try FileHandle(forReadingFrom: prompt)
        let errors = try FileHandle(forWritingTo: diagnostics)
        defer { try? input.close(); try? errors.close() }

        let task = Process()
        task.executableURL = executable
        task.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = executable.deletingLastPathComponent().path + ":" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        task.environment = environment
        task.standardInput = input
        task.standardOutput = FileHandle.nullDevice
        task.standardError = errors
        task.arguments = ["--no-daemon", "exec", "--ignore-user-config", "--ignore-rules", "--ephemeral",
                          "--skip-git-repo-check", "--sandbox", "read-only", "--color", "never",
                          "--config", "approval_policy=\"never\"", "--config", "web_search=\"disabled\"",
                          "--config", "project_doc_max_bytes=0", "--config",
                          "developer_instructions=\"You are Yobo, a concise conversational assistant. The user's input is a JSON conversation with role and content fields. Answer its latest user message using the earlier messages as context. Respond in Korean unless the user asks otherwise. Do not use tools, access files, or operate the computer. Return only your answer.\""]
        for feature in ["shell_tool", "apps", "computer_use", "browser_use", "multi_agent", "multi_agent_v2",
                        "code_mode_host", "view_image", "skill_search", "sleep_tool"] {
            task.arguments! += ["--disable", feature]
        }
        task.arguments! += ["-C", directory.path, "--output-last-message", answer.path, "-"]
        try lock.withLock {
            if cancelled { throw CancellationError() }
            process = task
            try task.run()
        }
        let timeout = DispatchWorkItem { [weak self] in self?.cancel(timedOut: true) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: timeout)
        task.waitUntilExit()
        timeout.cancel()
        let state = lock.withLock { () -> (Bool, Bool) in
            finished = true
            return (cancelled, timedOut)
        }
        if state.1 { throw CodexClientError.timedOut }
        if state.0 { throw CancellationError() }
        guard task.terminationStatus == 0 else {
            let detail = (try? String(contentsOf: diagnostics, encoding: .utf8).lowercased()) ?? ""
            if detail.contains("401") || detail.contains("not logged in") || detail.contains("authentication") || detail.contains("token has expired") {
                throw CodexClientError.loginRequired
            }
            if detail.contains("usage limit") || detail.contains("rate limit") || detail.contains("quota") { throw CodexClientError.usageLimit }
            throw CodexClientError.failed
        }
        let response = (try? String(contentsOf: answer, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? ""
        guard !response.isEmpty else { throw CodexClientError.emptyReply }
        return response
    }

    /**
     * Stops an active process or prevents a cancelled request from launching.
     *
     * A forceful fallback stops a CLI that ignores termination. Finished requests
     * are ignored so a late timeout cannot affect an unrelated process.
     *
     * @param {Bool} [timedOut=false] - Whether the request exceeded its deadline.
     * @returns {Void} No value; the waiting worker completes with cancellation or timeout.
     * @example
     * invocation.cancel()
     */
    func cancel(timedOut: Bool = false) {
        let task = lock.withLock { () -> Process? in
            guard !finished, !cancelled else { return nil }
            cancelled = true
            self.timedOut = timedOut
            return process
        }
        guard let task, task.isRunning else { return }
        task.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        }
    }
}
