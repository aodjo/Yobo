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
    @State private var expandedSession: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if model.aiConversations.isEmpty {
                Text("저장된 대화 없음").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(AIConversation.sessions(model.aiConversations), id: \.first?.id) { session in
                            if let newest = session.first {
                                let expanded = expandedSession == newest.id
                                VStack(spacing: 0) {
                                    HStack(spacing: 0) {
                                        historyRow(newest)
                                        if session.count > 1 {
                                            Button {
                                                withAnimation(reduceMotion || model.reduceMotion ? nil : .smooth(duration: 0.22)) {
                                                    expandedSession = expanded ? nil : newest.id
                                                }
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Text("\(session.count)").monospacedDigit()
                                                    Image(systemName: "chevron.down")
                                                        .rotationEffect(.degrees(expanded ? 180 : 0))
                                                }
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Palette.accent)
                                                .padding(.horizontal, 12).frame(minHeight: 40)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(SoftButtonStyle())
                                            .accessibilityLabel("대화 \(session.count)개 \(expanded ? "접기" : "펼치기")")
                                        }
                                    }
                                    if expanded {
                                        ForEach(session.dropFirst()) { entry in
                                            historyRow(entry).padding(.leading, 14)
                                        }
                                    }
                                }
                                .background(.white.opacity(session.contains { $0.id == model.activeAIConversationID } ? 0.06 : 0.025),
                                            in: RoundedRectangle(cornerRadius: 9))
                            }
                        }
                    }
                }
            }
        }
        .frame(height: 192)
        .accessibilityIdentifier("ai.history.list")
    }

    /**
     * Displays a single resumable conversation inside a history group.
     *
     * The latest reply is flattened for the preview. Opening and deleting use
     * only this entry's identifier, including when its siblings are collapsed.
     *
     * @param {AIConversation} entry - The conversation to preview.
     * @returns {some View} A compact row with a conversation-specific menu.
     * @example
     * historyRow(conversation)
     */
    private func historyRow(_ entry: AIConversation) -> some View {
        let preview = entry.messages.last?.content ?? ""
        return Button { model.openAIConversation(entry.id) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 12) {
                    Text(entry.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(entry.updatedAt, format: .dateTime.month().day().hour().minute())
                        .font(.system(size: 10)).foregroundStyle(Palette.tertiary)
                }
                Text((try? AttributedString(markdown: String(preview.prefix(240)))) ?? AttributedString(preview))
                    .font(.system(size: 11)).foregroundStyle(Palette.secondary).lineLimit(1)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle())
        .contextMenu {
            Button("대화 삭제", role: .destructive) { model.deleteAIConversation(entry.id) }
        }
        .accessibilityIdentifier("ai.conversation.\(entry.id.uuidString)")
    }

}

struct AIConversationTranscript: View {
    @ObservedObject var model: YoboModel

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
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    let reduce = model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                    withAnimation(reduce ? nil : .smooth(duration: 0.2)) {
                        model.fitAITranscript(to: height)
                    }
                }
                .frame(minHeight: model.aiTranscriptHeight, alignment: .top)
                .id("ai.transcript.content")
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: model.expanded) { _, expanded in
                if expanded { proxy.scrollTo("ai.transcript.content", anchor: .bottom) }
            }
            .onChange(of: model.activeAIConversationID) { _, _ in
                proxy.scrollTo("ai.transcript.content", anchor: .bottom)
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
