import AppKit
import SwiftUI

struct YoboRelease: Decodable, Equatable {
    let tag: String
    let draft: Bool
    let prerelease: Bool

    enum CodingKeys: String, CodingKey {
        case tag = "tag_name", draft, prerelease
    }

    /**
     * Normalizes numeric release tags before comparing them.
     *
     * Accepts an optional v prefix and fills omitted minor and patch numbers
     * with zero. Rejects signs, empty components and prerelease suffixes.
     * @param {String} tag - Git tag or bundle marketing version.
     * @returns {[Int]?} Three numeric components or nil for an unsupported tag.
     * @example
     * YoboRelease.components("v1.2")
     */
    static func components(_ tag: String) -> [Int]? {
        let raw = tag.first == "v" || tag.first == "V" ? tag.dropFirst() : tag[...]
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 3 else { return nil }
        var result = [0, 0, 0]
        for (index, part) in parts.enumerated() {
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else { return nil }
            result[index] = n
        }
        return result
    }

    /**
     * Resolves only a newer stable tag on Yobo's own GitHub release page.
     *
     * The remote payload cannot supply a destination or a command to execute.
     * @param {String} installed - Version from the running app bundle.
     * @returns {URL?} Release page when an upgrade is available.
     * @example
     * release.page(after: "0.1.0")
     */
    func page(after installed: String) -> URL? {
        guard !draft, !prerelease, let current = Self.components(installed),
              let remote = Self.components(tag), current.lexicographicallyPrecedes(remote) else { return nil }
        return URL(string: "https://github.com/aodjo/Yobo/releases/tag/\(tag)")
    }

    /**
     * Fetches the public repository's most recent published release.
     *
     * A repository with no releases returns 404. Other HTTP errors remain
     * distinguishable from an empty release history for manual retries.
     * @async
     * @returns {YoboRelease?} Release metadata, or nil before the first release.
     * @throws {Error} Transport, HTTP or decoding failure.
     * @example
     * let release = try await YoboRelease.latest()
     */
    static func latest() async throws -> YoboRelease? {
        let url = URL(string: "https://api.github.com/repos/aodjo/Yobo/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("Yobo-macOS", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 404: return nil
        case 200: return try JSONDecoder().decode(Self.self, from: data)
        default: throw URLError(.badServerResponse)
        }
    }
}

@MainActor
final class AppUpdates: ObservableObject {
    let installed: String
    @Published private(set) var checking = false
    @Published private(set) var status: String?
    private let defaults: UserDefaults
    private var schedule: Task<Void, Never>?
    private var panel: NSPanel?
    private let fetch: () async throws -> YoboRelease?
    private static let interval: TimeInterval = 24 * 60 * 60 /** Minimum delay between successful automatic checks. */

    /**
     * Binds one updater to the application's preferences without starting a request.
     * @param {UserDefaults} defaults - Stores the last check and skipped tag.
     * @param {String?} [installed=nil] - Optional test version overriding the bundle.
     * @param {Closure} [fetch=YoboRelease.latest] - Release metadata provider.
     * @example
     * let updates = AppUpdates(defaults: .standard)
     */
    init(defaults: UserDefaults, installed: String? = nil,
         fetch: @escaping () async throws -> YoboRelease? = YoboRelease.latest) {
        self.defaults = defaults
        self.installed = installed ?? Bundle.main.yoboVersion
        self.fetch = fetch
    }

    /**
     * Starts a single low-frequency check loop after the island has launched.
     *
     * The persisted date also throttles restarts. Hourly wakeups allow retries
     * after offline launches without requiring the user to quit the app.
     * @returns {Void} Starts polling in the background.
     * @example
     * updates.start()
     */
    func start() {
        guard schedule == nil else { return }
        schedule = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                await self?.check(manual: false)
                do { try await Task.sleep(for: .seconds(3600)) } catch { return }
            }
        }
    }

    /**
     * Stops scheduled requests and removes any visible update panel.
     * @returns {Void} Releases the panel without changing reminder preferences.
     * @example
     * updates.stop()
     */
    func stop() {
        schedule?.cancel()
        schedule = nil
        panel?.close()
        panel = nil
    }

    /**
     * Checks for an upgrade while keeping automatic failures silent.
     *
     * Explicit checks bypass the daily limit and skipped version preference.
     * An existing popup is reused while visible.
     * @async
     * @param {Bool} manual - Whether the settings button initiated the request.
     * @returns {Void} Updates settings feedback and presents eligible releases.
     * @example
     * await updates.check(manual: true)
     */
    func check(manual: Bool) async {
        guard !checking else { return }
        if !manual, let last = defaults.object(forKey: "updates.lastCheck") as? Date,
           (0..<Self.interval).contains(-last.timeIntervalSinceNow) { return }
        guard YoboRelease.components(installed) != nil else {
            if manual { status = "앱 버전을 확인할 수 없어요." }
            return
        }
        checking = true
        defer { checking = false }
        do {
            let release = try await fetch()
            try Task.checkCancellation()
            if let release, YoboRelease.components(release.tag) == nil { throw URLError(.cannotParseResponse) }
            defaults.set(Date(), forKey: "updates.lastCheck")
            guard let release, let url = release.page(after: installed) else {
                status = manual ? (release == nil ? "아직 공개된 버전이 없어요." : "최신 버전이에요.") : nil
                return
            }
            status = "새 버전 \(release.tag)"
            guard manual || defaults.string(forKey: "updates.skipped") != release.tag else { return }
            present(tag: release.tag, url: url)
        } catch {
            if manual { status = "업데이트를 확인하지 못했어요. 다시 시도해 주세요." }
        }
    }

    /**
     * Shows the release without interrupting typing in another application.
     *
     * The nonactivating panel lets the user defer, skip this tag, or open
     * GitHub. No executable is downloaded or installed by the updater.
     * @param {String} tag - Validated release tag.
     * @param {URL} url - Corresponding GitHub release page.
     * @returns {Void} Keeps one panel alive until dismissed.
     * @example
     * present(tag: release.tag, url: page)
     */
    private func present(tag: String, url: URL) {
        if let panel, panel.isVisible, panel.identifier?.rawValue == "yobo.update.\(tag)" {
            panel.orderFrontRegardless()
            return
        }
        panel?.close()
        let window = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
                             backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("yobo.update.\(tag)")
        window.title = "Yobo 업데이트"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.animationBehavior = .alertPanel
        let content = VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            Text("Yobo 업데이트").font(.title2.bold())
            Text("현재 \(installed)  →  \(tag)").foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("이 버전 건너뛰기") { [weak self, weak window] in
                    self?.defaults.set(tag, forKey: "updates.skipped")
                    window?.close()
                }
                Button("나중에") { [weak window] in window?.close() }.keyboardShortcut(.cancelAction)
                Button("GitHub에서 보기") { [weak window] in
                    if NSWorkspace.shared.open(url) { window?.close() }
                }.buttonStyle(SettingsButtonStyle(primary: true))
            }
            .buttonStyle(SettingsButtonStyle())
            .padding(.top, 12)
        }
        .padding(28).fixedSize()
        let host = NSHostingView(rootView: content)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.center()
        panel = window
        window.orderFrontRegardless()
    }
}

struct UpdateSettingsRow: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Yobo \(updates.installed)")
                if let status = updates.status, !updates.checking {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button(updates.checking ? "확인 중…" : "업데이트 확인") {
                Task { await updates.check(manual: true) }
            }
            .buttonStyle(SettingsButtonStyle())
            .disabled(updates.checking)
        }
        .padding(16)
    }
}

extension Bundle {
    /** Marketing version shared by release checks, lyrics requests and agent sessions. */
    var yoboVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }
}
