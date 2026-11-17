import AppKit
import SwiftUI

struct VoiceInputView: View {
    @ObservedObject var model: YoboModel

    private var reducedMotion: Bool { model.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var body: some View {
        VStack(spacing: 10) {
            Button {
                if model.voiceState == .listening || model.voiceState == .requestingPermission {
                    model.stopVoiceInput(hide: false)
                } else { model.beginVoiceInput() }
            } label: {
                VoiceWaveform(level: model.voiceLevel, listening: model.voiceState == .listening, reducedMotion: reducedMotion)
                    .frame(width: 166, height: 42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.voiceState == .listening ? "마이크 중지" : "음성 입력 시작")
            .accessibilityIdentifier("voice.microphone")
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
            } else if model.voiceState == .idle {
                Image(systemName: "mic.fill")
                    .font(.system(size: 11)).foregroundStyle(Palette.secondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct VoiceWaveform: View {
    var level: Double
    var listening: Bool
    var reducedMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !listening || reducedMotion)) { timeline in
            Canvas { context, size in
                let time = listening && !reducedMotion ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100) : 0
                let amplitude = min(1, max(0, level.isFinite ? level : 0))
                for layer in 0..<3 {
                    var path = Path()
                    for step in 0...96 {
                        let position = Double(step) / 96
                        let envelope = pow(sin(position * .pi), 1.5)
                        let height = (2 + amplitude * 18) * (1 - Double(layer) * 0.2)
                        let displacement = sin(position * .pi * 4 - time * 3 + Double(layer) * 0.8) * envelope * height
                        let point = CGPoint(x: position * size.width, y: size.height / 2 + displacement)
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    context.stroke(path, with: .linearGradient(
                        Gradient(colors: [.cyan.opacity(listening ? 0.8 : 0.3), .blue.opacity(listening ? 0.9 : 0.3), Palette.accent]),
                        startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)),
                        style: StrokeStyle(lineWidth: layer == 0 ? 2 : 1, lineCap: .round))
                    context.opacity *= 0.6
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
