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
        HStack(spacing: small ? 4 : 6) {
            Capsule().frame(width: small ? 4 : 5, height: small ? 7 : 10).rotationEffect(.degrees(-12))
            Capsule().frame(width: small ? 4 : 5, height: small ? 7 : 10).rotationEffect(.degrees(12))
        }
        .foregroundStyle(.white.opacity(0.92))
        .accessibilityHidden(true)
    }
}

struct IslandGlow: View {
    var level: Double = 0
    var listening = false
    var reducedMotion = false

    var body: some View {
        LinearGradient(colors: [
            Color(red: 0.0, green: 0.45, blue: 0.62),
            Color(red: 0.13, green: 0.20, blue: 0.55),
            Color(red: 0.38, green: 0.14, blue: 0.67)
        ], startPoint: .leading, endPoint: .trailing)
        .mask {
            ZStack {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black.opacity(0.1), location: 0.24),
                    .init(color: .black.opacity(0.55), location: 0.66),
                    .init(color: .black, location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .opacity(listening ? 0.35 : 1)
                .animation(.easeOut(duration: reducedMotion ? 0 : 0.3), value: listening)
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !listening || reducedMotion)) { timeline in
                    Canvas { context, size in
                        let time = reducedMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                        let amplitude = min(1, max(0, level.isFinite ? level : 0))
                        context.addFilter(.blur(radius: 9))
                        for layer in 0..<3 {
                            let layerIndex = Double(layer)
                            let phase = time * (1.4 + layerIndex * 0.2) - layerIndex * 1.6
                            let baseline = Double(size.height) * (0.55 + layerIndex * 0.1)
                            var wave = Path()
                            wave.move(to: CGPoint(x: 0, y: size.height + 20))
                            for step in 0...96 {
                                let position = Double(step) / 96
                                let envelope = sin(position * .pi)
                                let swell = sin(position * Double.pi * 3 - phase)
                                let displacement = envelope * (8 + amplitude * 28) * (0.6 + swell * 0.4)
                                let height = baseline - displacement
                                wave.addLine(to: CGPoint(x: position * size.width, y: height))
                            }
                            wave.addLine(to: CGPoint(x: size.width, y: size.height + 20))
                            wave.closeSubpath()
                            context.fill(wave, with: .color(.white.opacity(0.6)))
                        }
                    }
                }
                .opacity(listening ? 1 : 0)
                .animation(.easeOut(duration: reducedMotion ? 0 : 0.3), value: listening)
            }
        }
        .opacity(0.72)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct IslandView: View {
    @ObservedObject var model: YoboModel
    @State private var contentVisible = false

    var body: some View {
        GeometryReader { geometry in
            Color.clear
                .frame(width: geometry.size.width, height: geometry.size.height)
                .background(alignment: .bottom) {
                    IslandGlow(level: model.voiceLevel,
                               listening: model.expanded && model.voiceState == .listening,
                               reducedMotion: model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                        .frame(height: min(geometry.size.height, 72))
                        .opacity(model.expanded ? 1 : 0)
                        .animation(.easeOut(duration: model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.16),
                                   value: model.expanded)
                }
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
            model.onRevealForDrop?()
            return model.acceptDrop(providers)
        }
        .onChange(of: model.dragging) { _, dragging in
            if dragging {
                model.select(.dropfile)
                model.onRevealForDrop?()
            }
        }
    }

    private var compactContent: some View {
        Button { model.onToggle?() } label: {
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    YoboMark(small: true)
                    if model.notchWidth == 0 {
                        Text("yobo").font(.system(size: 11, weight: .semibold, design: .rounded)).tracking(0.6)
                    }
                }
                .frame(width: model.notchWidth > 0 ? 40 : nil, height: model.compactSize.height)
                if model.notchWidth > 0 {
                    Spacer(minLength: model.notchWidth)
                } else {
                    Spacer(minLength: 8)
                }
                Group {
                    if model.focus.running || model.focus.completed {
                        HStack(spacing: 3) {
                            Text(model.focus.completed ? "✓" : model.timeLabel)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Palette.accent).fixedSize()
                            if model.hasUnreadAIAnswer {
                                replyIndicator.scaleEffect(0.5).frame(width: 6, height: 6)
                            }
                        }
                    } else if model.hasUnreadAIAnswer {
                        replyIndicator.transition(.opacity)
                    } else {
                        Circle().fill(Palette.accent.opacity(model.hovered ? 0.8 : 0.4)).frame(width: 4, height: 4)
                    }
                }
                .frame(width: model.notchWidth > 0 ? 40 : nil, height: model.compactSize.height)
                .animation(.easeOut(duration: model.reduceMotion ? 0.06 : 0.18), value: model.hasUnreadAIAnswer)
            }
            .padding(.horizontal, model.notchWidth > 0 ? 0 : 16)
            .frame(height: model.compactSize.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(IslandShape())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.hasUnreadAIAnswer ? "새 AI 답변 열기" : "Yobo 열기")
    }

    private var replyIndicator: some View {
        ZStack {
            Circle().fill(Palette.accent.opacity(0.18)).frame(width: 10, height: 10)
            Circle().stroke(Palette.accent.opacity(0.65), lineWidth: 1).frame(width: 9, height: 9)
            Circle().fill(Palette.accent).frame(width: 5, height: 5)
        }
        .frame(width: 10, height: 10)
        .accessibilityHidden(true)
    }

    private var expandedContent: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                if model.selected != .home { header }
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
            AIComposerEditor(text: $model.aiDraft,
                             presented: model.selected == .home && model.composing,
                             wantsFocus: model.expanded && model.selected != .notes,
                             onBegin: model.beginComposing,
                             onDismiss: {
                                 if model.selected == .home && (model.composing || model.aiAnswerPresented || model.voicePresented) { model.endComposing() }
                                 else { model.onToggle?() }
                             },
                             onSubmit: {
                                 if model.composing || model.voicePresented { model.submitAIQuestion() }
                                 else if !model.isAskingAI && !model.aiDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { model.beginComposing() }
                             },
                             onEmpty: model.finishEmptyDraft)
                .frame(height: 78)
                .padding(.horizontal, 27)
                .padding(.top, 50)
                .allowsHitTesting(model.expanded && model.selected == .home && model.composing)
                .accessibilityHidden(!model.expanded || model.selected != .home || !model.composing)
            footer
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
            Text(model.selected.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 28)
        .frame(height: 38)
    }

    @ViewBuilder private var utilityBody: some View {
        switch model.selected {
        case .home: AIComposerHome(model: model)
        case .dropfile: DropfileView(model: model)
        case .focus: FocusView(model: model)
        case .notes: NotesView(model: model)
        }
    }

    private var footer: some View {
        UtilitySwitcher(model: model)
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

struct DropfileView: View {
    @ObservedObject var model: YoboModel

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 15)
                .fill(model.dragging ? Palette.accent.opacity(0.10) : .white.opacity(0.025))
            RoundedRectangle(cornerRadius: 15)
                .stroke(model.dragging ? Palette.accent.opacity(0.7) : .white.opacity(0.11), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            if model.items.isEmpty {
                Button { model.chooseFiles() } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 24, weight: .ultraLight))
                            .foregroundStyle(Palette.accent.opacity(0.8))
                            .offset(y: model.dragging ? 3 : 0)
                        Text(model.dragging ? "여기에 놓기" : "파일·폴더를 끌어놓거나 클릭")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("파일·폴더 고정")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(model.items) { item in
                            FileTile(model: model, item: item)
                        }
                        Button { model.chooseFiles() } label: {
                            Image(systemName: "plus").font(.system(size: 16, weight: .light))
                                .foregroundStyle(Palette.secondary).frame(width: 42, height: 62)
                                .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(SoftButtonStyle())
                        .help("파일·폴더 추가")
                        .accessibilityLabel("파일·폴더 추가")
                    }
                    .padding(.horizontal, 13)
                }
            }
        }
        .frame(height: 92)
        .animation(.easeOut(duration: 0.18), value: model.dragging)
        .help("고정 \(model.items.count)개 · 원본 유지")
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
        .onDrag { NSItemProvider(object: item.resolve() as NSURL) }
        .contextMenu {
            Button("열기") { model.open(item) }
            Button("Finder에서 보기") { model.reveal(item) }
            Divider()
            Button("고정 해제") { model.remove(item) }
        }
    }
}

struct FocusView: View {
    @ObservedObject var model: YoboModel
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 30) {
                progressRing
                VStack(alignment: .leading, spacing: 7) {
                    Text(model.timeLabel)
                        .font(.system(size: 35, weight: .light, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                    if model.focus.completed {
                        Text("완료").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.secondary)
                    }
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
                    Text(model.focus.running ? "일시 정지" : model.focus.completed ? "다시 시작" : "시작")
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
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.035))
                if model.note.isEmpty {
                    Text("메모 입력")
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
