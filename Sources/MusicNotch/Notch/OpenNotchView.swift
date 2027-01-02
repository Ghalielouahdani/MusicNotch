import AppKit
import SwiftUI

struct OpenNotchView: View {
    let model: NotchViewModel
    let nowPlaying: NowPlayingController
    let playlists: PlaylistsController
    let pulse: AudioPulse
    let actions: NotchActions

    var body: some View {
        VStack(spacing: 0) {
            NotchHeader(
                source: nowPlaying.track?.source,
                notice: playlists.notice,
                isSearching: model.isSearching,
                toggleSearch: searchAction,
                openFullScreen: nowPlaying.track == nil ? nil : actions.openFullScreen,
                openSettings: actions.openSettings
            )
                .frame(height: model.notchSize.height)
                .padding(.horizontal, 30)

            HStack(alignment: .top, spacing: 22) {
                NowPlayingSection(nowPlaying: nowPlaying, pulse: pulse, openPlayer: actions.openPlayer, openFullScreen: actions.openFullScreen)
                    .frame(width: 314)
                PlaylistSection(model: model, playlists: playlists, track: nowPlaying.track, isPlaying: nowPlaying.isPlaying, actions: actions)
            }
            .padding(.top, 10)
            .padding(.horizontal, 30)
            .padding(.bottom, 18)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .background {
            NotchAlbumBackground(
                palette: nowPlaying.palette,
                blackBand: model.notchSize.height / model.openSize.height
            )
        }
    }

    private var searchAction: (() -> Void)? {
        guard playlists.phase == .ready else { return nil }
        return { toggleSearch() }
    }

    private func toggleSearch() {
        withAnimation(.spring(response: 0.3, dampingFraction: 1)) {
            if model.isSearching {
                model.isSearching = false
                model.searchQuery = ""
            } else {
                model.isSearching = true
            }
        }
    }
}

/// The band beside the hardware notch: the source on the left, the playlist
/// title (or the latest confirmation) and settings on the right.
private struct NotchHeader: View {
    let source: MusicSource?
    let notice: PlaylistsController.Notice?
    let isSearching: Bool
    /// Nil while there are no playlists to search.
    let toggleSearch: (() -> Void)?
    let openFullScreen: (() -> Void)?
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            if let source {
                HStack(spacing: 6) {
                    AppIcon(bundleID: source.bundleID).frame(width: 14, height: 14)
                    Text(source.displayName)
                }
                .transition(.opacity)
            }
            Spacer(minLength: 0)
            ZStack(alignment: .trailing) {
                if let notice {
                    NoticeLabel(notice: notice)
                        .id(notice.id)
                        .transition(.opacity.combined(with: .offset(y: 4)))
                } else {
                    SearchPlaylistsButton(isSearching: isSearching, action: toggleSearch)
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 1), value: notice)
            if let openFullScreen {
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", size: 10, help: "Full Screen Player", action: openFullScreen)
                    .padding(.leading, 8)
                    .transition(.opacity)
            }
            IconButton(symbol: "gearshape.fill", size: 11, help: "MusicNotch Settings", action: openSettings)
                .padding(.leading, openFullScreen == nil ? 8 : 0)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white.opacity(0.5))
    }
}

/// "Add to Playlist" in the header, which opens a search over the playlists.
private struct SearchPlaylistsButton: View {
    let isSearching: Bool
    let action: (() -> Void)?

    @State private var isHovering = false

    var body: some View {
        let isLit = (isHovering && action != nil) || isSearching
        Button { action?() } label: {
            HStack(spacing: 5) {
                Image(systemName: isSearching ? "xmark" : "magnifyingglass")
                    .font(.system(size: 9.5, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text("Add to Playlist")
            }
            .foregroundStyle(.white.opacity(isLit ? 0.9 : 0.5))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(.white.opacity(isLit ? 0.1 : 0)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .disabled(action == nil)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isLit)
        .help(isSearching ? "Close Search (Esc)" : "Search Playlists")
        .accessibilityLabel(isSearching ? "Close Playlist Search" : "Search Playlists")
    }
}

private struct NoticeLabel: View {
    let notice: PlaylistsController.Notice

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
            Text(notice.text).lineLimit(1)
        }
        .foregroundStyle(notice.kind == .error ? Color(red: 1, green: 0.62, blue: 0.4) : .white.opacity(0.85))
        .frame(maxWidth: 190, alignment: .trailing)
    }

    private var symbol: String {
        switch notice.kind {
        case .added: "checkmark"
        case .removed: "minus"
        case .playing: "play.fill"
        case .info: "info.circle"
        case .error: "exclamationmark.triangle.fill"
        }
    }
}

// MARK: Now playing

struct NowPlayingSection: View {
    let nowPlaying: NowPlayingController
    let pulse: AudioPulse
    let openPlayer: () -> Void
    let openFullScreen: () -> Void

    var body: some View {
        let track = nowPlaying.track
        HStack(alignment: .top, spacing: 14) {
            Button(action: openFullScreen) {
                ArtworkView(image: nowPlaying.artwork, cornerRadius: 12)
                    .frame(width: 96, height: 96)
                    .background {
                        CoverGlow(
                            pulse: pulse,
                            color: Color(nsColor: nowPlaying.accentColor ?? .black),
                            cornerRadius: 12,
                            blur: 12,
                            restingOpacity: nowPlaying.isPlaying ? 0.5 : 0,
                            isPlaying: nowPlaying.isPlaying
                        )
                        .offset(y: 4)
                    }
                    // Like Music: the cover rests a little smaller while paused.
                    .scaleEffect(nowPlaying.isPlaying || track == nil ? 1 : 0.93)
                    .animation(.spring(response: 0.45, dampingFraction: 0.82), value: nowPlaying.isPlaying)
            }
            .buttonStyle(PressableStyle(scale: 0.96))
            .help("Plein écran avec paroles")
            .accessibilityLabel("Plein écran avec paroles")
            .disabled(track == nil)

            VStack(alignment: .leading, spacing: 0) {
                Button(action: openPlayer) {
                    Text(track?.title ?? "Nothing playing")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(track == nil)
                .help(track.map { "Open \($0.source.displayName)" } ?? "")
                Text(subtitle(for: track))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .padding(.top, 1)

                Spacer(minLength: 4)

                if let playback = nowPlaying.playback {
                    PlaybackScrubber(playback: playback, onSeek: nowPlaying.seek(to:))
                }
                PlaybackControls(nowPlaying: nowPlaying)
                    .padding(.top, 4)
            }
            .frame(height: 96)
        }
    }

    private func subtitle(for track: Track?) -> String {
        guard let track else {
            return nowPlaying.deniedSources.isEmpty
                ? "Play something in Spotify or Music"
                : "Allow MusicNotch in Privacy & Security › Automation"
        }
        return nowPlaying.artistName.isEmpty ? track.album : nowPlaying.artistName
    }
}

struct PlaybackControls: View {
    let nowPlaying: NowPlayingController

    static let sideSlotWidth: CGFloat = 26

    @State private var showsVolume = false
    @State private var isHoveringSpeaker = false
    @State private var isHoveringSlider = false
    @State private var isDraggingVolume = false
    @State private var visibilityTask: Task<Void, Never>?

    var body: some View {
        let enabled = nowPlaying.track != nil
        let volume = nowPlaying.playback?.volume
        let accent = nowPlaying.track?.source.accent ?? .white
        let repeatSetting = nowPlaying.repeatSetting
        HStack(spacing: 0) {
            ZStack {
                // Shuffle and repeat flank the transport, like in the players themselves.
                HStack(spacing: 0) {
                    ModeButton(
                        symbol: "shuffle",
                        isOn: nowPlaying.playback?.isShuffling == true,
                        accent: accent,
                        help: nowPlaying.playback?.isShuffling == true ? "Turn Shuffle Off" : "Turn Shuffle On",
                        label: "Shuffle",
                        value: nowPlaying.playback?.isShuffling == true ? "On" : "Off",
                        action: { nowPlaying.toggleShuffle() }
                    )
                    .frame(width: Self.sideSlotWidth)
                    .disabled(nowPlaying.playback?.isShuffling == nil)

                    Spacer(minLength: 2)
                    HStack(spacing: 10) {
                        IconButton(symbol: "backward.fill", size: 14, help: "Previous") { nowPlaying.skip(forward: false) }
                        IconButton(symbol: nowPlaying.isPlaying ? "pause.fill" : "play.fill", size: 20,
                                   help: nowPlaying.isPlaying ? "Pause" : "Play") { nowPlaying.togglePlayPause() }
                        IconButton(symbol: "forward.fill", size: 14, help: "Next") { nowPlaying.skip(forward: true) }
                    }
                    Spacer(minLength: 2)

                    ModeButton(
                        symbol: repeatSymbol(repeatSetting),
                        isOn: repeatSetting != nil && repeatSetting != .off,
                        accent: accent,
                        help: repeatHelp(repeatSetting),
                        label: "Repeat",
                        value: repeatValue(repeatSetting),
                        action: { nowPlaying.cycleRepeat() }
                    )
                    .frame(width: Self.sideSlotWidth)
                    .disabled(repeatSetting == nil)
                }
                .opacity(showsVolume ? 0 : 1)
                .scaleEffect(showsVolume ? 0.94 : 1)
                .allowsHitTesting(!showsVolume)

                if showsVolume, let volume {
                    VolumeSlider(volume: volume, isDragging: $isDraggingVolume) { nowPlaying.setVolume($0) }
                        .padding(.leading, 10)
                        .padding(.trailing, 4)
                        .onHover { isHoveringSlider = $0 }
                        // Grows out of the speaker and folds back into it.
                        .transition(.scale(scale: 0.2, anchor: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity)

            VolumeButton(volume: volume) { nowPlaying.toggleMute() }
                .frame(width: Self.sideSlotWidth)
                .onHover { isHoveringSpeaker = $0 }
                .disabled(volume == nil)
        }
        .foregroundStyle(.white.opacity(enabled ? 0.92 : 0.3))
        .disabled(!enabled)
        .animation(.spring(response: 0.3, dampingFraction: 1), value: showsVolume)
        .onChange(of: isHoveringSpeaker || isHoveringSlider || isDraggingVolume) { _, engaged in
            updateVolumeVisibility(engaged: engaged)
        }
    }

    private func repeatSymbol(_ setting: RepeatSetting?) -> String {
        switch setting {
        case .once: "repeat.1"
        case .forever: "infinity"
        case .off, .all, nil: "repeat"
        }
    }

    /// Says what the next press does.
    private func repeatHelp(_ setting: RepeatSetting?) -> String {
        switch setting {
        case .off, nil: "Turn Repeat On"
        case .all: "Replay This Song Once"
        case .once: "Replay This Song Forever"
        case .forever: "Turn Repeat Off"
        }
    }

    private func repeatValue(_ setting: RepeatSetting?) -> String {
        switch setting {
        case .off, nil: "Off"
        case .all: "All"
        case .once: "This Song Once"
        case .forever: "This Song Forever"
        }
    }

    /// Opens only once the pointer rests on the speaker, so sweeping across it
    /// doesn't pop the slider; closes after a short pause so moving from the
    /// speaker onto the slider (or slipping off it) doesn't snap it shut.
    private func updateVolumeVisibility(engaged: Bool) {
        visibilityTask?.cancel()
        guard engaged != showsVolume else { return }
        visibilityTask = Task {
            try? await Task.sleep(for: engaged ? .milliseconds(400) : .milliseconds(650))
            guard !Task.isCancelled else { return }
            showsVolume = engaged
        }
    }
}

/// The speaker: its waves fill with the volume. Click to mute or unmute.
private struct VolumeButton: View {
    let volume: Double?
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let level = volume ?? 0
        let muted = level < 0.005
        Button(action: action) {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: level)
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(.white.opacity(isHovering && isEnabled ? 0.85 : 0.5))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(muted ? "Unmute" : "Mute")
        .accessibilityLabel(muted ? "Unmute" : "Mute")
        .accessibilityValue("Volume \(Int((level * 100).rounded())) percent")
    }
}

/// Same feel as the progress bar: grab anywhere, it follows the pointer 1:1.
private struct VolumeSlider: View {
    let volume: Double
    @Binding var isDragging: Bool
    let onChange: (Double) -> Void

    @State private var dragValue: Double?

    var body: some View {
        GeometryReader { proxy in
            let value = dragValue ?? volume
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(.white.opacity(0.92))
                    .frame(width: proxy.size.width * value)
            }
            .frame(height: isDragging ? 6 : 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        let level = min(1, max(0, gesture.location.x / max(proxy.size.width, 1)))
                        dragValue = level
                        onChange(level)
                    }
                    .onEnded { _ in
                        isDragging = false
                        dragValue = nil
                    }
            )
        }
        .frame(height: 26)
        .animation(.spring(response: 0.25, dampingFraction: 1), value: isDragging)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { volume }, set: { onChange($0) }), in: 0...1) {
                Text("Volume")
            }
        }
    }
}

/// Shuffle or repeat, lit in the player's color when on. A dot underneath
/// says "on" without relying on color alone.
private struct ModeButton: View {
    let symbol: String
    let isOn: Bool
    let accent: Color
    let help: String
    let label: String
    let value: String
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? accent : .white.opacity(isHovering && isEnabled ? 0.85 : 0.5))
                .frame(width: 26, height: 26)
                .overlay(alignment: .bottom) {
                    Circle()
                        .fill(accent)
                        .frame(width: 3, height: 3)
                        .scaleEffect(isOn ? 1 : 0.2)
                        .opacity(isOn ? 1 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 1), value: isOn)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(help)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// A progress bar you can grab: it follows the pointer 1:1 and seeks on release.
struct PlaybackScrubber: View {
    let playback: PlaybackState
    let onSeek: (TimeInterval) -> Void

    @State private var dragFraction: Double?
    @State private var isHovering = false

    var body: some View {
        let duration = max(playback.track.duration, 1)
        let active = isHovering || dragFraction != nil
        // The bar moves under a point per second, so a few frames a second look continuous.
        TimelineView(.animation(minimumInterval: 0.25, paused: !playback.isPlaying || dragFraction != nil)) { context in
            let fraction = dragFraction ?? min(1, max(0, playback.position(at: context.date) / duration))
            VStack(spacing: 3) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.16))
                        Capsule().fill(.white.opacity(active ? 1 : 0.85))
                            .frame(width: max(active ? 6 : 4, proxy.size.width * fraction))
                    }
                    .frame(height: active ? 6 : 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                dragFraction = min(1, max(0, value.location.x / proxy.size.width))
                            }
                            .onEnded { _ in
                                if let dragFraction { onSeek(dragFraction * duration) }
                                dragFraction = nil
                            }
                    )
                }
                .frame(height: 10)

                HStack {
                    Text(formatDuration(fraction * duration))
                    Spacer()
                    Text("-" + formatDuration(duration - fraction * duration))
                }
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.42))
            }
        }
        .onHover { isHovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 1), value: active)
    }
}

// MARK: Playlists

struct PlaylistSection: View {
    @Bindable var model: NotchViewModel
    let playlists: PlaylistsController
    let track: Track?
    let isPlaying: Bool
    let actions: NotchActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch playlists.phase {
            case .noSong:
                Placeholder(symbol: "music.note", text: "Play a song to see your library.")
            case .loading:
                SkeletonRows()
            case .needsSpotifyLogin:
                Placeholder(symbol: "person.crop.circle.badge.plus",
                            text: "Connect Spotify to add songs to your playlists.",
                            button: "Connect Spotify", action: actions.connectSpotify)
            case .permissionDenied(let source):
                Placeholder(symbol: "lock.fill",
                            text: "Allow MusicNotch to control \(source.displayName).",
                            button: "Open Privacy Settings", action: actions.openAutomationSettings)
            case .failed(let message):
                Placeholder(symbol: "exclamationmark.triangle", text: message,
                            button: "Try Again", action: actions.retryPlaylists)
            case .ready:
                // A playlist's songs push in from the right and back out the same way,
                // like a navigation stack, so the way back is where they came from.
                // The playlists to add to come in the same way, over either.
                ZStack(alignment: .top) {
                    if model.isSearching {
                        PlaylistList(
                            playlists: playlists,
                            track: track,
                            isPlaying: isPlaying,
                            query: $model.searchQuery,
                            closeSearch: closeSearch,
                            navigate: navigate
                        )
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    } else if let selection = playlists.selection {
                        SongsView(
                            playlists: playlists,
                            selection: selection,
                            current: track,
                            isPlaying: isPlaying,
                            accent: (track?.source ?? .spotify).accent,
                            navigate: navigate
                        )
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    } else {
                        LibraryView(playlists: playlists, track: track, isPlaying: isPlaying, navigate: navigate)
                            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                    }
                }
                .clipped()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func navigate(_ change: () -> Void) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 1), change)
    }

    private func closeSearch() {
        withAnimation(.spring(response: 0.3, dampingFraction: 1)) {
            model.isSearching = false
            model.searchQuery = ""
        }
    }
}

private struct ScrollEdges: Equatable {
    var top = false
    var bottom = false
}

/// The playlists to add the current song to, under a search box.
private struct PlaylistList: View {
    let playlists: PlaylistsController
    let track: Track?
    let isPlaying: Bool
    @Binding var query: String
    let closeSearch: () -> Void
    let navigate: (() -> Void) -> Void

    var body: some View {
        let shown = shownPlaylists
        VStack(spacing: 4) {
            PlaylistSearchField(query: $query, onSubmit: addToTopMatch, onClose: closeSearch)
            if shown.isEmpty {
                Text("No playlist matches “\(trimmedQuery)”")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                rows(shown)
            }
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    /// Every playlist, or those whose name contains the search, ignoring case and accents.
    private var shownPlaylists: [Playlist] {
        let editable = playlists.editablePlaylists
        guard !trimmedQuery.isEmpty else { return editable }
        return editable.filter { $0.name.localizedStandardContains(trimmedQuery) }
    }

    /// Return adds the song to the best match, unless it's already there.
    private func addToTopMatch() {
        guard !trimmedQuery.isEmpty, let track, let playlist = shownPlaylists.first,
              !playlists.containing.contains(playlist.id) else { return }
        playlists.toggle(playlist, for: track)
    }

    /// Leaves for the playlist's songs.
    private func show(_ playlist: Playlist, source: MusicSource) {
        navigate {
            playlists.select(playlist, source: source)
            closeSearch()
        }
    }

    private func rows(_ shown: [Playlist]) -> some View {
        EdgeFadingScroll {
            VStack(spacing: 2) {
                ForEach(shown) { playlist in
                    let source = track?.source ?? .spotify
                    let isPlayingFrom = playlists.playingPlaylistID == playlist.id
                    PlaylistRow(
                        playlist: playlist,
                        source: source,
                        isAdded: playlists.containing.contains(playlist.id),
                        isBusy: playlists.inFlight.contains(playlist.id),
                        isEnabled: track?.canAddToPlaylists == true,
                        canPlay: track != nil && playlists.canPlay(playlist, source: source),
                        isPlayingFrom: isPlayingFrom,
                        isPlaying: isPlaying,
                        toggle: { if let track { playlists.toggle(playlist, for: track) } },
                        open: { show(playlist, source: source) },
                        play: {
                            // Already playing from it: just show its songs, don't restart.
                            if isPlayingFrom {
                                show(playlist, source: source)
                            } else {
                                navigate {
                                    playlists.play(playlist, source: source)
                                    closeSearch()
                                }
                            }
                        }
                    )
                }
            }
        }
    }
}

/// The search box over the playlists. Return adds the song to the top match,
/// Esc closes it.
private struct PlaylistSearchField: View {
    @Binding var query: String
    let onSubmit: () -> Void
    let onClose: () -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
            if isSnapshot {
                // Still images can't contain AppKit views.
                Text(query.isEmpty ? "Search playlists" : query)
                    .foregroundStyle(.white.opacity(query.isEmpty ? 0.35 : 1))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField("Search playlists", text: $query, prompt: Text("Search playlists").foregroundStyle(.white.opacity(0.35)))
                    .textFieldStyle(.plain)
                    .foregroundStyle(.white)
                    .focused($isFocused)
                    .onSubmit(onSubmit)
                    .onExitCommand(perform: onClose)
            }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                        .contentShape(Circle())
                }
                .buttonStyle(PressableStyle())
                .help("Clear")
                .transition(.opacity)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.08)))
        .animation(.easeOut(duration: 0.12), value: query.isEmpty)
        .task {
            // The panel becomes key a moment after the field appears.
            try? await Task.sleep(for: .milliseconds(60))
            isFocused = true
        }
    }
}

/// What's in the user's library, like Spotify's own list: playlists, albums and
/// podcasts, narrowed by the chips on top. Click one to see its songs.
private struct LibraryView: View {
    let playlists: PlaylistsController
    let track: Track?
    let isPlaying: Bool
    let navigate: (() -> Void) -> Void

    var body: some View {
        let items = playlists.libraryItems
        let source = playlists.loadedSource ?? track?.source ?? .spotify
        VStack(spacing: 4) {
            FilterChips(filters: playlists.filters, selected: playlists.filter) { picked in
                withAnimation(.spring(response: 0.3, dampingFraction: 1)) {
                    playlists.filter = picked
                }
            }
            if items.isEmpty {
                Text(emptyText)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                EdgeFadingScroll {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            let isPlayingFrom = playlists.playingPlaylistID == item.id
                            LibraryRow(
                                item: item,
                                source: source,
                                canPlay: track != nil && playlists.canPlay(item, source: source),
                                isPlayingFrom: isPlayingFrom,
                                isPlaying: isPlaying,
                                open: { navigate { playlists.select(item, source: source) } },
                                play: {
                                    navigate {
                                        // Already playing from it: just show its songs, don't restart.
                                        if isPlayingFrom {
                                            playlists.select(item, source: source)
                                        } else {
                                            playlists.play(item, source: source)
                                        }
                                    }
                                }
                            )
                        }
                    }
                }
                // A new chip starts from the top.
                .id(playlists.filter)
            }
        }
    }

    private var emptyText: String {
        switch playlists.filter {
        case .playlists, .byYou, nil: "No playlists yet."
        case .albums: "No saved albums."
        case .podcasts: "No saved podcasts."
        case .downloaded: "Nothing downloaded."
        }
    }
}

/// Spotify-style chips. Click one to narrow the library, click it again to see everything.
private struct FilterChips: View {
    let filters: [LibraryFilter]
    let selected: LibraryFilter?
    let pick: (LibraryFilter?) -> Void

    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        Group {
            if isSnapshot {
                // An overlay doesn't widen the layout, like the scroll view.
                Color.clear.overlay(alignment: .leading) { chips }.clipped()
            } else {
                ScrollView(.horizontal) { chips }
                    .scrollIndicators(.never)
            }
        }
        .frame(height: 22)
        .mask {
            // Fades the right edge, where more chips may be waiting.
            LinearGradient(stops: [.init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }

    private var chips: some View {
        HStack(spacing: 5) {
            if selected != nil {
                Chip(title: nil, isSelected: false, help: "Show Everything") { pick(nil) }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            ForEach(filters, id: \.self) { filter in
                Chip(title: filter.title, isSelected: filter == selected,
                     help: filter == selected ? "Show Everything" : "Show Only \(filter.title)") {
                    pick(filter == selected ? nil : filter)
                }
            }
        }
        .padding(.horizontal, 1)
        .fixedSize()
    }
}

private struct Chip: View {
    /// Nil draws the round button that clears the filter.
    let title: String?
    let isSelected: Bool
    let help: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if let title {
                    Text(title)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9)
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .frame(width: 22)
                }
            }
            .frame(height: 22)
            .foregroundStyle(isSelected ? .black : .white.opacity(0.9))
            .background(Capsule().fill(isSelected ? .white : .white.opacity(isHovering ? 0.16 : 0.09)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .help(help)
        .accessibilityLabel(title ?? "Show Everything")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One thing in the library: cover, name, and what it is and who made it.
/// Click to see its songs; the play button starts it.
private struct LibraryRow: View {
    let item: Playlist
    let source: MusicSource
    let canPlay: Bool
    let isPlayingFrom: Bool
    let isPlaying: Bool
    let open: () -> Void
    let play: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 9) {
                PlaylistCover(playlist: item, source: source)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isPlayingFrom ? source.accent : .white.opacity(0.92))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if canPlay { Color.clear.frame(width: 22, height: 1) }
            }
            .padding(.horizontal, 6)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle(isHighlighted: isHovering))
        .overlay(alignment: .trailing) {
            if canPlay {
                PlayPlaylistButton(
                    name: item.name,
                    accent: source.accent,
                    isRevealed: isHovering,
                    isPlayingFrom: isPlayingFrom,
                    isPlaying: isPlaying,
                    action: play
                )
                .frame(width: 22)
                .padding(.trailing, 6)
            }
        }
        .onHover { isHovering = $0 }
        .help("Show songs in \(item.name)")
        .accessibilityLabel("\(item.name), \(subtitle)")
        .accessibilityHint("Shows its songs")
    }

    /// "Playlist • ghali", "Album • Playboi Carti", like Spotify.
    private var subtitle: String {
        let kind = switch item.kind {
        case .album: "Album"
        case .show: "Podcast"
        case .library, .downloaded: "Songs"
        case .favorites, .regular: "Playlist"
        }
        guard let creator = item.creator, !creator.isEmpty else { return kind }
        return "\(kind) • \(creator)"
    }
}

/// A playlist's, album's or podcast's songs, with the one playing highlighted.
/// Click a song to play it and keep going through the rest.
private struct SongsView: View {
    let playlists: PlaylistsController
    let selection: Playlist
    let current: Track?
    let isPlaying: Bool
    let accent: Color
    let navigate: (() -> Void) -> Void

    var body: some View {
        let songs = playlists.songs
        let currentPosition = songs.first { $0.matches(current) }?.position
        let canQueue = playlists.canQueue

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 2) {
                IconButton(symbol: "chevron.left", size: 10, help: "Back to Library") {
                    navigate { playlists.closeSongs() }
                }
                .foregroundStyle(.white.opacity(0.7))
                Text(selection.name)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if !songs.isEmpty {
                    Text(countText(songs.count))
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                        .padding(.trailing, 6)
                }
            }
            .frame(height: 24)
            .padding(.leading, -6)

            switch playlists.songsPhase {
            case .loading:
                SkeletonRows()
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipped()
            case .failed(let message):
                Placeholder(symbol: "exclamationmark.triangle", text: message, button: "Try Again") {
                    playlists.retrySongs()
                }
            case .ready where songs.isEmpty:
                Placeholder(symbol: selection.symbol(for: playlists.loadedSource), text: emptyText)
            case .ready:
                ScrollViewReader { proxy in
                    EdgeFadingScroll {
                        LazyVStack(spacing: 0) {
                            ForEach(songs) { song in
                                SongRow(
                                    song: song,
                                    showsNumber: selection.kind == .regular || selection.kind == .album,
                                    isCurrent: song.position == currentPosition,
                                    isPlaying: isPlaying,
                                    accent: accent,
                                    queue: canQueue ? { playlists.queue(song) } : nil
                                ) {
                                    playlists.play(song)
                                }
                                .id(song.position)
                            }
                        }
                    }
                    .onAppear {
                        if let currentPosition { proxy.scrollTo(currentPosition, anchor: .center) }
                    }
                    .onChange(of: currentPosition) { _, position in
                        guard let position else { return }
                        withAnimation(.spring(response: 0.4, dampingFraction: 1)) {
                            proxy.scrollTo(position, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func countText(_ count: Int) -> String {
        let noun = selection.kind == .show ? "episode" : "song"
        return count == 1 ? "1 \(noun)" : "\(count.formatted()) \(noun)s"
    }

    private var emptyText: String {
        switch selection.kind {
        case .library: "Your library is empty."
        case .downloaded: "No downloaded songs."
        case .favorites: "No \(selection.name.lowercased()) yet."
        case .regular: "This playlist is empty."
        case .album: "This album is empty."
        case .show: "No episodes."
        }
    }
}

private extension Playlist {
    func symbol(for source: MusicSource?) -> String {
        switch kind {
        case .library: "music.note"
        case .downloaded: "arrow.down.circle"
        case .favorites: source == .spotify ? "heart" : "star"
        case .regular: "music.note.list"
        case .album: "opticaldisc"
        case .show: "mic"
        }
    }
}

private struct SongRow: View {
    let song: PlaylistTrack
    /// Playlists number their songs; a whole library has too many for that.
    let showsNumber: Bool
    let isCurrent: Bool
    let isPlaying: Bool
    let accent: Color
    /// Adds the song to the player's queue. Nil when the player can't queue.
    var queue: (() -> Void)?
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Room kept free beside the length for the queue button.
    private static let queueButtonWidth: CGFloat = 24

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                            .symbolEffect(.variableColor.iterative, isActive: isPlaying && !reduceMotion)
                    } else if isHovering {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                    } else if showsNumber {
                        Text("\(song.position + 1)")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
                .frame(width: 22)

                VStack(alignment: .leading, spacing: 0) {
                    Text(song.title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isCurrent ? accent : .white.opacity(0.92))
                        .lineLimit(1)
                    if !song.artist.isEmpty {
                        Text(song.artist)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Text(formatDuration(song.duration))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.4))
                if queue != nil {
                    Color.clear.frame(width: Self.queueButtonWidth)
                }
            }
            .padding(.horizontal, 6)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle(isHighlighted: isHovering))
        .overlay(alignment: .trailing) {
            if let queue {
                IconButton(symbol: "text.line.last.and.arrowtriangle.forward", size: 10, help: "Add \(song.title) to Queue", action: queue)
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: Self.queueButtonWidth)
                    .padding(.trailing, 2)
                    .opacity(isHovering ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: isHovering)
            }
        }
        .onHover { isHovering = $0 }
        .help("Play \(song.title)")
        .accessibilityLabel("Play \(song.title)\(song.artist.isEmpty ? "" : " by \(song.artist)")")
        .accessibilityValue(isCurrent ? "Now playing" : "")
    }
}

/// A vertical scroll view that fades only the edge with more content past it,
/// instead of drawing a hard divider.
private struct EdgeFadingScroll<Content: View>: View {
    @ViewBuilder let content: Content

    @State private var edges = ScrollEdges()
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if isSnapshot {
            content
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                .clipped()
                .mask(Self.fadeMask(ScrollEdges(top: false, bottom: true)))
        } else {
            ScrollView(.vertical) { content }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: ScrollEdges.self) { geometry in
                    ScrollEdges(
                        top: geometry.contentOffset.y > 1,
                        bottom: geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 1
                    )
                } action: { _, new in
                    edges = new
                }
                .mask(Self.fadeMask(edges))
                .animation(.easeOut(duration: 0.15), value: edges)
        }
    }

    private static func fadeMask(_ edges: ScrollEdges) -> some View {
        LinearGradient(stops: [
            .init(color: edges.top ? .clear : .black, location: 0),
            .init(color: .black, location: 0.16),
            .init(color: .black, location: 0.82),
            .init(color: edges.bottom ? .clear : .black, location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded(.down)))
    return String(format: "%d:%02d", total / 60, total % 60)
}

/// One playlist: click the row to add or remove the song; click the name to see
/// its songs; the play button beside the (+) starts the playlist.
private struct PlaylistRow: View {
    let playlist: Playlist
    let source: MusicSource
    let isAdded: Bool
    let isBusy: Bool
    let isEnabled: Bool
    let canPlay: Bool
    let isPlayingFrom: Bool
    let isPlaying: Bool
    let toggle: () -> Void
    let open: () -> Void
    let play: () -> Void

    @State private var isHovering = false
    @State private var isHoveringName = false

    /// Room kept free in the row for the play button, which sits on top of it.
    private static let playSlot: CGFloat = 22
    private static let rowPadding: CGFloat = 7
    private static let spacing: CGFloat = 9
    private static let statusWidth: CGFloat = 18
    private static let coverSize: CGFloat = 24

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Self.spacing) {
                PlaylistCover(playlist: playlist, source: source)
                    .frame(width: Self.coverSize, height: Self.coverSize)
                name
                Spacer(minLength: 6)
                if canPlay { Color.clear.frame(width: Self.playSlot, height: 1) }
                status.frame(width: Self.statusWidth, height: 18)
            }
            .padding(.horizontal, Self.rowPadding)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButtonStyle(isHighlighted: isHovering && (isEnabled || canPlay)))
        .disabled(!isEnabled)
        // The name opens the playlist instead of adding to it. It lays out like the
        // row so it lands exactly on the name, and stays clickable when adding isn't possible.
        .overlay {
            if canPlay {
                HStack(spacing: Self.spacing) {
                    Color.clear.frame(width: Self.coverSize, height: 1)
                    Button(action: open) {
                        name
                            .opacity(0)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isHoveringName = $0 }
                    .pointerStyle(.link)
                    .help("Show songs in \(playlist.name)")
                    .accessibilityLabel("Show songs in \(playlist.name)")
                    Spacer(minLength: 6)
                    Color.clear.frame(width: Self.playSlot + Self.spacing + Self.statusWidth, height: 1)
                }
                .padding(.horizontal, Self.rowPadding)
            }
        }
        // A separate button above the row, so it isn't swallowed by the row's own click.
        .overlay(alignment: .trailing) {
            if canPlay {
                PlayPlaylistButton(
                    name: playlist.name,
                    accent: source.accent,
                    isRevealed: isHovering,
                    isPlayingFrom: isPlayingFrom,
                    isPlaying: isPlaying,
                    action: play
                )
                .frame(width: Self.playSlot)
                .padding(.trailing, Self.rowPadding + Self.statusWidth + Self.spacing)
            }
        }
        .onHover { isHovering = $0 }
        .help(isAdded ? "Remove from \(playlist.name)" : "Add to \(playlist.name)")
        .accessibilityLabel(isAdded ? "Remove from \(playlist.name)" : "Add to \(playlist.name)")
        .accessibilityValue(isAdded ? "Added" : "")
    }

    private var name: some View {
        Text(playlist.name)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(isEnabled || canPlay ? 0.92 : 0.4))
            .underline(isHoveringName, color: .white.opacity(0.5))
            .lineLimit(1)
    }

    private var status: some View {
        ZStack {
            if isBusy {
                Spinner()
                    .transition(.opacity)
            } else if isAdded {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(source.accent)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            } else if isHovering && isEnabled {
                Image(systemName: "plus.circle")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.55))
                    .transition(.opacity)
            }
        }
        // The checkmark is a completion moment, so it earns a little bounce.
        .animation(.spring(response: 0.32, dampingFraction: 0.6), value: isAdded)
        .animation(.easeOut(duration: 0.12), value: isBusy)
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }
}

/// The row lights up on hover and brightens the instant it's pressed.
private struct RowButtonStyle: ButtonStyle {
    let isHighlighted: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.white.opacity(configuration.isPressed ? 0.15 : (isHighlighted ? 0.09 : 0)))
            )
            .animation(.easeOut(duration: 0.12), value: isHighlighted)
    }
}

/// Play, shown on hover. On the playlist that's playing it stays visible as a
/// waveform moving with the music.
private struct PlayPlaylistButton: View {
    let name: String
    let accent: Color
    let isRevealed: Bool
    let isPlayingFrom: Bool
    let isPlaying: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let visible = isRevealed || isPlayingFrom
        Button(action: action) {
            ZStack {
                if isPlayingFrom {
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                        .symbolEffect(.variableColor.iterative, isActive: isPlaying && !reduceMotion)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(isHovering ? 1 : 0.7))
                        .transition(.opacity)
                }
            }
            .frame(width: 22, height: 22)
            .background(Circle().fill(.white.opacity(isHovering ? 0.14 : 0)))
            .contentShape(Circle())
        }
        .buttonStyle(PressableStyle(scale: 0.85))
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: visible)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isPlayingFrom)
        .help(isPlayingFrom ? "Show Songs in \(name)" : "Play \(name)")
        .accessibilityLabel(isPlayingFrom ? "Show songs in \(name)" : "Play \(name)")
    }
}

private struct PlaylistCover: View {
    let playlist: Playlist
    let source: MusicSource

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Group {
            if playlist.kind == .favorites {
                ZStack {
                    source.favoritesGradient
                    Image(systemName: source == .spotify ? "heart.fill" : "star.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                }
            } else {
                RemoteImage(url: playlist.imageURL) {
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: playlist.symbol(for: source))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
            }
        }
        .clipShape(shape)
    }
}

private struct Placeholder: View {
    let symbol: String
    let text: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white.opacity(0.4))
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let button {
                Button(button, action: action)
                    .buttonStyle(CapsuleButtonStyle())
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SkeletonRows: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 9) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).frame(width: 24, height: 24)
                    RoundedRectangle(cornerRadius: 3, style: .continuous).frame(width: CGFloat([110, 80, 130, 95][index]), height: 9)
                    Spacer()
                }
                .padding(.horizontal, 7)
                .frame(height: 30)
            }
        }
        .foregroundStyle(.white.opacity(0.07))
        .phaseAnimator(reduceMotion ? [1.0] : [1.0, 0.45]) { content, opacity in
            content.opacity(opacity)
        } animation: { _ in
            .easeInOut(duration: 0.9)
        }
    }
}
