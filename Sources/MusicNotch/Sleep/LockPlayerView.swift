import AppKit
import SwiftUI

enum LockMode {
    case compact, cover, lyrics

    // The bottom of the transport stays in place as the cover grows.
    var size: CGSize {
        switch self {
        case .compact: CGSize(width: 424, height: 192)
        case .cover: CGSize(width: 424, height: 582)
        case .lyrics: CGSize(width: 1360, height: 700)
        }
    }

    func scale(in screen: CGSize) -> CGFloat {
        if self == .lyrics { return min(screen.width / 1512, screen.height / 982) }
        return min(1.15, screen.height * 0.59 / 582, screen.width * 0.92 / size.width)
    }
}

/// Paint the whole panel with the album palette, including the menu bar and notch.
struct AlbumWash: View {
    let nowPlaying: NowPlayingController

    var body: some View {
        let palette = nowPlaying.palette.map { Color(nsColor: $0) }
        let colors = palette.isEmpty ? [Color(white: 0.24), .indigo, .black, .gray] : palette
        AlbumColorsBackground(colors: colors, animated: false)
            .ignoresSafeArea()
    }
}

/// An uninterrupted backdrop with a local clock. The panel is mouse-transparent
/// and cannot take focus. Collapsing the player exposes the native lock screen.
struct LockBackground: View {
    let nowPlaying: NowPlayingController

    var body: some View {
        GeometryReader { proxy in
            AlbumWash(nowPlaying: nowPlaying)
                .overlay(alignment: .top) {
                    TimelineView(.everyMinute) { tick in
                        let time = Calendar.autoupdatingCurrent.dateComponents([.hour, .minute], from: tick.date)
                        Text(verbatim: String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0))
                            .font(.system(size: min(proxy.size.height * 0.082, proxy.size.width * 0.105),
                                          weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.96))
                            .shadow(color: .black.opacity(0.24), radius: 14, y: 3)
                    }
                    .padding(.top, proxy.size.height * 0.055)
                }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct LockPlayerView: View {
    let nowPlaying: NowPlayingController
    let lyrics: LyricsController
    let mode: LockMode
    let change: (LockMode) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSnapshot) private var snapshot

    @Namespace private var zoom

    private var compact: Bool { mode == .compact }

    var body: some View {
        Group {
            if mode == .lyrics {
                HStack(spacing: 80) {
                    lyricsPlayer.frame(width: 600)
                    LyricsPanel(lyrics: lyrics, nowPlaying: nowPlaying)
                        .frame(width: 680, height: mode.size.height)
                        .clipped()
                }
            } else {
                VStack(spacing: 24) {
                    if !compact {
                        artwork(side: 366)
                            .shadow(color: .black.opacity(0.32), radius: 16, y: 8)
                            .transition(.identity)
                    }
                    transport
                }
                .frame(width: 424)
            }
        }
        .frame(width: mode.size.width, height: mode.size.height, alignment: .bottom)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88), value: compact)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    private func artwork(side: CGFloat) -> some View {
        Button {
            change(compact ? .cover : .compact)
        } label: {
            ArtworkView(image: nowPlaying.artwork, cornerRadius: compact ? 8 : 12)
                .frame(width: side, height: side)
                .matchedGeometryEffect(id: "artwork", in: zoom)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .accessibilityLabel(compact ? "Agrandir la pochette" : "Réduire la pochette")
    }

    private var lyricsPlayer: some View {
        VStack(spacing: 0) {
            artwork(side: 424)
                .shadow(color: .black.opacity(0.32), radius: 38, y: 16)
            Text(nowPlaying.track?.title ?? "")
                .font(.system(size: 30, weight: .bold))
                .padding(.top, 34)
            Text([nowPlaying.artistName, nowPlaying.track?.album ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " — "))
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .padding(.top, 6)
            if let playback = nowPlaying.playback {
                PlaybackScrubber(playback: playback, onSeek: nowPlaying.seek)
                    .id(playback.track.id)
                    .frame(width: 340)
                    .scaleEffect(1.25)
                    .padding(.top, 36)
            }
            buttons.frame(width: 424).padding(.top, 14)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.74)
    }

    private var transport: some View {
        VStack(spacing: 7) {
            HStack(spacing: 12) {
                if compact { artwork(side: 60).transition(.identity) }
                VStack(alignment: compact ? .leading : .center, spacing: 1) {
                    Text(nowPlaying.track?.title ?? "Aucune lecture")
                        .font(.system(size: 19, weight: .semibold))
                    Text(nowPlaying.artistName)
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.62))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: compact ? .leading : .center)
                .padding(.horizontal, compact ? 0 : 32)
                .contentShape(Rectangle())
                .onTapGesture { change(compact ? .cover : .compact) }
            }
            .padding(.trailing, compact ? 32 : 0)
            .frame(height: 60)
            .overlay(alignment: .trailing) {
                EqualizerBars(color: .white, isAnimating: nowPlaying.isPlaying && !reduceMotion)
                    .frame(width: 20, height: 18)
                    .opacity(0.46)
                    .padding(.trailing, 6)
                    .allowsHitTesting(false)
            }

            if let playback = nowPlaying.playback {
                LockProgress(playback: playback, seek: nowPlaying.seek)
                    .id(playback.track.id)
            }
            buttons
        }
        .padding(.horizontal, 19)
        .frame(width: 400, height: 168)
        .background {
            let shape = RoundedRectangle(cornerRadius: 29, style: .continuous)
            ZStack {
                if !snapshot { shape.fill(.ultraThinMaterial) }
                shape.fill(Color(red: 0.046, green: 0.063, blue: 0.082).opacity(snapshot ? 0.76 : 0.58))
                shape.fill(Color(nsColor: nowPlaying.accentColor ?? .gray).opacity(0.07))
                shape.strokeBorder(.white.opacity(0.1), lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.14), radius: 9, y: 4)
        }
        .padding(.bottom, 12)
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            control(mode == .lyrics ? "quote.bubble.fill" : "quote.bubble", 21, "Paroles", secondary: mode != .lyrics) {
                change(mode == .lyrics ? .cover : .lyrics)
            }
            Spacer()
            control("backward.fill", 26, "Morceau précédent") { nowPlaying.skip(forward: false) }
            Spacer()
            control(nowPlaying.isPlaying ? "pause.fill" : "play.fill", 34,
                    nowPlaying.isPlaying ? "Pause" : "Lecture") { nowPlaying.togglePlayPause() }
            Spacer()
            control("forward.fill", 26, "Morceau suivant") { nowPlaying.skip(forward: true) }
            Spacer()
            let muted = nowPlaying.playback?.volume == 0
            control(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", 19,
                    muted ? "Rétablir le son" : "Couper le son", secondary: true) { nowPlaying.toggleMute() }
                .disabled(nowPlaying.playback?.volume == nil)
        }
    }

    private func control(_ symbol: String, _ size: CGFloat, _ label: String,
                         secondary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(.white.opacity(secondary ? 0.55 : 0.96))
                .frame(width: secondary ? 40 : 56, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.86))
        .accessibilityLabel(Text(label))
    }
}

private struct LockProgress: View {
    let playback: PlaybackState
    let seek: (TimeInterval) -> Void
    @State private var drag: Double?
    @Environment(\.isSnapshot) private var snapshot

    var body: some View {
        let total = playback.track.duration
        TimelineView(.animation(minimumInterval: 0.25, paused: snapshot || !playback.isPlaying || drag != nil)) { tick in
            let seconds = snapshot ? playback.position : playback.position(at: tick.date)
            let fraction = drag ?? (total > 0 ? max(0, min(1, seconds / total)) : 0)
            HStack(spacing: 9) {
                Text(formatDuration(fraction * total))
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.18))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(.white.opacity(0.82)).frame(width: geo.size.width * fraction)
                        }
                        .clipShape(Capsule())
                        .frame(height: drag == nil ? 7 : 10)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { drag = max(0, min(1, $0.location.x / max(1, geo.size.width))) }
                            .onEnded { _ in
                                if let drag, total > 0 { seek(drag * total) }
                                drag = nil
                            })
                }
                Text("−" + formatDuration((1 - fraction) * total))
            }
            .frame(height: 21)
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.65))
        }
    }
}
