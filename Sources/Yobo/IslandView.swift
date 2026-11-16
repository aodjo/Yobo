import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Palette {
    static let background = Color(red: 0.035, green: 0.035, blue: 0.043) /** The opaque island surface blends with the physical display notch. */
    static let accent = Color(red: 0.76, green: 0.72, blue: 1.0) /** A restrained lavender accent identifies active utilities and focus progress. */
    static let secondary = Color.white.opacity(0.43)
    static let tertiary = Color.white.opacity(0.24)
}

struct IslandShape: Shape {
    /**
     * Draws a full-width, top-attached island with rounded lower corners.
     *
     * The vertical sides fill the window bounds so transparent gutters cannot
     * expose menu-bar content while the window changes width.
     *
     * @param {CGRect} rect - The current animated panel bounds.
     * @returns {Path} The continuous outline used for drawing and clipping.
     * @example
     * IslandShape().fill(.black)
     */
    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let radius: CGFloat = min(26, rect.height * 0.48)
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radius), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            path.closeSubpath()
        }
    }
}

struct YoboMark: View {
    var small = false
    var body: some View {
        HStack(spacing: small ? 3 : 4) {
            Capsule().frame(width: small ? 4 : 5, height: small ? 7 : 10).rotationEffect(.degrees(-12))
            Capsule().frame(width: small ? 4 : 5, height: small ? 7 : 10).rotationEffect(.degrees(12))
        }
        .foregroundStyle(.white.opacity(0.92))
        .accessibilityHidden(true)
    }
}

struct IslandView: View {
    @ObservedObject var model: YoboModel
    @Namespace private var selection
    @State private var contentVisible = false

    var body: some View {
        GeometryReader { geometry in
            Color.clear
                .frame(width: geometry.size.width, height: geometry.size.height)
                .overlay(alignment: .top) {
                    expandedContent
                        .frame(width: model.expandedSize.width, height: geometry.size.height, alignment: .top)
                        .opacity(contentVisible ? 1 : 0)
                        .offset(y: contentVisible ? 0 : -7)
                        .blur(radius: contentVisible ? 0 : 3)
                        .allowsHitTesting(model.expanded && contentVisible)
                        .accessibilityHidden(!model.expanded)
                }
                .overlay(alignment: .top) {
                    compactContent
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                        .opacity(model.expanded ? 0 : 1)
                        .animation(.easeOut(duration: 0.10), value: model.expanded)
                        .allowsHitTesting(!model.expanded)
                }
        }
        .clipShape(IslandShape())
        .environment(\.colorScheme, .dark)
        .tint(Palette.accent)
        .onChange(of: model.expanded) { _, expanded in
            withAnimation(.easeOut(duration: expanded ? 0.21 : 0.10).delay(expanded ? 0.08 : 0)) {
                contentVisible = expanded
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $model.dragging) { providers in
            model.select(.dropfile)
            if !model.expanded { model.onToggle?() }
            return model.acceptDrop(providers)
        }
        .onChange(of: model.dragging) { _, dragging in
            if dragging && !model.expanded {
                model.select(.dropfile)
                model.onToggle?()
            }
        }
    }

    private var compactContent: some View {
        Button { model.onToggle?() } label: {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    YoboMark(small: true)
                    if model.notchWidth == 0 {
                        Text("yobo").font(.system(size: 11, weight: .semibold, design: .rounded)).tracking(0.6)
                    }
                }
                .frame(minWidth: 22, minHeight: model.compactSize.height)
                if model.notchWidth > 0 {
                    Spacer(minLength: model.notchWidth + 4)
                } else {
                    Spacer(minLength: 0)
                }
                Group {
                    if model.focus.running || model.focus.completed {
                        Text(model.focus.completed ? "✓" : model.timeLabel)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.accent).fixedSize()
                    } else {
                        Circle().fill(Palette.accent.opacity(model.hovered ? 0.8 : 0.4)).frame(width: 4, height: 4)
                    }
                }
                .frame(minWidth: 22, minHeight: model.compactSize.height)
            }
            .padding(.horizontal, 25)
            .frame(height: model.compactSize.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(IslandShape())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Yobo 열기")
    }

    private var expandedContent: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                header
                ZStack(alignment: .top) {
                    utilityBody
                        .id(model.selected)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 7)),
                            removal: .opacity.combined(with: .offset(y: -5))))
                }
                .padding(.horizontal, 27)
                .frame(width: model.expandedSize.width, alignment: .top)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            footer
                .padding(.bottom, 15)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .frame(width: model.expandedSize.width, alignment: .top)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.horizontal, 26).padding(.bottom, 65)
                    .transition(.opacity.combined(with: .offset(y: 4)))
                    .allowsHitTesting(false)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            YoboMark(small: true)
            Text("yobo").font(.system(size: 12, weight: .semibold, design: .rounded)).tracking(0.7)
            Spacer()
            Button { model.onToggle?() } label: {
                Image(systemName: "minus").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.secondary).frame(width: 23, height: 23)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("접기 · Esc")
            .accessibilityLabel("Yobo 접기")
        }
        .padding(.horizontal, 28)
        .frame(height: 38)
    }

    @ViewBuilder private var utilityBody: some View {
        switch model.selected {
        case .dropfile: DropfileView(model: model)
        case .focus: FocusView(model: model)
        case .notes: NotesView(model: model)
        case .settings: SettingsView(model: model)
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            ForEach(Utility.allCases, id: \.self) { utility in
                if utility == .settings {
                    Rectangle().fill(.white.opacity(0.10)).frame(width: 1, height: 13).padding(.horizontal, 4)
                }
                Button { model.select(utility) } label: {
                    Image(systemName: utility.symbol)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(model.selected == utility ? Palette.accent : Palette.secondary)
                        .frame(width: 36, height: 30)
                        .background {
                            if model.selected == utility {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(.white.opacity(0.075))
                                    .matchedGeometryEffect(id: "selectedUtility", in: selection)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(SoftButtonStyle())
                .help(utility.title)
                .accessibilityLabel(utility.title)
                .accessibilityAddTraits(model.selected == utility ? .isSelected : [])
                .accessibilityIdentifier("utility.\(utility.rawValue)")
            }
        }
        .padding(4)
        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct SoftButtonStyle: ButtonStyle {
    /**
     * Gives compact controls immediate, restrained press feedback.
     *
     * @param {Configuration} configuration - SwiftUI's button label and pressed state.
     * @returns {some View} The animated button label.
     * @example
     * Button("Open") {}.buttonStyle(SoftButtonStyle())
     */
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct UtilityHeading: View {
    let title: String
    let subtitle: String
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Spacer()
            Text(subtitle).font(.system(size: 10)).foregroundStyle(Palette.secondary)
        }
        .padding(.bottom, 8)
    }
}

struct DropfileView: View {
    @ObservedObject var model: YoboModel

    var body: some View {
        VStack(spacing: 10) {
            UtilityHeading(title: "Dropfile", subtitle: "파일이 잠시 머무는 곳")
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PINNED").font(.system(size: 8, weight: .semibold)).tracking(1.5).foregroundStyle(Palette.tertiary)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.pinned) { item in
                                Button { model.open(item) } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "folder.fill").foregroundStyle(Palette.accent.opacity(0.8))
                                        Text(item.resolve().lastPathComponent).lineLimit(1)
                                    }
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 9).frame(maxWidth: .infinity, alignment: .leading).frame(height: 28)
                                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
                                }
                                .buttonStyle(SoftButtonStyle())
                                .help(item.resolve().path)
                                .contextMenu {
                                    Button("Finder에서 보기") { model.reveal(item) }
                                    Button("고정 해제") { model.remove(item, pin: true) }
                                }
                            }
                            Button { model.chooseFiles(pin: true) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "plus")
                                    if model.pinned.isEmpty { Text("폴더 고정") }
                                }
                                .font(.system(size: 10)).foregroundStyle(Palette.secondary)
                                .padding(.horizontal, 9).frame(maxWidth: .infinity, alignment: .leading).frame(height: 28)
                                .background(.white.opacity(0.025), in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.09), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                            }
                            .buttonStyle(SoftButtonStyle())
                            .help("자주 쓰는 폴더 고정")
                            .accessibilityLabel("폴더 고정")
                        }
                    }
                }
                .frame(width: 134, height: 92)

                ZStack {
                    RoundedRectangle(cornerRadius: 15)
                        .fill(model.dragging ? Palette.accent.opacity(0.10) : .white.opacity(0.025))
                    RoundedRectangle(cornerRadius: 15)
                        .stroke(model.dragging ? Palette.accent.opacity(0.7) : .white.opacity(0.11), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    if model.shelf.isEmpty {
                        Button { model.chooseFiles(pin: false) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "tray.and.arrow.down")
                                    .font(.system(size: 24, weight: .ultraLight)).foregroundStyle(Palette.accent.opacity(0.8))
                                    .offset(y: model.dragging ? 3 : 0)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(model.dragging ? "여기에 놓아주세요" : "파일을 잠시 놓아두세요")
                                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                                    Text("끌어서 담고, 필요할 때 꺼내 쓰세요")
                                        .font(.system(size: 10)).foregroundStyle(Palette.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dropfile에 파일 담기")
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(model.shelf) { item in
                                    FileTile(model: model, item: item)
                                }
                                Button { model.chooseFiles(pin: false) } label: {
                                    Image(systemName: "plus").font(.system(size: 16, weight: .light))
                                        .foregroundStyle(Palette.secondary).frame(width: 42, height: 62)
                                        .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(SoftButtonStyle()).help("파일 더 담기")
                            }
                            .padding(.horizontal, 13)
                        }
                    }
                }
                .frame(height: 92)
                .animation(.easeOut(duration: 0.18), value: model.dragging)
                .help(model.shelf.isEmpty ? "원본 파일은 그대로 유지돼요" : "\(model.shelf.count)개 보관 중 · 밖으로 끌어서 사용하세요")
            }
        }
    }
}

struct FileTile: View {
    @ObservedObject var model: YoboModel
    let item: FileReference
    var body: some View {
        Button { model.open(item) } label: {
            VStack(spacing: 7) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.resolve().path))
                    .resizable().interpolation(.high).frame(width: 33, height: 33)
                Text(item.resolve().lastPathComponent)
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1).truncationMode(.middle).frame(width: 65)
            }
            .frame(width: 69, height: 77)
            .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(SoftButtonStyle())
        .help(item.resolve().path)
        .onDrag { NSItemProvider(contentsOf: item.resolve()) ?? NSItemProvider() }
        .contextMenu {
            Button("열기") { model.open(item) }
            Button("Finder에서 보기") { model.reveal(item) }
            Divider()
            Button("Yobo에서 빼기") { model.remove(item, pin: false) }
        }
    }
}

struct FocusView: View {
    @ObservedObject var model: YoboModel
    var body: some View {
        VStack(spacing: 10) {
            UtilityHeading(title: "Focus", subtitle: model.focus.completed ? "잘했어요. 잠깐 쉬어가요" : "지금, 한 가지에만")
            HStack(spacing: 30) {
                progressRing
                VStack(alignment: .leading, spacing: 7) {
                    Text(model.timeLabel)
                        .font(.system(size: 35, weight: .light, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                    Text(model.focus.running ? "집중하고 있어요" : model.focus.completed ? "COMPLETE" : "나만의 작은 몰입")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 12)
                VStack(spacing: 13) {
                    presets
                    controls
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 92)
        }
    }

    private var progressRing: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.065), lineWidth: 3)
            Circle().trim(from: 0, to: model.focusProgress)
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.25), value: model.focusProgress)
            Image(systemName: model.focus.completed ? "checkmark" : "timer")
                .font(.system(size: 25, weight: .ultraLight))
                .foregroundStyle(Palette.accent)
        }
        .frame(width: 78, height: 78)
    }

    private var presets: some View {
        HStack(spacing: 6) {
            ForEach([15, 25, 50], id: \.self) { minutes in
                Button { model.resetFocus(minutes: minutes) } label: {
                    Text("\(minutes)분").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Int(model.focus.duration) == minutes * 60 ? Palette.accent : Palette.secondary)
                        .frame(width: 44, height: 24)
                        .background(.white.opacity(Int(model.focus.duration) == minutes * 60 ? 0.07 : 0.025), in: Capsule())
                }
                .buttonStyle(SoftButtonStyle())
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button { model.resetFocus() } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 11)).frame(width: 30, height: 29)
                    .foregroundStyle(Palette.secondary)
            }
            .buttonStyle(SoftButtonStyle()).help("타이머 초기화")
            Button { model.toggleFocus() } label: {
                HStack(spacing: 6) {
                    Image(systemName: model.focus.running ? "pause.fill" : "play.fill").font(.system(size: 9))
                    Text(model.focus.running ? "잠시 멈춤" : model.focus.completed ? "다시 시작" : "집중 시작")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Color.black.opacity(0.85)).frame(width: 116, height: 29)
                .background(Palette.accent, in: Capsule())
            }
            .buttonStyle(SoftButtonStyle())
            .accessibilityIdentifier("focus.toggle")
        }
    }
}

struct NotesView: View {
    @ObservedObject var model: YoboModel
    var body: some View {
        VStack(spacing: 10) {
            UtilityHeading(title: "Quick Note", subtitle: "스쳐가는 생각을 붙잡아요")
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.035))
                if model.note.isEmpty {
                    Text("잊기 전에, 여기에 적어두세요.")
                        .font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                        .padding(.horizontal, 13).padding(.top, 13)
                        .allowsHitTesting(false)
                }
                NoteEditor(text: $model.note).padding(5)
            }
            .frame(height: 92)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: YoboModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            UtilityHeading(title: "Settings", subtitle: "손에 맞게, 자연스럽게")
                .padding(.bottom, -6)
            HStack(alignment: .top, spacing: 22) {
                VStack(alignment: .leading, spacing: 13) {
                    keyboardAccess
                    Toggle("움직임 줄이기", isOn: $model.reduceMotion)
                        .toggleStyle(.switch).controlSize(.mini).font(.system(size: 10))
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                Rectangle().fill(.white.opacity(0.06)).frame(width: 1, height: 94)
                VStack(spacing: 14) {
                    motionSpeed
                    tapInterval
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            HStack {
                Text("YOBO").tracking(2)
                Text("0.1.0").foregroundStyle(Palette.tertiary)
                Spacer()
                Button("종료") { NSApp.terminate(nil) }.buttonStyle(.plain)
            }
            .font(.system(size: 9)).foregroundStyle(Palette.secondary)
        }
    }

    private var keyboardAccess: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "keyboard").font(.system(size: 17, weight: .light))
                .frame(width: 36, height: 36)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text("Command 두 번으로 부르기").font(.system(size: 11, weight: .medium))
                Text(model.trusted ? "어떤 앱에서든 사용할 수 있어요" : "전역 호출을 위해 손쉬운 사용 권한이 필요해요")
                    .font(.system(size: 9)).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.trusted {
                    Button("권한 설정 열기") { model.requestKeyboardPermission() }
                        .font(.system(size: 9, weight: .medium)).buttonStyle(.plain)
                        .foregroundStyle(Palette.accent)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            if model.trusted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent).font(.system(size: 15))
            }
        }
    }

    private var motionSpeed: some View {
        VStack(spacing: 8) {
            HStack {
                Text("펼쳐지는 속도")
                Spacer()
                Text(model.speed < 0.9 ? "여유롭게" : model.speed > 1.1 ? "빠르게" : "자연스럽게").foregroundStyle(Palette.secondary)
            }
            Slider(value: $model.speed, in: 0.7...1.4)
                .controlSize(.mini).accessibilityLabel("애니메이션 속도")
        }
        .font(.system(size: 10))
    }

    private var tapInterval: some View {
        VStack(spacing: 7) {
            HStack {
                Text("두 번 누르는 간격")
                Spacer()
                Text(String(format: "%.2f초", model.doubleTapInterval)).monospacedDigit().foregroundStyle(Palette.secondary)
            }
            Slider(value: $model.doubleTapInterval, in: 0.22...0.55)
                .controlSize(.mini).accessibilityLabel("호출 키 입력 간격")
        }
        .font(.system(size: 10))
    }
}
