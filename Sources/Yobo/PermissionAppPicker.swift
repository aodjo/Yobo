import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PermissionApp: Identifiable, Sendable {
    let id: String
    let url: URL
    let name: String

    /**
     * Resolves a local Mac application without launching it.
     *
     * Finder drops and catalog entries share the same checks. Documents,
     * incomplete bundles and Yobo itself are excluded.
     *
     * @param {URL} source - File URL received from the picker or a drag.
     * @example
     * let app = PermissionApp(URL(fileURLWithPath: "/Applications/Safari.app"))
     */
    init?(_ source: URL) {
        guard source.isFileURL else { return nil }
        let path = source.resolvingSymlinksInPath()
        guard path.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: path), let identifier = bundle.bundleIdentifier,
              !identifier.isEmpty, identifier != Bundle.main.bundleIdentifier,
              identifier != "dev.aodjo.Yobo",
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        id = identifier
        url = path
        let display = FileManager.default.displayName(atPath: path.path)
        name = display.hasSuffix(".app") ? String(display.dropLast(4)) : display
    }

    /**
     * Combines running apps with the standard application directories.
     *
     * Prefer running copies and skip nested app contents. Limit folder traversal
     * to one extra level for Utilities and vendor suites.
     *
     * @param {URL[]} running - Visible app locations captured on the main actor.
     * @returns {PermissionApp[]} Unique apps sorted by running state and localized name.
     * @example
     * let apps = PermissionApp.catalog(running: [])
     */
    static func catalog(running: [URL]) -> [PermissionApp] {
        let manager = FileManager.default
        let roots = manager.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask, .systemDomainMask])
        var urls = running
        for root in roots {
            guard let files = manager.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                               options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in files {
                if files.level >= 2 || url.pathExtension.lowercased() == "app" { files.skipDescendants() }
                if url.pathExtension.lowercased() == "app" { urls.append(url) }
            }
        }
        var seen = Set<String>()
        let active = Set(running)
        return urls.compactMap(PermissionApp.init).filter { seen.insert($0.id).inserted }.sorted {
            let lhs = active.contains($0.url), rhs = active.contains($1.url)
            if lhs != rhs { return lhs }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

extension YoboModel {
    /**
     * Registers apps for configuration without granting access or touching files.
     *
     * Existing decisions survive repeated drops and multiple copies of an app.
     *
     * @param {URL[]} urls - Local app URLs selected or dropped together.
     * @returns {String?} First valid identifier to expand, or nil for an invalid selection.
     * @example
     * let selected = model.registerApps([url])
     */
    func registerApps(_ urls: [URL]) -> String? {
        let ids = urls.compactMap { PermissionApp($0)?.id }
        var seen = Set(managedApps)
        let additions = ids.filter { seen.insert($0).inserted }
        if !additions.isEmpty { managedApps.insert(contentsOf: additions, at: 0) }
        return ids.first
    }
}

struct AppDropTarget: View {
    let accept: ([URL]) -> Bool
    @State private var targeted = false
    @Environment(\.settingsReduceMotion) private var reduced

    var body: some View {
        Label(targeted ? "놓아서 추가" : "여기로 앱을 드래그하세요", systemImage: "plus.app")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(targeted ? Palette.accent : Palette.secondary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Palette.accent.opacity(targeted ? 0.14 : 0.035), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Palette.accent.opacity(targeted ? 0.95 : 0.32), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            .contentShape(Rectangle())
            .dropDestination(for: URL.self) { urls, _ in accept(urls) } isTargeted: { targeted = $0 }
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: targeted)
    }
}

struct PermissionAppPicker: View {
    let managed: [String]
    let accept: ([URL]) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var apps: [PermissionApp]?
    @State private var query = ""
    @State private var invalid = false
    @State private var hovered: String?

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("앱 추가").font(.headline)
                Spacer()
                Button("Finder에서 선택") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.applicationBundle]
                    panel.allowsMultipleSelection = true
                    panel.directoryURL = URL(fileURLWithPath: "/Applications")
                    panel.prompt = "추가"
                    if panel.runModal() == .OK { invalid = !accept(panel.urls) }
                }.buttonStyle(SettingsButtonStyle())
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(SettingsButtonStyle())
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("앱 검색", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("검색어 지우기")
                }
            }
            .padding(10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
            if let apps {
                let results = apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                        ForEach(results) { app in
                            Button { invalid = !accept([app.url]) } label: {
                                VStack(spacing: 4) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                        .resizable().frame(width: 44, height: 44)
                                        .overlay(alignment: .bottomTrailing) {
                                            if managed.contains(app.id) {
                                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.black, Palette.accent)
                                            }
                                        }
                                    Text(app.name).font(.system(size: 11)).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 7)
                                .background(.white.opacity(hovered == app.id ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 10))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(app.name)
                            .onHover { inside in hovered = inside ? app.id : nil }
                            .draggable(app.url) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 48, height: 48)
                            }
                        }
                    }.padding(.horizontal, 6)
                }.overlay { if results.isEmpty { Text("검색 결과 없음").foregroundStyle(.secondary) } }
            } else {
                ProgressView().frame(maxHeight: .infinity)
            }
            if invalid { Text("Mac 앱을 선택해 주세요.").foregroundStyle(.secondary) }
            AppDropTarget { urls in
                invalid = !accept(urls)
                return !invalid
            }
        }
        .padding(20).frame(width: 500, height: 438)
        .preferredColorScheme(.dark)
        .task {
            let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleURL)
            apps = await Task.detached(priority: .userInitiated) { PermissionApp.catalog(running: running) }.value
        }
    }
}
