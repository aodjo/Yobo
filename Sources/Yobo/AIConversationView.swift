import AppKit
import SwiftUI

struct AIConversationToolbar: View {
    @ObservedObject var model: YoboModel
    private var visible: Bool {
        model.composing || model.aiAnswerPresented || model.aiHistoryPresented
    }

    var body: some View {
        HStack(spacing: 6) {
            if model.aiHistoryPresented {
                Text("이전 대화").font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.secondary)
            }
            Spacer()
            if model.isAskingAI {
                if model.aiActivity == nil { ProgressView().controlSize(.mini).padding(.trailing, 6) }
                Button { model.cancelAIQuestion() } label: {
                    Image(systemName: "stop.fill").font(.system(size: 10)).frame(width: 26, height: 26)
                }
                .buttonStyle(SoftButtonStyle()).help("답변 생성 중지").accessibilityLabel("AI 질문 취소")
            } else {
                Button { model.toggleAIHistory() } label: {
                    Image(systemName: model.aiHistoryPresented ? "chevron.left" : "clock.arrow.circlepath")
                        .font(.system(size: 13)).frame(width: 26, height: 26)
                }
                .buttonStyle(SoftButtonStyle()).help(model.aiHistoryPresented ? "대화로 돌아가기" : "이전 대화")
                .accessibilityLabel("이전 대화").accessibilityIdentifier("ai.history")
                Button { model.startNewAIConversation() } label: {
                    Image(systemName: "square.and.pencil").font(.system(size: 13)).frame(width: 26, height: 26)
                }
                .buttonStyle(SoftButtonStyle()).help("새 대화").accessibilityLabel("새 대화").accessibilityIdentifier("ai.new")
            }
        }
        .foregroundStyle(Palette.secondary)
        .frame(height: 28)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(.easeOut(duration: model.reduceMotion ? 0.06 : 0.15), value: visible)
    }
}

struct AIConversationHistory: View {
    @ObservedObject var model: YoboModel

    var body: some View {
        Group {
            if model.aiConversations.isEmpty {
                Text("저장된 대화 없음").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(model.aiConversations) { conversation in
                            Button { model.openAIConversation(conversation.id) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 12) {
                                        Text(conversation.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                        Spacer(minLength: 8)
                                        Text(conversation.updatedAt, format: .dateTime.month().day())
                                            .font(.system(size: 10)).foregroundStyle(Palette.tertiary)
                                    }
                                    Text(conversation.messages.last?.content ?? "")
                                        .font(.system(size: 11)).foregroundStyle(Palette.secondary).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12).padding(.vertical, 10)
                                .background(.white.opacity(model.activeAIConversationID == conversation.id ? 0.06 : 0.025), in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(SoftButtonStyle())
                            .contextMenu {
                                Button("대화 삭제", role: .destructive) { model.deleteAIConversation(conversation.id) }
                            }
                            .accessibilityIdentifier("ai.conversation.\(conversation.id.uuidString)")
                        }
                    }
                }
            }
        }
        .frame(height: 192)
        .accessibilityIdentifier("ai.history.list")
    }
}

private struct AITranscriptBottom: PreferenceKey {
    static var defaultValue: CGFloat = 0

    /**
     * Retains the transcript's bottom position in its scroll coordinate space.
     *
     * @param {CGFloat} value - The currently accumulated bottom coordinate.
     * @param {Function} nextValue - Supplies the next bottom sentinel position.
     * @returns {Void} No value; readers can distinguish following from older reading.
     * @example
     * AITranscriptBottom.reduce(value: &position, nextValue: { 100 })
     */
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct AIConversationTranscript: View {
    @ObservedObject var model: YoboModel
    @State private var following = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(model.aiMessages.enumerated()), id: \.offset) { index, message in
                        AIMessageText(message: message)
                            .accessibilityIdentifier(index == model.aiMessages.count - 1 ? "ai.answer" : "ai.message.\(index)")
                    }
                    if model.isAskingAI || model.aiError != nil {
                        AIMessageText(message: AIMessage(role: "user", content: model.aiQuestion))
                        if !model.aiAnswer.isEmpty {
                            AIMessageText(message: AIMessage(role: "assistant", content: model.aiAnswer))
                                .accessibilityIdentifier("ai.answer")
                        }
                        if let activity = model.aiActivity {
                            HStack(spacing: 7) {
                                ProgressView().controlSize(.mini).tint(Palette.accent)
                                Text(verbatim: activity)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .lineLimit(1)
                                    .contentTransition(.opacity)
                            }
                            .animation(model.reduceMotion ? nil : .easeOut(duration: 0.16), value: activity)
                            .accessibilityIdentifier("ai.activity")
                        }
                        if let error = model.aiError {
                            Text(error).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                            Button("다시 시도") { model.submitAIQuestion() }
                                .font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Palette.accent)
                        }
                    }
                    Color.clear.frame(height: 1).id("ai.bottom")
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(key: AITranscriptBottom.self, value: geometry.frame(in: .named("ai.transcript")).maxY)
                            }
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    let reduce = model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    withAnimation(reduce ? nil : .smooth(duration: 0.2)) {
                        model.fitAITranscript(to: height)
                    }
                }
            }
            .coordinateSpace(name: "ai.transcript")
            .onPreferenceChange(AITranscriptBottom.self) { bottom in following = bottom <= model.aiTranscriptHeight + 26 }
            .onAppear { proxy.scrollTo("ai.bottom", anchor: .bottom) }
            .onChange(of: model.aiActivity) { _, activity in
                if following && activity != nil { proxy.scrollTo("ai.bottom", anchor: .bottom) }
            }
            .onChange(of: model.aiAnswer) { _, _ in
                if following { proxy.scrollTo("ai.bottom", anchor: .bottom) }
            }
            .onChange(of: model.aiMessages.count) { _, _ in
                if following { proxy.scrollTo("ai.bottom", anchor: .bottom) }
            }
        }
        .frame(height: model.aiTranscriptHeight)
        .accessibilityIdentifier("ai.transcript")
    }
}

private struct AIMessageText: View {
    let message: AIMessage
    private var formatted: AttributedString {
        guard message.role == "assistant" else { return AttributedString(message.content) }
        return (try? AttributedString(markdown: message.content, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(message.content)
    }

    var body: some View {
        Text(formatted)
            .font(.system(size: message.role == "user" ? 11 : 13))
            .foregroundStyle(message.role == "user" ? Palette.secondary : .white.opacity(0.9))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
