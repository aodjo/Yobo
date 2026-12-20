import AppKit
import SwiftUI

struct MusicView: View {
    @ObservedObject var music: MusicStore
    var active: Bool
    var reducedMotion: Bool
    private var coverSize: CGFloat { music.lyrics == nil ? 104 : 76 }

    var body: some View {
        Group {
            if let snapshot = music.current, let track = snapshot.track {
                TimelineView(.animation(minimumInterval: 0.1, paused: !active || !snapshot.playing)) { timeline in
                    HStack(alignment: .center, spacing: 0) {
                        VStack(spacing: 4) {
                            cover
                            if music.lyrics != nil {
                                VStack(spacing: 2) {
                                    Text(track.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                                    Text(track.artist).font(.system(size: 10)).foregroundStyle(Palette.secondary)
                                }
                                .lineLimit(1).truncationMode(.tail)
                                transport
                            }
                        }
                        .frame(width: 190)
                        Spacer(minLength: 0)
                        Group {
                            if let lyrics = music.lyrics {
                                MusicLyricsView(lyrics: lyrics, position: snapshot.position(at: timeline.date), reducedMotion: reducedMotion)
                            } else {
                                VStack(alignment: .leading, spacing: 7) {
                                    Text(track.title).font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.93)).lineLimit(2)
                                    Text(track.artist).font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(1)
                                    transport.padding(.top, 8)
                                }
                                .padding(.leading, 40)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            }
                        }
                        .frame(width: 252)
                        .id(snapshot.identity)
                        .transition(.opacity)
                    }
                }
                .frame(height: 144)
                .padding(.top, 20)
                .animation(.easeOut(duration: reducedMotion ? 0 : 0.2), value: music.lyrics != nil)
            } else {
                HStack(spacing: 36) {
                    Image(systemName: "music.note")
                        .font(.system(size: 29, weight: .light)).foregroundStyle(Palette.tertiary)
                        .frame(width: 150, height: 104)
                    VStack(alignment: .leading, spacing: 14) {
                        if music.snapshots.contains(where: { $0.access == .denied }) {
                            Button("음악 앱 제어 권한 설정") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .font(.system(size: 12)).foregroundStyle(Palette.secondary).buttonStyle(.plain)
                        } else {
                            Text(!music.hasLoaded ? "재생 정보 확인 중…" : music.snapshots.contains(where: { $0.access == .unavailable }) ? "재생 정보를 가져올 수 없습니다." : "재생 중인 음악 없음")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 144).padding(.top, 20)
            }
        }
        .frame(height: Utility.music.height, alignment: .top)
        .overlay(alignment: .bottomTrailing) {
            if let error = music.error {
                Text(error).font(.system(size: 10)).foregroundStyle(Palette.secondary)
                    .lineLimit(1).padding(.bottom, 27)
            }
        }
    }

    private var cover: some View {
        ZStack {
            if let artwork = music.artwork {
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.055))
                    .overlay { Image(systemName: "music.note").font(.system(size: 23, weight: .light)).foregroundStyle(Palette.tertiary) }
            }
        }
        .frame(width: coverSize, height: coverSize)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .help(music.current?.player.title ?? "음악")
        .contextMenu {
            Button("자동 선택") { music.selectPlayer(nil) }
            ForEach(MusicPlayer.allCases) { player in
                Button(player.title) { music.selectPlayer(player) }
            }
            Divider()
            Button("가사 다시 불러오기") { music.retryLyrics() }
        }
        .accessibilityLabel("앨범 커버")
        .accessibilityIdentifier("music.artwork")
    }

    private var transport: some View {
        HStack(spacing: 4) {
            transportButton("backward.end.fill", label: "이전 곡", command: .previous)
            transportButton(music.current?.playing == true ? "pause.fill" : "play.fill", label: music.current?.playing == true ? "일시 정지" : "재생", command: .togglePlayback)
            transportButton("forward.end.fill", label: "다음 곡", command: .next)
        }
        .disabled(music.commandPending)
    }

    /**
     * Renders a compact playback control bound to the currently displayed source.
     *
     * @param {String} symbol - The control's SF Symbol name.
     * @param {String} label - A functional Korean accessibility label.
     * @param {MusicCommand} command - The transport action to send.
     * @returns {some View} A small native playback button.
     * @example
     * transportButton("play.fill", label: "재생", command: .togglePlayback)
     */
    private func transportButton(_ symbol: String, label: String, command: MusicCommand) -> some View {
        Button { music.perform(command) } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.85)).frame(width: 25, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(SoftButtonStyle()).help(label).accessibilityLabel(label)
    }


}

struct MusicLyricsView: View {
    let lyrics: MusicLyrics
    let position: TimeInterval
    let reducedMotion: Bool
    @State private var cascade: (target: Int, direction: CGFloat)?
    private var slide: Animation {
        reducedMotion ? .easeOut(duration: 0.18) : .spring(duration: 0.56, bounce: 0.24)
    }

    var body: some View {
        ScrollViewReader { proxy in
            let highlighted = lyrics.activeIndex(at: position)
            let target = lyrics.focusIndex(at: position)
            GeometryReader { viewport in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                            let distance = index - (cascade?.target ?? index)
                            let step = !reducedMotion && (1...5).contains(distance) ? min(3, distance) : 0
                            let bright = target == nil || highlighted == index
                            Text(line.text)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .opacity(bright ? 1 : 0.38)
                                .animation(reducedMotion ? .easeOut(duration: 0.15) : .easeInOut(duration: 0.22), value: bright)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .keyframeAnimator(initialValue: CGFloat.zero, trigger: step == 0 ? nil : cascade?.target) { row, lag in
                                    row.offset(y: lag)
                                } keyframes: { _ in
                                    let delay = Double(step) * 0.045
                                    CubicKeyframe((cascade?.direction ?? 0) * CGFloat(step) * 4, duration: 0.1 + delay / 2)
                                    SpringKeyframe(0, duration: 0.46 + delay / 2, spring: .init(duration: 0.42, bounce: 0.24))
                                }
                                .id(line.id)
                        }
                    }
                    .padding(.vertical, target != nil ? viewport.size.height / 2 : 8)
                }
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.18),
                                       .init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .onChange(of: target, initial: true) { previous, index in
                guard let index else { return }
                if let previous, abs(index - previous) == 1, !reducedMotion {
                    cascade = (index, index < previous ? -1 : 1)
                } else {
                    cascade = nil
                }
                withAnimation(previous == index ? nil : slide) {
                    proxy.scrollTo(lyrics.lines[index].id, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("가사 · \(lyrics.source)")
        .accessibilityIdentifier("music.lyrics")
    }
}
