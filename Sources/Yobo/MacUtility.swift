import AppKit
import EventKit
import ScreenCaptureKit
import Vision

enum MacOperation: String, Codable, CaseIterable, Sendable {
    case activeApp, selectedText, clipboard, finderSelection, screenText
    case downloads, createFolder, moveFile
    case reminders, addReminder, completeReminder
    case browserTab, pageText, openURL
    case volume, mute, arrangeWindow
    case shortcuts, runShortcut

    static let groups: [(title: String, icon: String, operations: [MacOperation])] = [
        ("작업 맥락", "viewfinder", [.activeApp, .selectedText, .clipboard, .finderSelection, .screenText]),
        ("다운로드 폴더", "folder", [.downloads, .createFolder, .moveFile]),
        ("미리 알림", "checklist", [.reminders, .addReminder, .completeReminder]),
        ("브라우저", "safari", [.browserTab, .pageText, .openURL]),
        ("시스템 제어", "desktopcomputer", [.volume, .mute, .arrangeWindow]),
        ("단축어", "square.stack.3d.up", [.shortcuts, .runShortcut])
    ]

    var label: String {
        switch self {
        case .activeApp: return "현재 앱 확인"
        case .selectedText: return "선택한 텍스트 읽기"
        case .clipboard: return "클립보드 텍스트 읽기"
        case .finderSelection: return "Finder 선택 항목 조회"
        case .screenText: return "화면 텍스트 인식"
        case .downloads: return "다운로드 목록 조회"
        case .createFolder: return "다운로드 폴더에 폴더 생성"
        case .moveFile: return "파일 이동 및 이름 변경"
        case .reminders: return "미완료 항목 조회"
        case .addReminder: return "미리 알림 추가"
        case .completeReminder: return "미리 알림 완료"
        case .browserTab: return "현재 탭 제목 및 주소 읽기"
        case .pageText: return "웹 페이지 본문 읽기"
        case .openURL: return "웹 주소 열기"
        case .volume: return "출력 음량 변경"
        case .mute: return "음소거 설정"
        case .arrangeWindow: return "현재 창 배치"
        case .shortcuts: return "단축어 목록 조회"
        case .runShortcut: return "단축어 실행"
        }
    }

    var readOnly: Bool {
        switch self {
        case .activeApp, .selectedText, .clipboard, .finderSelection, .screenText,
             .downloads, .reminders, .browserTab, .pageText, .shortcuts: return true
        default: return false
        }
    }
}

struct MacUtility: Sendable {
    let operation: MacOperation
    let value: String
    let extra: String

    static let definition: [String: Any] = [
        "type": "function", "name": "yobo_mac",
        "description": """
        Use relevant context only on user intent. activeApp, selectedText, clipboard, finderSelection (paths), screenText (OCR), browserTab (title and URL), pageText (accessible page text) refer to the user's context before opening Yobo.         downloads lists the Downloads folder or value subfolder. createFolder value=new folder name. moveFile value=existing filename, extra=new filename or folder/filename in Downloads. No deletion or overwrite.         reminders lists incomplete items. addReminder value=title extra=optional yyyy-MM-dd'T'HH:mm local due time. completeReminder value=exact unique title.         openURL value=http(s) URL. volume value=0..100, mute value=on/off, arrangeWindow value=left/right/maximize for the previous app.         shortcuts lists names. runShortcut value=exact shortcut name explicitly requested by user. Pass empty strings for unused fields.
        """,
        "inputSchema": ["type": "object", "additionalProperties": false, "required": ["action", "value", "extra"],
                        "properties": ["action": ["type": "string", "enum": MacOperation.allCases.map(\.rawValue)],
                                       "value": ["type": "string"], "extra": ["type": "string"]]] as [String: Any]
    ]

    /**
     * Validates a typed utility request before showing any permission prompt.
     *
     * Paths are restricted to visible direct children and one destination folder.
     *
     * @param {Object} arguments - Three strings from the provider tool call.
     * @example
     * let tool = MacUtility(["action": "mute", "value": "on", "extra": ""])
     */
    init?(_ arguments: [String: Any]) {
        guard arguments.count == 3, let raw = arguments["action"] as? String,
              let op = MacOperation(rawValue: raw), let input = arguments["value"] as? String,
              let detail = arguments["extra"] as? String,
              [input, detail].allSatisfy({ $0.count <= 500 && $0.rangeOfCharacter(from: .controlCharacters) == nil }),
              op == .moveFile || op == .addReminder || detail.isEmpty else { return nil }
        value = input.trimmingCharacters(in: .whitespaces)
        extra = detail.trimmingCharacters(in: .whitespaces)
        operation = op
        switch op {
        case .downloads, .createFolder, .moveFile:
            if op == .downloads && value.isEmpty { break }
            let parts = [value] + (op == .moveFile ? extra.components(separatedBy: "/") : [])
            guard parts.count <= 3, parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("/") && !$0.contains(":") }) else { return nil }
        case .addReminder, .completeReminder, .runShortcut:
            guard !value.isEmpty, op != .runShortcut || !value.hasPrefix("-") else { return nil }
            if !extra.isEmpty {
                let format = CalendarRequest.localTime
                guard let date = format.date(from: extra), format.string(from: date) == extra else { return nil }
            }
        case .volume:
            guard let amount = Int(value), (0...100).contains(amount) else { return nil }
        case .mute: guard ["on", "off"].contains(value) else { return nil }
        case .arrangeWindow: guard ["left", "right", "maximize"].contains(value) else { return nil }
        case .openURL:
            guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased()),
                  url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        default: guard value.isEmpty else { return nil }
        }
    }

    /**
     * Requests scoped permission before reading user data or performing an action.
     *
     * @async
     * @param {String} provider - Recipient frozen for this turn.
     * @param {YoboModel} model - Live policy and approval store.
     * @param {NSRunningApplication?} app - Application active before the island opened.
     * @returns {String} Bounded observation or a verified action receipt.
     * @throws {Error} Approval, system access or the requested operation failed.
     * @example
     * let receipt = try await tool.run(provider: "Codex", model: model, app: app)
     */
    @MainActor func run(provider: String, model: YoboModel, app: NSRunningApplication?) async throws -> String {
        var preview = [value, extra].filter { !$0.isEmpty }.joined(separator: " → ")
        if [.selectedText, .browserTab, .pageText, .arrangeWindow].contains(operation) {
            preview = [app?.localizedName ?? "이전 앱", preview].joined(separator: " ")
        }
        if operation == .screenText { preview = "포인터가 있는 화면 전체에서 텍스트를 인식해요." }
        if operation == .runShortcut { preview += "\n단축어에 포함된 모든 동작이 실행돼요." }
        if operation.readOnly { preview += "\n조회한 내용을 \(provider)에 전달해요." }
        try await AgentPermission.utility(operation).authorize(provider: provider, detail: preview, model: model)
        try Task.checkCancellation()
        let result: String
        switch operation {
        case .activeApp:
            guard let app, !app.isTerminated else { throw AgentError("이전 앱을 찾을 수 없어요.") }
            result = app.localizedName ?? app.bundleIdentifier ?? ""
        case .clipboard:
            result = NSPasteboard.general.string(forType: .string) ?? ""
        case .selectedText, .arrangeWindow, .pageText:
            guard let app, !app.isTerminated else { throw AgentError("이전 앱을 찾을 수 없어요.") }
            let pid = app.processIdentifier
            let browser = Self.browsers.contains(app.bundleIdentifier ?? "")
            let frames = NSScreen.screens.map { ($0.frame, $0.visibleFrame) }
            result = try await accessibility(pid, browser: browser, frames: frames)
        case .screenText:
            result = try await Self.recognizeScreen()
        case .downloads, .createFolder, .moveFile:
            let root = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            let work = Task.detached { try Task.checkCancellation(); return try files(in: root) }
            result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        case .reminders, .addReminder, .completeReminder:
            result = try await reminder()
        case .openURL:
            guard let url = URL(string: value), NSWorkspace.shared.open(url) else { throw AgentError("주소를 열지 못했어요.") }
            result = "브라우저에 열기를 요청했어요."
        case .browserTab:
            guard let id = app?.bundleIdentifier, app?.isTerminated == false,
                  Self.browsers.contains(id) else { throw AgentError("지원하는 브라우저에서 Yobo를 호출해 주세요.") }
            let tab = id == "com.apple.Safari" ? "current tab" : "active tab"
            let title = id == "com.apple.Safari" ? "name" : "title"
            result = try await Self.script("tell application id \"\(id)\" to return (\(title) of \(tab) of front window) & linefeed & (URL of \(tab) of front window)")
        case .finderSelection:
            result = try await Self.script("""
            tell application "Finder"
                set selectionText to ""
                repeat with f in (selection as alias list)
                    set selectionText to selectionText & (POSIX path of f) & linefeed
                end repeat
                return selectionText
            end tell
            """)
        case .volume, .mute:
            let command = operation == .volume ? "output volume \(Int(value)!)" : (value == "on" ? "with output muted" : "without output muted")
            result = try await Self.script("set volume \(command)\nreturn get volume settings")
        case .shortcuts, .runShortcut:
            result = try await Self.shortcut(operation == .shortcuts ? ["list"] : ["run", value])
        }
        try Task.checkCancellation()
        let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "조회된 내용이 없어요." }
        return text.count > 12000 ? String(text.prefix(12000)) + "\n(일부만 표시)" : text
    }

    /**
     * Lists or organizes local Downloads entries without replacing existing data.
     *
     * @param {URL} root - Downloads directory or an isolated test directory.
     * @returns {String} Visible names or the resulting relative path.
     * @throws {Error} Invalid path, symlink, existing destination or filesystem failure.
     * @example
     * let names = try tool.files(in: downloads)
     */
    func files(in root: URL) throws -> String {
        let fm = FileManager.default
        let source = root.appendingPathComponent(value)
        let error = AgentError("다운로드 폴더 안의 일반 파일과 폴더만 사용할 수 있어요.")
        guard [.downloads, .moveFile, .createFolder].contains(operation) else { throw error }
        if operation == .createFolder {
            try fm.createDirectory(at: source, withIntermediateDirectories: false)
            return "폴더 생성 완료 · " + value
        }
        if operation == .downloads {
            let folder = value.isEmpty ? root : source
            let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
            guard info.isDirectory == true, info.isSymbolicLink != true, info.isPackage != true else { throw error }
            let names = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                .map(\.lastPathComponent).sorted()
            return names.prefix(200).joined(separator: "\n") + (names.count > 200 ? "\n(200개만 표시)" : "")
        }
        let destination = root.appendingPathComponent(extra)
        let parent = try destination.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
        let file = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard file.isRegularFile == true, file.isSymbolicLink != true, parent.isDirectory == true,
              parent.isSymbolicLink != true, parent.isPackage != true, !fm.fileExists(atPath: destination.path) else { throw error }
        try Task.checkCancellation()
        try fm.moveItem(at: source, to: destination)
        return "이동 완료 · \(value) → \(extra)"
    }
}

extension MacUtility {
    static let browsers = ["com.apple.Safari", "com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser"]

    /**
     * Reads the selected text or first web area, or tiles a focused window.
     *
     * @async
     * @param {pid_t} pid - Original process identifier.
     * @param {Bool} browser - Whether the target supports the page reader.
     * @param {Array} frames - Screen and visible bounds sampled on the UI thread.
     * @returns {String} Accessible text or a positioning receipt.
     * @throws {Error} The app is unavailable, protected or does not support the operation.
     * @example
     * let text = try await tool.accessibility(pid, browser: true, frames: frames)
     */
    private func accessibility(_ pid: pid_t, browser: Bool, frames: [(CGRect, CGRect)]) async throws -> String {
        guard AXIsProcessTrusted() else { throw AgentError("기기 제어 및 데이터 접근에서 Yobo를 허용해 주세요.") }
        try Task.checkCancellation()
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.25)
        let error = AgentError("이 앱에서 요청한 내용에 접근할 수 없어요.")
        if operation == .selectedText {
            guard let focus = Self.attribute(root, kAXFocusedUIElementAttribute) as AXUIElement?,
                  Self.attribute(focus, kAXSubroleAttribute) as String? != kAXSecureTextFieldSubrole,
                  let selected = Self.attribute(focus, kAXSelectedTextAttribute) as String? else { throw error }
            return selected
        }
        guard let window = Self.attribute(root, kAXFocusedWindowAttribute) as AXUIElement? else { throw error }
        if operation == .pageText {
            guard browser else { throw error }
            var queue = [(window, false)]
            var lines = [String]()
            for _ in 0..<600 {
                try Task.checkCancellation()
                guard let (node, inside) = queue.popLast() else { break }
                let role: String? = Self.attribute(node, kAXRoleAttribute)
                if inside, role == kAXStaticTextRole, let line: String = Self.attribute(node, kAXValueAttribute) {
                    lines.append(line)
                }
                if let children: [AXUIElement] = Self.attribute(node, kAXChildrenAttribute) {
                    queue.append(contentsOf: children.prefix(600).reversed().map { ($0, inside || role == "AXWebArea") })
                }
            }
            guard !lines.isEmpty else { throw error }
            return lines.joined(separator: "\n")
        }
        guard let primary = frames.first?.0,
              let position: AXValue = Self.attribute(window, kAXPositionAttribute) else { throw error }
        var point = CGPoint.zero
        guard AXValueGetValue(position, .cgPoint, &point) else { throw error }
        let corner = CGPoint(x: point.x + 10, y: primary.maxY - point.y - 10)
        guard let frame = (frames.first { $0.0.contains(corner) } ?? frames.first)?.1 else { throw error }
        var size = CGSize(width: value == "maximize" ? frame.width : frame.width / 2, height: frame.height)
        point = CGPoint(x: value == "right" ? frame.midX : frame.minX, y: primary.maxY - frame.maxY)
        guard let bounds = AXValueCreate(.cgSize, &size), let origin = AXValueCreate(.cgPoint, &point),
              AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, bounds) == .success,
              AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, origin) == .success else { throw error }
        return "창 배치를 적용했어요."
    }

    /**
     * Fetches one AX property without requesting new system privileges.
     *
     * @param {AXUIElement} element - Target UI element.
     * @param {String} key - Attribute supplied by the caller.
     * @returns {T?} Typed value or nil when unavailable.
     * @example
     * let role: String? = attribute(element, kAXRoleAttribute)
     */
    private static func attribute<T>(_ element: AXUIElement, _ key: String) -> T? {
        var object: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &object) == .success else { return nil }
        return object as? T
    }

    /**
     * Recognizes Korean and English text locally from the display under the pointer.
     *
     * @async
     * @returns {String} OCR text without the screenshot or Yobo windows.
     * @throws {Error} Capture permission, display selection or recognition failed.
     * @example
     * let text = try await MacUtility.recognizeScreen()
     */
    private static func recognizeScreen() async throws -> String {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw AgentError("화면 기록 권한을 허용한 뒤 다시 시도해 주세요.")
        }
        let id = await MainActor.run {
            (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?
                .deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw AgentError("화면을 찾을 수 없어요.") }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = display.width
        config.height = display.height
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["ko-KR", "en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /**
     * Lists pending reminders, creates one, or completes a unique exact match.
     *
     * @async
     * @returns {String} Pending titles or a successful save receipt.
     * @throws {Error} Permission, reminder identity or storage validation failed.
     * @example
     * let receipt = try await tool.reminder()
     */
    @MainActor private func reminder() async throws -> String {
        let store = EKEventStore()
        guard try await store.requestFullAccessToReminders() else { throw AgentError("미리 알림 접근을 허용해 주세요.") }
        try Task.checkCancellation()
        let item: EKReminder
        if operation == .addReminder {
            guard let list = store.defaultCalendarForNewReminders() else { throw AgentError("미리 알림 기본 목록을 확인해 주세요.") }
            item = EKReminder(eventStore: store)
            item.calendar = list
            item.title = value
            if let date = CalendarRequest.localTime.date(from: extra) {
                item.dueDateComponents = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: date)
                item.addAlarm(EKAlarm(absoluteDate: date))
            }
        } else {
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            let items: [EKReminder]? = await withCheckedContinuation { continuation in
                store.fetchReminders(matching: predicate) { continuation.resume(returning: $0) }
            }
            guard let items else { throw AgentError("미리 알림을 조회하지 못했어요.") }
            if operation == .reminders {
                let format = CalendarRequest.localTime
                return items.prefix(100).map { reminder in
                    let due = reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                    return (reminder.title ?? "") + (due.map { " · " + format.string(from: $0) } ?? "")
                }.joined(separator: "\n")
            }
            let matches = items.filter { $0.title == value }
            guard matches.count == 1, let found = matches.first else { throw AgentError("일치하는 미완료 항목이 하나일 때만 완료할 수 있어요.") }
            item = found
            item.isCompleted = true
        }
        try Task.checkCancellation()
        try store.save(item, commit: true)
        return operation.label + " · " + value
    }

    /**
     * Runs a fixed AppleScript off the UI thread and checks the system result.
     *
     * @async
     * @param {String} source - Internal template using only enumerated or numeric values.
     * @returns {String} Plain text returned by the target app.
     * @throws {Error} The automation request was declined or failed.
     * @example
     * let result = try await MacUtility.script("return 1")
     */
    private static func script(_ source: String) async throws -> String {
        try await execute("/usr/bin/osascript", ["-e", "with timeout of 15 seconds\n" + source + "\nend timeout"])
    }

    /**
     * Dispatches a Shortcuts command without passing the name through a shell.
     *
     * @async
     * @param {String[]} arguments - List command or run and a validated name.
     * @returns {String} Names or completion status, excluding shortcut output.
     * @throws {Error} The requested shortcut failed.
     * @example
     * let names = try await MacUtility.shortcut(["list"])
     */
    private static func shortcut(_ arguments: [String]) async throws -> String {
        try await execute("/usr/bin/shortcuts", arguments)
    }

    /**
     * Collects utility output without blocking the main actor or inheriting stdin.
     *
     * @async
     * @param {String} executable - Fixed system utility path.
     * @param {String[]} arguments - Validated individual command arguments.
     * @returns {String} Standard output or confirmation of shortcut completion.
     * @throws {Error} Execution failed or was cancelled.
     * @example
     * let text = try await execute("/usr/bin/shortcuts", ["list"])
     */
    private static func execute(_ executable: String, _ arguments: [String]) async throws -> String {
        let task = Process()
        let pipe = Pipe()
        let running = arguments.first == "run"
        task.executableURL = URL(fileURLWithPath: executable)
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        if running { task.standardOutput = FileHandle.nullDevice } else { task.standardOutput = pipe }
        task.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try task.run()
        return try await withTaskCancellationHandler {
            let data = running ? Data() : pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            try Task.checkCancellation()
            guard task.terminationStatus == 0 else { throw AgentError("작업을 실행하지 못했어요. 앱 상태와 macOS 자동화 권한을 확인해 주세요.") }
            return running ? "단축어 실행을 마쳤어요." : String(decoding: data, as: UTF8.self)
        } onCancel: {
            if task.isRunning { task.terminate() }
        }
    }
}
