import AppKit
import SwiftUI

struct MusicView: View {
    @ObservedObject var music: MusicStore
    var active: Bool
    var reducedMotion: Bool
    @State private var hoveringArtwork = false

    var body: some View {
        Group {
            if let snapshot = music.current, let track = snapshot.track {
                TimelineView(.animation(minimumInterval: 0.1, paused: !active || !snapshot.playing)) { timeline in
                    HStack(alignment: .center, spacing: 0) {
                        VStack(spacing: 8) {
                            cover
                            if music.lyrics != nil {
                                VStack(spacing: 4) {
                                    Text(track.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                                    Text(track.artist).font(.system(size: 10)).foregroundStyle(Palette.secondary)
                                }
                                .lineLimit(1).truncationMode(.tail)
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
                        Text(music.snapshots.contains(where: { $0.access == .needsPermission || $0.access == .denied || $0.access == .unavailable }) ? "음악 앱 연결" : "재생 중인 음악 없음")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.secondary)
                        HStack(spacing: 16) {
                            ForEach(music.snapshots, id: \.player) { snapshot in
                                Button {
                                    music.connect(snapshot.player)
                                } label: {
                                    HStack(spacing: 5) {
                                        if music.connecting == snapshot.player { ProgressView().controlSize(.mini) }
                                        else { Image(systemName: snapshot.player.symbol) }
                                        Text(connectionTitle(snapshot))
                                    }
                                    .font(.system(size: 11)).foregroundStyle(Palette.accent)
                                }
                                .buttonStyle(.plain)
                                .disabled(music.connecting != nil)
                                .accessibilityIdentifier("music.connect.\(snapshot.player.rawValue)")
                            }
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
        .onAppear { if active { music.start() } }
        .onChange(of: active) { _, visible in visible ? music.start() : music.stop() }
        .onDisappear { music.stop() }
    }

    private var cover: some View {
        ZStack {
            if let artwork = music.artwork {
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.055))
                    .overlay { Image(systemName: "music.note").font(.system(size: 23, weight: .light)).foregroundStyle(Palette.tertiary) }
            }
            if music.lyrics != nil {
                Color.black.opacity(hoveringArtwork ? 0.55 : 0)
                transport.opacity(hoveringArtwork ? 1 : 0)
                    .allowsHitTesting(hoveringArtwork)
            }
        }
        .frame(width: music.lyrics == nil ? 104 : 96, height: music.lyrics == nil ? 104 : 96)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { hoveringArtwork = $0 }
        .animation(.easeOut(duration: reducedMotion ? 0 : 0.15), value: hoveringArtwork)
        .help(music.current?.player.title ?? "음악")
        .contextMenu {
            Button("자동 선택") { music.selectPlayer(nil) }
            ForEach(MusicPlayer.allCases) { player in
                Button(player.title) { music.selectPlayer(player) }
                Button("\(player.title) 연결") { music.connect(player) }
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

    /**
     * Names the next useful action for an idle or unauthorized player.
     *
     * @param {MusicSnapshot} snapshot - The player's latest connection state.
     * @returns {String} A short app-specific connection, launch, or settings label.
     * @example
     * let label = connectionTitle(snapshot)
     */
    private func connectionTitle(_ snapshot: MusicSnapshot) -> String {
        let action = snapshot.access == .denied ? "권한 설정"
            : snapshot.access == .needsPermission || snapshot.access == .unavailable ? "연결" : "열기"
        return snapshot.player.title + " " + action
    }
}

struct MusicLyricsView: View {
    let lyrics: MusicLyrics
    let position: TimeInterval
    let reducedMotion: Bool

    var body: some View {
        ScrollViewReader { proxy in
            let highlighted = lyrics.activeIndex(at: position)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        Text(line.text)
                            .font(.system(size: 13, weight: highlighted == index ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(!lyrics.synchronized || highlighted == index ? 0.94 : 0.3))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .id(line.id)
                    }
                }
                .padding(.vertical, 8)
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                       .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .onChange(of: highlighted, initial: true) { _, index in
                guard let index else { return }
                withAnimation(.easeInOut(duration: reducedMotion ? 0 : 0.35)) {
                    proxy.scrollTo(lyrics.lines[index].id, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("가사 · \(lyrics.source)")
        .accessibilityIdentifier("music.lyrics")
    }
}
