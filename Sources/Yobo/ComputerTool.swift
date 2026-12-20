import AppKit
import SwiftUI
import ApplicationServices

final class ComputerTool {
    static let definition: [String: Any] = [
        "type": "function", "name": "yobo_computer",
        "description": "Use macOS apps only on explicit user request. open an installed app in the background by bundle ID, inspect its current window by bundle ID, then press a button or replace a text field using a returned element number. Inspect again after changes. Use 0 for unused element and empty string for unused text. Never enter secrets or execute code. Stop if declined.",
        "inputSchema": [
            "type": "object", "additionalProperties": false,
            "properties": [
                "action": ["type": "string", "enum": ["open", "inspect", "press", "replace"]],
                "bundleID": ["type": "string"], "element": ["type": "integer"], "text": ["type": "string"]
            ], "required": ["action", "bundleID", "element", "text"]
        ] as [String: Any]
    ]

    private var elements: [Int: (AXUIElement, String)] = [:]
    private var inspectedPID: pid_t?
    private var denied = false
    var policyLookup: MacPolicyLookup?

    /**
     * Handles a single scoped macOS request on the transport worker.
     *
     * Element handles belong to the most recently approved window inspection.
     * Refusal ends computer access for this turn. No shell or global keystrokes
     * are used, so changing focus cannot redirect input into another app.
     *
     * @param {Object} arguments - Action, bundle ID, element number and text.
     * @param {Function} check - Throws if the originating turn has ended.
     * @returns {Object} A dynamic tool reply containing only approved output.
     * @throws {Error} The turn timed out or was cancelled.
     * @example
     * let result = try tool.call(arguments, check: checkCancellation)
     */
    func call(_ arguments: [String: Any], check: @escaping () throws -> Void) throws -> [String: Any] {
        guard !denied, let action = arguments["action"] as? String,
              let bundle = arguments["bundleID"] as? String, !bundle.isEmpty,
              bundle != Bundle.main.bundleIdentifier, let number = arguments["element"] as? Int,
              let text = arguments["text"] as? String, text.count <= 2000,
              ["open", "inspect", "press", "replace"].contains(action) else {
            return reply("Unavailable or invalid action.")
        }
        try check()
        let access: MacAccess = action == "open" ? .launch : action == "inspect" ? .inspect : .control
        let decision = { [weak self] in
            DispatchQueue.main.sync { self?.policyLookup?(bundle, access) ?? .ask }
        }
        guard decision() != .deny else {
            denied = true
            return reply("Blocked by Yobo app permissions. Stop.")
        }
        if action == "open" {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return reply("App not installed.") }
            guard try approve("앱 열기", detail: url.path, policy: decision, check: check) else { return reply("Declined. Stop.") }
            if !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty {
                return reply("Already running.", success: true)
            }
            try check()
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            let completed = DispatchSemaphore(value: 0)
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in completed.signal() }
            while completed.wait(timeout: .now() + 0.2) == .timedOut { try check() }
            let launched = !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
            return reply(launched ? "App running." : "Background launch failed.", success: launched)
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return reply("Open the app first.") }
        guard AXIsProcessTrusted() else { return reply("시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 Yobo를 허용해 주세요.") }
        let name = "\(app.localizedName ?? bundle) (\(bundle))"
        if action == "inspect" {
            elements.removeAll()
            inspectedPID = nil
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.5)
            let windows = attribute(root, "AXWindows") as? [AXUIElement]
            guard let window = attribute(root, "AXFocusedWindow") ?? attribute(root, "AXMainWindow") ?? windows?.first,
                  CFGetTypeID(window) == AXUIElementGetTypeID() else { return reply("No accessible window.") }
            var queue = [window as! AXUIElement]
            var lines: [String] = []
            var index = 0
            while index < queue.count && lines.count < 100 {
                try check()
                let item = queue[index]
                index += 1
                guard let label = describe(item) else { continue }
                if label.contains(" ") || label == "AXTextField" || label == "AXTextArea" {
                    elements[index] = (item, label)
                    lines.append("\(index) \(label)")
                }
                if queue.count < 350, let children = attribute(item, "AXChildren") as? [AXUIElement] {
                    queue.append(contentsOf: children.prefix(350 - queue.count))
                }
            }
            let output = lines.joined(separator: "\n")
            guard !output.isEmpty else { return reply("No readable controls.") }
            guard try approve("\(name) · 창 내용을 Codex에 보낼까요?", detail: output, policy: decision, check: check) else { return reply("Declined. Stop.") }
            inspectedPID = app.processIdentifier
            return reply(output, success: true)
        }
        guard inspectedPID == app.processIdentifier, let (item, label) = elements[number],
              describe(item) == label else { return reply("Inspect the window again.") }
        let pressing = action == "press"
        let role = attribute(item, "AXRole") as? String ?? ""
        guard pressing ? ["AXButton", "AXCheckBox", "AXRadioButton", "AXLink", "AXMenuButton"].contains(role)
                       : ["AXTextField", "AXTextArea", "AXSearchField"].contains(role) else { return reply("Unsupported control.") }
        if !pressing, let value = attribute(item, "AXValue") as? String, value.count > 240 {
            return reply("Cannot safely preview a full replacement of this long field.")
        }
        let detail = pressing ? label : label + "\n\n새 내용\n" + text
        guard try approve(name + (pressing ? " · 누르기" : " · 내용 전체 교체"), detail: detail, policy: decision, check: check) else { return reply("Declined. Stop.") }
        inspectedPID = nil
        guard !app.isTerminated, describe(item) == label else { return reply("Control changed. Inspect again.") }
        try check()
        let result = pressing ? AXUIElementPerformAction(item, kAXPressAction as CFString)
                              : AXUIElementSetAttributeValue(item, kAXValueAttribute as CFString, text as CFString)
        return reply(result == .success ? "Action performed." : "Action failed.", success: result == .success)
    }

    /**
     * Reads a native accessibility attribute without prompting for permission.
     *
     * @param {AXUIElement} item - A control in the requested app.
     * @param {String} key - The native attribute name.
     * @returns {CFTypeRef?} The available value or nil for inaccessible controls.
     * @example
     * let role = attribute(item, "AXRole")
     */
    private func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success else { return nil }
        return value
    }

    /**
     * Labels a control for both the user preview and the model.
     *
     * Secure fields and unreadable nodes are skipped with their subtrees.
     *
     * @param {AXUIElement} item - A window or descendant control.
     * @returns {String?} A bounded description or nil for excluded nodes.
     * @example
     * let label = describe(button)
     */
    private func describe(_ item: AXUIElement) -> String? {
        guard let role = attribute(item, "AXRole") as? String,
              attribute(item, "AXSubrole") as? String != "AXSecureTextField" else { return nil }
        var parts = [role]
        for key in ["AXTitle", "AXDescription", "AXValue"] {
            if let value = attribute(item, key) as? String, !value.isEmpty, !parts.contains(value) {
                parts.append(String(value.prefix(240)))
            }
        }
        if ["AXCheckBox", "AXRadioButton"].contains(role), let value = attribute(item, "AXValue") as? NSNumber {
            parts.append(value.boolValue ? "checked" : "unchecked")
        }
        return parts.joined(separator: " ")
    }

    /**
     * Shows the exact action or outbound text on the main thread.
     *
     * Cancellation removes the inline prompt and prevents late approvals.
     *
     * @param {String} title - App identity and operation.
     * @param {String} detail - The content to review before approval.
     * @param {Function} policy - Reads the current app and operation preference.
     * @param {Function} check - Validates that the request is still active.
     * @returns {Bool} True for saved or one-time approval.
     * @throws {Error} The request expired before confirmation.
     * @example
     * let accepted = try approve(title, detail: preview, policy: decision, check: check)
     */
    private func approve(_ title: String, detail: String, policy: () -> PermissionPolicy, check: @escaping () throws -> Void) throws -> Bool {
        try check()
        switch policy() {
        case .allow: return true
        case .deny: denied = true; return false
        case .ask: break
        }
        let request = ComputerApproval.Request(title: title, detail: detail)
        DispatchQueue.main.sync {
            let approval = ComputerApproval.shared
            if let old = approval.pending { approval.resolve(old, allow: false) }
            approval.pending = request
        }
        defer {
            DispatchQueue.main.sync {
                if ComputerApproval.shared.pending === request { ComputerApproval.shared.pending = nil }
            }
        }
        while request.completed.wait(timeout: .now() + 0.2) == .timedOut { try check() }
        try check()
        let allowed = DispatchQueue.main.sync { request.allowed } && policy() != .deny
        denied = !allowed
        return allowed
    }

    /**
     * Encodes a tool result for Codex without adding it to the transcript.
     *
     * @param {String} text - Approved data or an actionable error.
     * @param {Bool} [success=false] - Whether the operation succeeded.
     * @returns {Object} An app-server dynamic tool result.
     * @example
     * let error = reply("No window.")
     */
    private func reply(_ text: String, success: Bool = false) -> [String: Any] {
        ["success": success, "contentItems": [["type": "inputText", "text": text]]]
    }
}

@MainActor
final class ComputerApproval: ObservableObject {
    static let shared = ComputerApproval()
    @Published var pending: Request?

    final class Request {
        let title: String
        let detail: String
        let completed = DispatchSemaphore(value: 0)
        let allowsPersistence: Bool
        var remembered = false
        var allowed = false

        /**
         * Creates a one-shot preview without activating the island.
         *
         * @param {String} title - The app and requested action.
         * @param {String} detail - Exact information to review.
         * @param {Bool} [allowsPersistence=false] - Enables a persistent utility decision.
         * @example
         * let request = Request(title: "Finder", detail: "Open")
         */
        init(title: String, detail: String, allowsPersistence: Bool = false) {
            self.allowsPersistence = allowsPersistence
            self.title = title
            self.detail = detail
        }
    }

    /**
     * Resolves only the visible request, ignoring stale approval clicks.
     *
     * @param {Request} request - The preview the user actually saw.
     * @param {Bool} allow - Whether to authorize this operation.
     * @param {Bool} [remember=false] - Persist only eligible approvals, never denials.
     * @returns {Void} No value. The transport worker resumes.
     * @example
     * approval.resolve(request, allow: false)
     */
    func resolve(_ request: Request, allow: Bool, remember: Bool = false) {
        guard pending === request else { return }
        request.allowed = allow
        request.remembered = allow && remember && request.allowsPersistence
        pending = nil
        request.completed.signal()
    }
}

struct ComputerApprovalView: View {
    @ObservedObject private var approval = ComputerApproval.shared

    var body: some View {
        if let request = approval.pending {
            VStack(alignment: .leading, spacing: 8) {
                Text(request.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                ScrollView {
                    Text(verbatim: request.detail).font(.system(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(ObjectIdentifier(request))
                HStack {
                    Spacer()
                    Button(request.allowsPersistence ? "취소" : "거절") { approval.resolve(request, allow: false) }
                    Button("한 번 허용") { approval.resolve(request, allow: true) }
                        .buttonStyle(.borderedProminent).tint(Palette.accent).foregroundStyle(.black)
                    if request.allowsPersistence {
                        Button("계속 허용") { approval.resolve(request, allow: true, remember: true) }
                    }
                }
                .controlSize(.small)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 27).padding(.top, 18).padding(.bottom, 30)
            .background(Palette.background)
        }
    }
}
