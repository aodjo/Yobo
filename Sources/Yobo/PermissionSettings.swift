import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PermissionSettings: View {
    @ObservedObject var model: YoboModel
    @State private var selectedProvider: String?
    @State private var expanded = Set(["calendar"])
    @State private var pickerError: String?

    private var providers: [String] {
        let primary = [AgentProvider.codex.rawValue, AgentProvider.claude.rawValue, model.apiProvider]
        return primary + model.permissions.keys.filter { !primary.contains($0) }.sorted()
    }

    private var provider: String {
        if let selectedProvider, providers.contains(selectedProvider) { return selectedProvider }
        return model.permissionProvider
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("권한을 설정할 Agent").fontWeight(.medium)
                Spacer()
                Picker("Agent", selection: Binding(get: { provider }, set: { selectedProvider = $0 })) {
                    ForEach(providers, id: \.self) { name in
                        Text(name.replacingOccurrences(of: "/chat/completions", with: "")).tag(name)
                    }
                }
                .labelsHidden().frame(width: provider.hasPrefix("API") ? 260 : 128)
                .help(provider)
            }
            VStack(spacing: 8) {
                group("Apple 캘린더", id: "calendar", bundle: "com.apple.iCal", symbol: "calendar",
                      entries: CalendarOperation.allCases.map { .calendar($0) })
                group("Spotify", id: "spotify", bundle: MusicPlayer.spotify.bundleID, symbol: "music.note",
                      entries: [.spotifyStatus, .spotifyPlayback])
                group("Yobo", id: "yobo", bundle: Bundle.main.bundleIdentifier, symbol: "sparkles",
                      entries: [.timer, .note, .panels])
            }
            if provider == AgentProvider.codex.rawValue {
                VStack(spacing: 8) {
                    HStack {
                        Text("Mac 앱 조작").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.secondary)
                        Spacer()
                        Button { chooseApp() } label: { Label("앱 추가", systemImage: "plus") }
                            .controlSize(.small)
                    }
                    ForEach(model.managedApps, id: \.self) { bundle in
                        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
                        let title = url.map { FileManager.default.displayName(atPath: $0.path) } ?? bundle
                        group(title, id: "mac." + bundle, bundle: bundle, symbol: "macwindow",
                              entries: MacAccess.allCases.map { .mac(bundle, $0) })
                    }
                    if let pickerError { Text(pickerError).foregroundStyle(.secondary) }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("macOS").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.secondary)
                HStack {
                    Text("손쉬운 사용")
                    Spacer()
                    if model.trusted {
                        Label("허용됨", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.accent)
                    }
                    Button("시스템 설정") { model.requestKeyboardPermission() }.controlSize(.small)
                }
                .padding(14)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .font(.system(size: 13))
    }

    /**
     * Displays the operation choices for a utility or a specific Mac application.
     *
     * Expanding a card does not switch the active agent or grant any access.
     *
     * @param {String} title - Localized app name.
     * @param {String} id - Stable expansion key.
     * @param {String?} bundle - App identifier for its native icon.
     * @param {String} symbol - Symbol to use when the app is unavailable.
     * @param {AgentPermission[]} entries - Configurable operations for this app.
     * @returns {some View} An expandable permission card.
     * @example
     * group("Yobo", id: "yobo", bundle: nil, symbol: "sparkles", entries: [.note])
     */
    private func group(_ title: String, id: String, bundle: String?, symbol: String, entries: [AgentPermission]) -> some View {
        let open = expanded.contains(id)
        let destination = provider
        return VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: model.reduceMotion ? 0.05 : 0.18)) {
                    if open { expanded.remove(id) } else { expanded.insert(id) }
                }
            } label: {
                HStack(spacing: 10) {
                    if let bundle, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 26, height: 26)
                    } else {
                        Image(systemName: symbol).frame(width: 26, height: 26)
                    }
                    Text(title).fontWeight(.semibold).lineLimit(1).help(bundle ?? title)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.horizontal, 14).frame(height: 46).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "펼쳐짐" : "접힘")
            if open {
                ForEach(entries, id: \.self) { entry in
                    Divider().padding(.leading, 50)
                    HStack {
                        Text(entry.label)
                        Spacer()
                        Picker(entry.label, selection: Binding(
                            get: { model.policy(entry, for: destination) },
                            set: { model.setPolicy($0, for: entry, provider: destination) })) {
                                ForEach(PermissionPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            .labelsHidden().controlSize(.small).frame(width: 110)
                    }
                    .frame(height: 36).padding(.leading, 50).padding(.trailing, 14)
                }
                if id.hasPrefix("mac."), let bundle {
                    HStack {
                        Spacer()
                        Button("권한 초기화 및 목록에서 제거") {
                            for entry in entries { model.setPolicy(.ask, for: entry, provider: destination) }
                            model.managedApps.removeAll { $0 == bundle }
                            expanded.remove(id)
                        }
                        .controlSize(.small)
                    }
                    .padding(.trailing, 14).padding(.bottom, 12)
                }
            }
        }
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }

    /**
     * Adds an installed app by bundle identifier without opening or authorizing it.
     *
     * Duplicate selections expand the existing card and retain its decisions.
     *
     * @returns {Void} Cancelling leaves the saved list intact.
     * @example
     * chooseApp()
     */
    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "추가"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundle = Bundle(url: url)?.bundleIdentifier, bundle != Bundle.main.bundleIdentifier else {
            pickerError = "다른 Mac 앱을 선택해 주세요."
            return
        }
        pickerError = nil
        if !model.managedApps.contains(bundle) { model.managedApps.append(bundle) }
        expanded.insert("mac." + bundle)
    }
}
