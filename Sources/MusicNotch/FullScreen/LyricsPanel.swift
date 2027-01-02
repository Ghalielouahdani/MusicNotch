import SwiftUI

/// The playing song's lyrics beside the cover. Synced lyrics follow the song and
/// light up the line being sung; clicking a line jumps there.
struct LyricsPanel: View {
    let lyrics: LyricsController
    let nowPlaying: NowPlayingController
    var exitFullScreen: (() -> Void)? = nil

    var body: some View {
        Group {
            switch lyrics.state {
            case .idle, .loading:
                ProgressView()
                    .environment(\.colorScheme, .dark)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .retrying:
                message("Lyrics aren't loading. Trying again…")
            case .missing:
                VStack(spacing: 18) {
                    Text("No matching lyrics on LRCLIB")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    HStack(spacing: 12) {
                        Button("Try Again", systemImage: "arrow.clockwise", action: lyrics.retry)
                        // Only the unlocked full-screen player can open another app.
                        if let exitFullScreen, let source = nowPlaying.track?.source,
                           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleID) {
                            Button("Open \(source.displayName)", systemImage: "arrow.up.right") {
                                exitFullScreen()
                                NSWorkspace.shared.openApplication(at: url, configuration: .init())
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded(.instrumental):
                message("Instrumental")
            case .loaded(.plain(let text)):
                PlainLyricsView(text: text)
            case .loaded(.synced(let lines)):
                SyncedLyricsView(lines: lines, nowPlaying: nowPlaying)
            }
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.14),
                    .init(color: .black, location: 0.86),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .animation(.easeOut(duration: 0.25), value: lyrics.state)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SyncedLyricsView: View {
    let lines: [LyricLine]
    let nowPlaying: NowPlayingController

    @State private var current: Int?

    /// Lights a line a touch early, the way the eye leads the voice.
    private static let lead: TimeInterval = 0.25

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 26) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            LyricLineView(text: line.text, isCurrent: index == current, isPast: index < (current ?? 0))
                                .id(index)
                                .onTapGesture { nowPlaying.seek(to: line.time) }
                        }
                    }
                    .padding(.vertical, proxy.size.height / 2)
                    .padding(.horizontal, 8)
                }
                .scrollIndicators(.never)
                .onChange(of: current) { _, index in
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) {
                        reader.scrollTo(index ?? 0, anchor: .center)
                    }
                }
                .onAppear { reader.scrollTo(current ?? 0, anchor: .center) }
            }
        }
        .task(id: lines) {
            while !Task.isCancelled {
                if let playback = nowPlaying.playback {
                    let position = playback.position(at: Date()) + Self.lead
                    let index = lines.lastIndex { $0.time <= position }
                    if index != current { current = index }
                }
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }
}

private struct LyricLineView: View {
    let text: String
    let isCurrent: Bool
    let isPast: Bool

    @State private var isHovering = false

    var body: some View {
        Text(text.isEmpty ? "♪" : text)
            .font(.system(size: 34, weight: .bold))
            .foregroundStyle(.white.opacity(opacity))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scaleEffect(isCurrent ? 1 : 0.97, anchor: .leading)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.35), value: isCurrent)
            .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    private var opacity: Double {
        if isCurrent { return 1 }
        if isHovering { return 0.7 }
        return isPast ? 0.3 : 0.4
    }
}

private struct PlainLyricsView: View {
    let text: String

    var body: some View {
        ScrollView(.vertical) {
            Text(text)
                .font(.system(size: 26, weight: .bold))
                .lineSpacing(10)
                .foregroundStyle(.white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 120)
                .padding(.horizontal, 8)
        }
        .scrollIndicators(.never)
    }
}
