import AppKit
import SwiftUI

/// The cover in the middle of the screen, on a slowly drifting gradient of its own colors.
/// Controls appear while the pointer moves and fade away, with the pointer, once it rests.
struct FullScreenPlayerView: View {
    let nowPlaying: NowPlayingController
    let pulse: AudioPulse
    let settings: AppSettings
    let lyrics: LyricsController
    let close: () -> Void

    @State private var showsControls = true
    @State private var hideTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let idleDelay: Duration = .seconds(2.5)

    var body: some View {
        let track = nowPlaying.track
        GeometryReader { proxy in
            let showsLyrics = settings.lyricsInFullScreen && track != nil
            let coverSide = showsLyrics
                ? min(proxy.size.height * 0.44, proxy.size.width * 0.28)
                : min(proxy.size.height * 0.5, proxy.size.width * 0.42)
            ZStack {
                AlbumColorsBackground(colors: colors, animated: !reduceMotion)

                HStack(spacing: 0) {
                    player(track: track, coverSide: coverSide)
                        .frame(maxWidth: .infinity)
                    if showsLyrics {
                        LyricsPanel(lyrics: lyrics, nowPlaying: nowPlaying, exitFullScreen: close)
                            .frame(width: proxy.size.width * 0.46)
                            .padding(.trailing, proxy.size.width * 0.04)
                            .transition(.opacity.combined(with: .offset(x: 60)))
                    }
                }
                .animation(.spring(response: 0.55, dampingFraction: 0.88), value: showsLyrics)
            }
            .overlay(alignment: .topLeading) {
                IconButton(symbol: "xmark", size: 14, help: "Exit Full Screen (Esc)", action: close)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(28)
                    .opacity(showsControls ? 1 : 0)
                    .allowsHitTesting(showsControls)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    IconButton(
                        symbol: settings.lyricsInFullScreen ? "quote.bubble.fill" : "quote.bubble",
                        size: 14,
                        help: settings.lyricsInFullScreen ? "Hide Lyrics (L)" : "Show Lyrics (L)"
                    ) {
                        settings.lyricsInFullScreen.toggle()
                    }
                    if settings.glowWithMusic {
                        IconButton(
                            symbol: settings.glowInFullScreen ? "lightbulb.max.fill" : "lightbulb.slash",
                            size: 14,
                            help: settings.glowInFullScreen ? "Turn Off the Beat Light" : "Turn On the Beat Light"
                        ) {
                            settings.glowInFullScreen.toggle()
                        }
                    }
                }
                .foregroundStyle(.white.opacity(0.8))
                .padding(28)
                .opacity(showsControls ? 1 : 0)
                .allowsHitTesting(showsControls)
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.3), value: showsControls)
        .onContinuousHover { phase in
            if case .active = phase { revealControls() }
        }
        .onChange(of: settings.lyricsInFullScreen) { _, visible in
            if settings.sleepWallpaper { settings.lyricsOnNextLock = visible }
        }
        .onAppear(perform: revealControls)
        .onDisappear { hideTask?.cancel() }
    }

    private func player(track: Track?, coverSide: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ArtworkView(image: nowPlaying.artwork, cornerRadius: coverSide * 0.04)
                .frame(width: coverSide, height: coverSide)
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Fermer le plein écran")
                .accessibilityAction { close() }
                .shadow(color: .black.opacity(0.35), radius: 40, y: 18)
                .background {
                    if showsGlow {
                        CoverGlow(
                            pulse: pulse,
                            color: Color(nsColor: nowPlaying.accentColor ?? .white),
                            cornerRadius: coverSide * 0.04,
                            blur: 46,
                            restingOpacity: nowPlaying.isPlaying ? 0.15 : 0,
                            isPlaying: nowPlaying.isPlaying
                        )
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.3), value: showsGlow)
                .scaleEffect(nowPlaying.isPlaying || track == nil ? 1 : 0.94)
                .animation(.spring(response: 0.5, dampingFraction: 0.85), value: nowPlaying.isPlaying)

            VStack(spacing: 6) {
                Text(track?.title ?? "Nothing playing")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
                if let subtitle = subtitle(for: track) {
                    Text(subtitle)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
            .frame(maxWidth: max(coverSide * 1.6, 440))
            .padding(.top, 36)

            // Always laid out, so the cover doesn't shift when controls come and go.
            VStack(spacing: 10) {
                if let playback = nowPlaying.playback {
                    PlaybackScrubber(playback: playback, onSeek: nowPlaying.seek(to:))
                }
                PlaybackControls(nowPlaying: nowPlaying)
            }
            .frame(width: 340)
            .scaleEffect(1.25)
            .padding(.top, 40)
            .opacity(showsControls ? 1 : 0)
            .allowsHitTesting(showsControls)

            Spacer(minLength: 0)
        }
        .padding(.bottom, 20)
    }

    private var showsGlow: Bool {
        settings.glowWithMusic && settings.glowInFullScreen
    }

    private var colors: [Color] {
        let palette = nowPlaying.palette
        guard !palette.isEmpty else {
            return [Color(white: 0.16), Color(white: 0.1), Color(white: 0.22), Color(white: 0.08)]
        }
        return palette.map { Color(nsColor: $0) }
    }

    private func subtitle(for track: Track?) -> String? {
        guard let track else { return nil }
        let parts = [nowPlaying.artistName, track.album].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " — ")
    }

    private func revealControls() {
        showsControls = true
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: Self.idleDelay)
            guard !Task.isCancelled else { return }
            showsControls = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }
}
