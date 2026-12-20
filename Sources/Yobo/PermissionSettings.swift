import AppKit
import SwiftUI

struct PermissionSettings: View {
    @ObservedObject var model: YoboModel
    @State private var expanded = Set<String>()
    @State private var showingApps = false
    @State private var pickerError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 8) {
                group("Apple 캘린더", id: "calendar", bundle: "com.apple.iCal", symbol: "calendar",
                      entries: CalendarOperation.allCases.map { .calendar($0) })
                HStack(spacing: 10) {
                    Image(systemName: "globe").font(.system(size: 17)).foregroundStyle(Palette.accent)
                        .frame(width: 26, height: 26)
                    Text(AgentPermission.webSearch.label).fontWeight(.semibold)
                    if model.agent == .claude || model.agent == .api {
                        Text("Codex 경유").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    policyMenu(.webSearch)
                }
                .padding(.horizontal, 14).frame(height: 50)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                group("Spotify", id: "spotify", bundle: MusicPlayer.spotify.bundleID, symbol: "music.note",
                      entries: [.spotifyStatus, .spotifyPlayback])
                group("Yobo", id: "yobo", bundle: Bundle.main.bundleIdentifier, symbol: "sparkles",
                      entries: [.timer, .note, .panels])
            }
            VStack(spacing: 8) {
                HStack {
                    Text("기기 제어 및 데이터 접근 · Codex").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.secondary)
                    Spacer()
                    Button { showingApps = true } label: { Label("앱 추가", systemImage: "plus") }
                        .buttonStyle(SettingsButtonStyle())
                }
                AppDropTarget(accept: addApps)
                ForEach(model.managedApps, id: \.self) { bundle in
                    let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
                    let title = url.map { FileManager.default.displayName(atPath: $0.path) } ?? bundle
                    group(title, id: "mac." + bundle, bundle: bundle, symbol: "macwindow",
                          entries: MacAccess.allCases.map { .mac(bundle, $0) })
                }
                if let pickerError { Text(pickerError).foregroundStyle(.secondary) }
            }
            .sheet(isPresented: $showingApps) {
                PermissionAppPicker(managed: model.managedApps, accept: addApps)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("macOS").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.secondary)
                HStack {
                    Text("손쉬운 사용")
                    Spacer()
                    if model.trusted {
                        Label("허용됨", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.accent)
                    }
                    Button("시스템 설정") { model.requestKeyboardPermission() }.buttonStyle(SettingsButtonStyle())
                }
                .padding(14)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .font(.system(size: 13))
    }

    /**
     * Resolves the owner of an operation for both edits and resets.
     *
     * Only Codex currently supports native Mac control.
     *
     * @param {AgentPermission} entry - Operation displayed in a permission card.
     * @returns {String} Provider key used to persist the decision.
     * @example
     * let owner = provider(for: .mac("com.apple.finder", .inspect))
     */
    private func provider(for entry: AgentPermission) -> String {
        if case .mac = entry { return AgentProvider.codex.rawValue }
        return model.permissionProvider
    }

    /**
     * Binds Mac operations to Codex and other permissions to the active agent.
     *
     * @param {AgentPermission} entry - Permission displayed beside the menu.
     * @returns {some View} The common three-choice menu with a status icon.
     * @example
     * policyMenu(.webSearch)
     */
    private func policyMenu(_ entry: AgentPermission) -> some View {
        let destination = provider(for: entry)
        let policy = model.policy(entry, for: destination)
        return SettingsMenu(selection: Binding(
            get: { model.policy(entry, for: destination) },
            set: { model.setPolicy($0, for: entry, provider: destination) }),
            title: entry.label, options: PermissionPolicy.allCases, width: 122,
            symbol: policy == .ask ? "questionmark.circle" : policy == .allow ? "checkmark.circle.fill" : "minus.circle.fill",
            tint: policy == .ask ? Palette.accent : policy == .allow ? .mint : .red) { $0.label }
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
                .padding(.horizontal, 14).frame(height: 50).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "펼쳐짐" : "접힘")
            if open {
                ForEach(entries, id: \.self) { entry in
                    Divider().padding(.leading, 50)
                    HStack {
                        Text(entry.label)
                        Spacer()
                        policyMenu(entry)
                    }
                    .frame(height: 44).padding(.leading, 50).padding(.trailing, 14)
                }
                if id.hasPrefix("mac."), let bundle {
                    HStack {
                        Spacer()
                        Button("권한 초기화 및 목록에서 제거") {
                            for entry in entries { model.setPolicy(.ask, for: entry, provider: provider(for: entry)) }
                            model.managedApps.removeAll { $0 == bundle }
                            expanded.remove(id)
                        }
                        .buttonStyle(SettingsButtonStyle())
                    }
                    .padding(.trailing, 14).padding(.bottom, 12)
                }
            }
        }
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
    }

    /**
     * Expands the selected app and dismisses the catalog after a valid drop.
     *
     * @param {URL[]} urls - Items from the app grid, Finder or the file panel.
     * @returns {Bool} Whether at least one app was recognized.
     * @example
     * let accepted = addApps([url])
     */
    private func addApps(_ urls: [URL]) -> Bool {
        guard let bundle = model.registerApps(urls) else {
            pickerError = "다른 Mac 앱을 선택해 주세요."
            return false
        }
        pickerError = nil
        showingApps = false
        expanded.insert("mac." + bundle)
        return true
    }
}
