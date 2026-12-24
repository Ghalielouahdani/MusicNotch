import AppKit
import Observation

/// The library of whichever app is playing (playlists, albums, podcasts), the
/// songs of the one opened, and which playlists hold the current song.
@MainActor
@Observable
final class PlaylistsController {
    enum Phase: Equatable {
        case noSong
        case loading
        case ready
        case needsSpotifyLogin
        case permissionDenied(MusicSource)
        case failed(String)
    }

    enum SongsPhase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    struct Notice: Equatable {
        enum Kind { case added, removed, playing, info, error }
        var kind: Kind
        var text: String
        var id = UUID()
    }

    private(set) var phase: Phase = .noSong
    /// Every playlist in the library, the favorites first.
    private(set) var playlists: [Playlist] = []
    /// Saved albums and podcasts.
    private(set) var albumsAndShows: [Playlist] = []
    /// The chip picked over the library. Nil shows everything.
    var filter: LibraryFilter?
    private(set) var containing: Set<Playlist.ID> = []
    private(set) var inFlight: Set<Playlist.ID> = []
    private(set) var notice: Notice?
    /// The playlist the user started from the notch, while the song still belongs to it.
    private(set) var playingPlaylistID: Playlist.ID?
    /// The playlist, album or podcast whose songs are on screen instead of the library.
    private(set) var selection: Playlist?
    private(set) var songs: [PlaylistTrack] = []
    private(set) var songsPhase: SongsPhase = .loading
    /// The app the playlists and collections belong to.
    private(set) var loadedSource: MusicSource?

    let spotifyAuth: SpotifyAuth
    private let spotify: SpotifyLibrary
    private let music: AppleMusicLibrary

    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var checkedTrackID: String?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var selectionSource: MusicSource?
    @ObservationIgnored private var songsTask: Task<Void, Never>?
    @ObservationIgnored private var albumsTask: Task<Void, Never>?
    @ObservationIgnored private var showedReconnectHint = false

    init(spotifyAuth: SpotifyAuth) {
        self.spotifyAuth = spotifyAuth
        spotify = SpotifyLibrary(auth: spotifyAuth)
        music = AppleMusicLibrary()
    }

    /// Call when the notch opens or the song changes while it's open.
    func refresh(for track: Track?, force: Bool = false) {
        guard let track else {
            loadTask?.cancel()
            phase = .noSong
            return
        }
        if track.source == .spotify, spotifyAuth.status != .connected {
            loadTask?.cancel()
            phase = .needsSpotifyLogin
            playlists = []
            albumsAndShows = []
            loadedSource = nil
            clearSelection()
            return
        }

        let sourceChanged = loadedSource != track.source
        let stale = loadedAt.map { Date().timeIntervalSince($0) > 60 } ?? true
        let needsList = force || sourceChanged || stale || playlists.isEmpty
        let needsCheck = needsList || checkedTrackID != track.id
        guard needsCheck else { return }

        if sourceChanged {
            playlists = []
            albumsAndShows = []
            filter = nil
            containing = []
            playingPlaylistID = nil
            clearSelection()
        }
        if checkedTrackID != track.id { containing = [] }

        loadTask?.cancel()
        loadTask = Task { [weak self] in
            await self?.load(track: track, reloadList: needsList)
        }
    }

    func toggle(_ playlist: Playlist, for track: Track) {
        guard !inFlight.contains(playlist.id), track.canAddToPlaylists else { return }
        let provider = provider(for: track.source)
        let removing = containing.contains(playlist.id)
        inFlight.insert(playlist.id)

        Task {
            defer { inFlight.remove(playlist.id) }
            do {
                let updated = removing
                    ? try await provider.remove(track, from: playlist)
                    : try await provider.add(track, to: playlist)
                if let index = playlists.firstIndex(where: { $0.id == updated.id }) {
                    playlists[index] = updated
                }
                if shows(updated, source: track.source) { reloadSelection() }
                if removing {
                    containing.remove(playlist.id)
                    show(Notice(kind: .removed, text: "Removed from \(playlist.name)"))
                } else {
                    containing.insert(playlist.id)
                    // Confirm on the same frame the checkmark lands.
                    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                    show(Notice(kind: .added, text: "Added to \(playlist.name)"))
                }
            } catch {
                Log.playlists.error("\(removing ? "remove" : "add", privacy: .public) failed: \(String(describing: error), privacy: .public)")
                handle(error, source: track.source)
                show(Notice(kind: .error, text: Self.message(for: error)))
            }
        }
    }

    func canPlay(_ playlist: Playlist, source: MusicSource) -> Bool {
        provider(for: source).canPlay(playlist)
    }

    func play(_ playlist: Playlist, source: MusicSource) {
        let provider = provider(for: source)
        let previous = playingPlaylistID
        playingPlaylistID = playlist.id
        // Show the songs right away; playback catches up a moment later.
        select(playlist, source: source)
        Task {
            do {
                try await provider.play(playlist)
                if !showReconnectHintIfNeeded(source: source) {
                    show(Notice(kind: .playing, text: "Playing \(playlist.name)"))
                }
            } catch {
                Log.playlists.error("play failed: \(String(describing: error), privacy: .public)")
                if playingPlaylistID == playlist.id { playingPlaylistID = previous }
                handle(error, source: source)
                show(Notice(kind: .error, text: Self.message(for: error)))
            }
        }
    }

    /// The playlists the current song can be added to.
    var editablePlaylists: [Playlist] {
        playlists.filter(\.isEditable)
    }

    /// The chips the playing app supports.
    var filters: [LibraryFilter] {
        loadedSource.map { provider(for: $0).filters } ?? []
    }

    /// The library as listed, narrowed to the picked chip.
    var libraryItems: [Playlist] {
        let collections = loadedSource.map { provider(for: $0).collections } ?? []
        // Favorites stay pinned on top, like in Spotify.
        let favorites = playlists.filter { $0.kind == .favorites }
        let all = favorites + collections + playlists.filter { $0.kind != .favorites } + albumsAndShows
        guard let filter else { return all }
        return all.filter(filter.includes)
    }

    /// Puts a playlist's, album's or podcast's songs on screen, loading them page by page.
    func select(_ playlist: Playlist, source: MusicSource) {
        if selection?.id == playlist.id, selectionSource == source, songsPhase != .loading, !songs.isEmpty { return }
        selection = playlist
        selectionSource = source
        songs = []
        songsPhase = .loading
        loadSongs(of: playlist, source: source, quietly: false)
    }

    /// Back to the library.
    func closeSongs() {
        clearSelection()
    }

    func retrySongs() {
        guard let playlist = selection, let source = selectionSource else { return }
        songs = []
        songsPhase = .loading
        loadSongs(of: playlist, source: source, quietly: false)
    }

    /// Fetches the shown songs again, keeping the old ones up until the new ones arrive.
    private func reloadSelection() {
        guard let playlist = selection, let source = selectionSource, songsPhase == .ready else { return }
        loadSongs(of: playlist, source: source, quietly: true)
    }

    private func loadSongs(of playlist: Playlist, source: MusicSource, quietly: Bool) {
        let provider = provider(for: source)
        songsTask?.cancel()
        songsTask = Task {
            do {
                let all = try await provider.tracks(in: playlist) { partial in
                    // A quiet reload doesn't shrink the list while pages come in.
                    guard !quietly, !Task.isCancelled, !partial.isEmpty else { return }
                    songs = partial
                    songsPhase = .ready
                }
                guard !Task.isCancelled else { return }
                songs = all
                songsPhase = .ready
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                Log.playlists.error("songs failed: \(String(describing: error), privacy: .public)")
                handle(error, source: source)
                // A failed quiet reload keeps showing what was there.
                if !quietly { songsPhase = .failed(Self.message(for: error)) }
            }
        }
    }

    private func clearSelection() {
        songsTask?.cancel()
        selection = nil
        selectionSource = nil
        songs = []
    }

    /// Whether an edit to `playlist` changes the songs on screen.
    private func shows(_ playlist: Playlist, source: MusicSource) -> Bool {
        selection?.id == playlist.id && selectionSource == source
    }

    /// Plays one song and keeps going through the songs on screen.
    func play(_ song: PlaylistTrack) {
        guard let playlist = selection, let source = selectionSource else { return }
        let provider = provider(for: source)
        playingPlaylistID = playlist.id
        Task {
            do {
                try await provider.play(song, in: playlist)
                showReconnectHintIfNeeded(source: source)
            } catch {
                Log.playlists.error("play song failed: \(String(describing: error), privacy: .public)")
                handle(error, source: source)
                show(Notice(kind: .error, text: Self.message(for: error)))
            }
        }
    }

    /// Whether the songs on screen can be queued.
    var canQueue: Bool {
        guard let selectionSource else { return false }
        return provider(for: selectionSource).canQueue
    }

    /// Adds one song on screen to the end of the player's queue.
    func queue(_ song: PlaylistTrack) {
        guard let source = selectionSource else { return }
        let provider = provider(for: source)
        Task {
            do {
                try await provider.addToQueue(song)
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
                show(Notice(kind: .added, text: "Added to Queue"))
            } catch {
                Log.playlists.error("queue failed: \(String(describing: error), privacy: .public)")
                handle(error, source: source)
                show(Notice(kind: .error, text: Self.message(for: error)))
            }
        }
    }

    /// Once per launch, points out that an older Spotify login brings Spotify forward on play.
    @discardableResult
    private func showReconnectHintIfNeeded(source: MusicSource) -> Bool {
        guard source == .spotify, !spotifyAuth.canControlPlayback, !showedReconnectHint else { return false }
        showedReconnectHint = true
        show(Notice(kind: .info, text: "Reconnect Spotify in Settings"))
        return true
    }

    func disconnectSpotify() {
        spotifyAuth.disconnect()
        spotify.forgetAccount()
        if loadedSource == .spotify {
            loadTask?.cancel()
            albumsTask?.cancel()
            clearSelection()
            playingPlaylistID = nil
            playlists = []
            albumsAndShows = []
            containing = []
            loadedSource = nil
            checkedTrackID = nil
        }
    }

    // MARK: Private

    private func provider(for source: MusicSource) -> any PlaylistProvider {
        switch source {
        case .spotify: spotify
        case .appleMusic: music
        }
    }

    private func load(track: Track, reloadList: Bool) async {
        let provider = provider(for: track.source)
        do {
            if reloadList {
                if playlists.isEmpty { phase = .loading }
                let fresh = try await provider.playlists()
                guard !Task.isCancelled else { return }
                playlists = fresh
                loadedSource = track.source
                loadedAt = Date()
                loadAlbumsAndShows(source: track.source)
            }
            phase = .ready
            guard track.canAddToPlaylists else { return }

            let found = try await provider.playlistsContaining(track, among: editablePlaylists) { [weak self] partial in
                guard !Task.isCancelled else { return }
                self?.containing = partial
            }
            guard !Task.isCancelled else { return }
            containing = found
            checkedTrackID = track.id
            // Playback moved on to a song outside the playlist we started. Only
            // editable playlists are checked, so others keep their mark.
            if let playing = playingPlaylistID, editablePlaylists.contains(where: { $0.id == playing }),
               !found.contains(playing) {
                playingPlaylistID = nil
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            Log.playlists.error("load \(track.source.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            handle(error, source: track.source)
            // Keep showing a stale list rather than replacing it with an error.
            if playlists.isEmpty, phase == .loading || phase == .ready {
                phase = .failed(Self.message(for: error))
            }
        }
    }

    /// Albums and podcasts come after the playlists and never block them.
    private func loadAlbumsAndShows(source: MusicSource) {
        let provider = provider(for: source)
        albumsTask?.cancel()
        albumsTask = Task {
            do {
                let fresh = try await provider.albumsAndShows()
                guard !Task.isCancelled, loadedSource == source else { return }
                albumsAndShows = fresh
            } catch {
                Log.playlists.error("albums and shows: \(String(describing: error), privacy: .public)")
            }
        }
    }

    private func handle(_ error: Error, source: MusicSource) {
        if let error = error as? ScriptError, error.isPermissionDenied {
            phase = .permissionDenied(source)
        } else if case SpotifyError.notConnected = error {
            phase = .needsSpotifyLogin
        }
    }

    private func show(_ notice: Notice) {
        self.notice = notice
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self.notice = nil
        }
    }

    private static func message(for error: Error) -> String {
        if let error = error as? ScriptError {
            if error.isPermissionDenied { return "MusicNotch isn't allowed to control Music." }
            if error.number == 9001 { return error.message }
            if error.number == -1728 || error.number == -10000 {
                return "Music can't add this song. Add it to your library first."
            }
            return error.message
        }
        if case SpotifyError.http(403, _) = error {
            return "Spotify won't let you edit this playlist."
        }
        return error.localizedDescription
    }

    // MARK: Previews

    func showSongsPreview(of playlist: Playlist, songs: [PlaylistTrack], source: MusicSource) {
        selection = playlist
        selectionSource = source
        self.songs = songs
        songsPhase = .ready
    }

    func showPreview(
        playlists: [Playlist],
        containing: Set<Playlist.ID>,
        inFlight: Set<Playlist.ID> = [],
        notice: Notice? = nil,
        playingPlaylistID: Playlist.ID? = nil,
        albumsAndShows: [Playlist] = [],
        filter: LibraryFilter? = nil,
        source: MusicSource = .spotify
    ) {
        phase = .ready
        loadedSource = source
        self.albumsAndShows = albumsAndShows
        self.filter = filter
        self.playingPlaylistID = playingPlaylistID
        self.playlists = playlists
        self.containing = containing
        self.inFlight = inFlight
        self.notice = notice
    }
}
