import AppKit
import SwiftUI

enum SettingsCategory: String, CaseIterable {
    case general, agent, motion, dropfile, focus

    var title: String {
        switch self {
        case .general: return "일반"
        case .agent: return "Agent"
        case .motion: return "움직임"
        case .dropfile: return "Dropfile"
        case .focus: return "Focus"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .agent: return "bubble.left.and.bubble.right.fill"
        case .motion: return "sparkles"
        case .dropfile: return "tray.and.arrow.down.fill"
        case .focus: return "timer"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .agent: return .indigo
        case .motion: return Color(red: 0.47, green: 0.38, blue: 0.88)
        case .dropfile: return Color(red: 0.90, green: 0.61, blue: 0.19)
        case .focus: return Color(red: 0.25, green: 0.64, blue: 0.47)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: YoboModel
    @State private var category: SettingsCategory

    /**
     * Creates categorized settings backed by the island's live model.
     *
     * Category selection is retained while the window is closed. Preference edits
     * use the existing persistence paths and never replace the island's utility.
     *
     * @param {YoboModel} model - The preferences and original-file references to edit.
     * @param {SettingsCategory} [category=.general] - The initial sidebar selection.
     * @example
     * SettingsView(model: model)
     */
    init(model: YoboModel, category: SettingsCategory = .general) {
        self.model = model
        _category = State(initialValue: category)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    Text(category.title)
                        .font(.system(size: 24, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    categoryContent
                }
                .padding(.horizontal, 32)
                .padding(.top, 50)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Color(red: 0.105, green: 0.105, blue: 0.115))
        }
        .frame(minWidth: 760, minHeight: 500)
        .environment(\.colorScheme, .dark)
        .tint(Palette.accent)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 9) {
                YoboMark(small: true)
                Text("Yobo").font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.8))
            .padding(.horizontal, 14)
            VStack(spacing: 4) {
                ForEach(SettingsCategory.allCases, id: \.self) { item in
                    Button { category = item } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(item.color, in: RoundedRectangle(cornerRadius: 6))
                            Text(item.title).font(.system(size: 13, weight: .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.white.opacity(category == item ? 0.95 : 0.72))
                        .padding(.horizontal, 10)
                        .frame(height: 40)
                        .background(.white.opacity(category == item ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityAddTraits(category == item ? .isSelected : [])
                    .accessibilityIdentifier("settings.category.\(item.rawValue)")
                }
            }
            Spacer(minLength: 24)
            Button { NSApp.terminate(nil) } label: {
                Label("Yobo 종료", systemImage: "power")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.43))
                    .padding(12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SoftButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.top, 52)
        .padding(.bottom, 12)
        .frame(width: 196)
        .background(Color(red: 0.067, green: 0.067, blue: 0.077))
    }

    @ViewBuilder private var categoryContent: some View {
        switch category {
        case .general: generalSettings
        case .agent: agentSettings
        case .motion: motionSettings
        case .dropfile: dropfileSettings
        case .focus: focusSettings
        }
    }

    private var agentSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup {
                HStack {
                    Text("기본 Agent")
                    Spacer(minLength: 16)
                    SettingsSegments(selection: $model.agent, title: "기본 Agent", options: AgentProvider.allCases) {
                        $0.rawValue
                    }
                    .frame(width: 248)
                }
                .padding(16)
            }
            Text("다음 질문부터 현재 대화의 최근 메시지가 선택한 Agent에 함께 전송됩니다.")
                .font(.system(size: 11)).foregroundStyle(Palette.secondary)
            switch model.agent {
            case .codex:
                Text("이 Mac의 Codex 로그인 사용")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            case .claude:
                Text("Claude Code CLI · 터미널에서 claude auth login으로 로그인")
                    .font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
            case .api:
                sectionTitle("OpenAI 호환 API · Chat Completions")
                settingsGroup { APISettings(model: model).padding(16) }
            }
            if !model.calendarGrants.isEmpty {
                sectionTitle("Apple 캘린더 · 계속 허용")
                settingsGroup {
                    ForEach(model.calendarGrants, id: \.self) { grant in
                        HStack(spacing: 12) {
                            Text(grant.createsEvents ? "일정 추가" : "일정 조회")
                            Text(grant.provider)
                                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                .help(grant.provider)
                            Spacer()
                            Button("허용 해제") { model.calendarGrants.removeAll { $0 == grant } }
                                .controlSize(.small)
                        }
                        .padding(16)
                    }
                }
            }
        }
    }

    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("호출")
                settingsGroup {
                    HStack {
                        Text("호출 키")
                        Spacer()
                        Text("⌘  ⌘")
                            .font(.system(size: 15, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel("Command 두 번")
                    }
                    .padding(16)
                    separator
                    VStack(spacing: 14) {
                        HStack {
                            Text("두 번 누르는 간격")
                            Spacer()
                            Text(String(format: "%.2f초", model.doubleTapInterval))
                                .monospacedDigit().foregroundStyle(Palette.secondary)
                        }
                        Slider(value: $model.doubleTapInterval, in: 0.22...0.55)
                            .controlSize(.small).accessibilityLabel("호출 키 입력 간격")
                    }
                    .padding(16)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("환율")
                settingsGroup {
                    HStack {
                        Text("자동 환산 목표 통화")
                        Spacer()
                        Picker("목표 통화", selection: $model.targetCurrency) {
                            ForEach(ExchangeRates.codes, id: \.self) { code in
                                let name = Locale(identifier: "ko_KR").localizedString(forCurrencyCode: code) ?? code
                                Text("\(code) · \(name)").tag(code)
                            }
                        }
                        .labelsHidden().fixedSize()
                    }
                    .padding(16)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("권한")
                settingsGroup {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("손쉬운 사용")
                            Text("다른 앱에서도 Command 두 번으로 호출")
                                .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                        }
                        Spacer(minLength: 0)
                        if model.trusted {
                            Label("허용됨", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12)).foregroundStyle(Palette.accent)
                        } else {
                            Button("권한 설정") { model.requestKeyboardPermission() }
                                .controlSize(.small)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private var motionSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("애니메이션")
            settingsGroup {
                HStack {
                    Text("움직임 줄이기")
                    Spacer()
                    Toggle("움직임 줄이기", isOn: $model.reduceMotion)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                .padding(16)
                separator
                VStack(spacing: 14) {
                    HStack {
                        Text("애니메이션 속도")
                        Spacer()
                        Text(String(format: "%.1f×", model.speed))
                            .monospacedDigit().foregroundStyle(Palette.secondary)
                    }
                    Slider(value: $model.speed, in: 0.7...1.4)
                        .controlSize(.small).accessibilityLabel("애니메이션 속도")
                        .disabled(model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                }
                .padding(16)
            }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                Text("macOS의 움직임 줄이기가 적용 중입니다.")
                    .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 4).padding(.top, 4)
            }
        }
    }

    private var dropfileSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("고정한 파일·폴더")
                Spacer()
                Button { model.chooseFiles() } label: { Label("추가", systemImage: "plus") }
                    .controlSize(.small)
            }
            settingsGroup {
                if model.items.isEmpty {
                    Text("고정한 파일·폴더가 없습니다.")
                        .foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                } else {
                    ForEach(model.items) { item in
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: item.resolve().path))
                                .resizable().frame(width: 26, height: 26)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.resolve().lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Text(item.resolve().deletingLastPathComponent().path)
                                    .font(.system(size: 10)).foregroundStyle(Palette.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            Button { model.remove(item) } label: {
                                Image(systemName: "minus.circle").foregroundStyle(Palette.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("고정 해제")
                            .accessibilityLabel("\(item.resolve().lastPathComponent) 고정 해제")
                        }
                        .padding(16)
                        if item.id != model.items.last?.id { separator }
                    }
                }
            }
            Text("고정 해제해도 원본은 유지됩니다.")
                .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                .padding(.horizontal, 4).padding(.top, 4)
        }
    }

    private var focusSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("집중 시간")
            settingsGroup {
                HStack {
                    Text("세션 시간")
                    Spacer(minLength: 16)
                    SettingsSegments(selection: Binding(
                        get: { Int(model.focus.duration / 60) },
                        set: { model.resetFocus(minutes: $0) }), title: "세션 시간", options: [15, 25, 50]) { "\($0)분" }
                        .frame(width: 218)
                        .disabled(model.focus.running)
                }
                .padding(16)
            }
            if model.focus.running {
                Text("진행 중인 타이머를 멈춘 뒤 변경할 수 있습니다.")
                    .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 4).padding(.top, 4)
            }
        }
    }

    private var separator: some View {
        Rectangle().fill(.white.opacity(0.055)).frame(height: 1)
            .padding(.horizontal, 16).accessibilityHidden(true)
    }

    /**
     * Renders a compact label above a settings card.
     *
     * The label is exposed as a heading so category sections remain discoverable
     * to VoiceOver without adding decorative explanatory text.
     *
     * @param {String} title - The section's functional name.
     * @returns {some View} A secondary section heading.
     * @example
     * sectionTitle("호출")
     */
    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.secondary).padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }

    /**
     * Groups real preference controls inside a rounded, borderless card.
     *
     * Rows supply their own padding and separators, allowing empty states and
     * variable-length file collections to share the same visual treatment.
     *
     * @param {() -> Content} content - The controls to arrange vertically.
     * @returns {some View} A full-width settings card.
     * @example
     * settingsGroup { Text("Command 두 번") }
     */
    private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct SettingsSegments<Option: Hashable>: View {
    @Binding var selection: Option
    let title: String
    let options: [Option]
    let label: (Option) -> String
    @Namespace private var segments
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        if #available(macOS 26, *) {
            HStack(spacing: 0) {
                ForEach(options, id: \.self) { option in
                    let selected = selection == option
                    Button {
                        if !selected { selection = option }
                    } label: {
                        Text(label(option))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(selected ? 1 : 0.72))
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .matchedGeometryEffect(id: option, in: segments)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .background {
                Color.clear
                    .glassEffect(.regular.tint(Palette.accent.opacity(0.32)), in: Capsule())
                    .matchedGeometryEffect(id: selection, in: segments, isSource: false)
                    .allowsHitTesting(false)
            }
            .padding(3)
            .background(.black.opacity(0.28), in: Capsule())
            .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: selection)
            .opacity(isEnabled ? 1 : 0.5)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        } else {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .labelsHidden().pickerStyle(.segmented)
        }
    }
}

private struct APISettings: View {
    @ObservedObject var model: YoboModel
    @State private var draft = APIConfiguration()
    @State private var token = ""
    @State private var status = ""
    @State private var hasKey = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("기본 URL")
                    TextField("https://api.openai.com/v1", text: $draft.address)
                }
                GridRow {
                    Text("모델")
                    TextField("모델 ID", text: $draft.model)
                }
                GridRow {
                    Text("API 키")
                    SecureField(hasKey ? "키체인에 저장됨" : "인증이 필요하면 입력", text: $token)
                }
            }
            .textFieldStyle(.roundedBorder)
            HStack {
                Text(status).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if hasKey {
                    Button("키 삭제", role: .destructive) {
                        do {
                            try draft.saveKey(nil)
                            token = ""
                            hasKey = false
                            status = "키 삭제됨"
                        } catch { status = error.localizedDescription }
                    }
                }
                Button("저장") {
                    do {
                        draft.address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
                        draft.model = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !draft.model.isEmpty else { throw AgentError("모델 ID를 입력해 주세요.") }
                        try draft.saveKey(token.trimmingCharacters(in: .whitespacesAndNewlines))
                        model.apiConfiguration = draft
                        token = ""
                        hasKey = try draft.key() != nil
                        status = "저장됨"
                    } catch { status = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .onAppear {
            draft = model.apiConfiguration
            hasKey = (try? draft.key()) != nil
        }
        .onChange(of: draft.address) { _, _ in
            token = ""
            status = ""
            hasKey = draft.address == model.apiConfiguration.address && (try? draft.key()) != nil
        }
        .onChange(of: draft.model) { _, _ in status = "" }
        .onChange(of: token) { _, value in if !value.isEmpty { status = "" } }
    }
}
