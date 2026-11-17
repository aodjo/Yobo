import SwiftUI

struct VoiceInputView: View {
    @ObservedObject var model: YoboModel

    var body: some View {
        GeometryReader { geometry in
            Button {
                if model.voiceState == .listening || model.voiceState == .requestingPermission {
                    model.stopVoiceInput(hide: false)
                } else { model.beginVoiceInput() }
            } label: {
                YoboMark().scaleEffect(3)
                    .frame(width: 100, height: 64)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .position(x: geometry.size.width / 2, y: Utility.home.height / 2)
            .accessibilityLabel(model.voiceState == .listening ? "마이크 중지" : "음성 입력 시작")
            .accessibilityIdentifier("voice.microphone")
            Group {
                if let message = model.voiceState.message {
                    HStack(spacing: 8) {
                        Text(message)
                            .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                        if model.voiceState == .microphoneDenied || model.voiceState == .speechDenied {
                            Button("설정 열기") { model.openVoiceSettings() }
                                .font(.system(size: 11)).buttonStyle(.plain).foregroundStyle(Palette.accent)
                        }
                    }
                } else if !model.aiDraft.isEmpty {
                    Text(model.aiDraft)
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2).multilineTextAlignment(.center)
                        .accessibilityIdentifier("voice.transcript")
                }
            }
            .frame(width: geometry.size.width)
            .position(x: geometry.size.width / 2, y: 128)
        }
    }
}
