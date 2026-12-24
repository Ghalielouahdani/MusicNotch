import Foundation

/// Spotify playlists through the Web API.
///
/// Spotify has no "is this song in that playlist" endpoint, so each playlist's
/// track URIs are cached on disk and only re-fetched when its snapshot ID changes.
@MainActor
final class SpotifyLibrary: PlaylistProvider {
    static let likedSongsID = "spotify:liked-songs"

    /// Liked Songs heads the playlists instead.
    let collections: [Playlist] = []
    /// Spotify's Web API doesn't say what's downloaded, so there's no Downloaded chip.
    let filters: [LibraryFilter] = [.playlists, .byYou, .albums, .podcasts]

    let auth: SpotifyAuth
    private let api: SpotifyAPI
    private var userID: String?
    private var userName: String?
    private var index: [Playlist.ID: CachedPlaylist]

    private struct CachedPlaylist: Codable {
        var snapshotID: String
        var uris: Set<String>
    }

    init(auth: SpotifyAuth) {
        self.auth = auth
        api = SpotifyAPI(auth: auth)
        index = Self.loadIndex()
    }

    func playlists() async throws -> [Playlist] {
        let me = try await currentUserID()
        var result = [Playlist(id: Self.likedSongsID, name: MusicSource.spotify.favoritesName, kind: .favorites, creator: userName)]
        var next: URL? = api.url("me/playlists", query: [URLQueryItem(name: "limit", value: "50")])
        var pages = 0
        while let url = next, pages < 20 {
            let page = try await api.get(url, as: SpotifyPage<SpotifyPlaylist?>.self)
            for case let playlist? in page.items {
                let isOwned = playlist.owner?.id == me
                result.append(Playlist(
                    id: playlist.id, name: playlist.name, kind: .regular,
                    imageURL: Self.smallest(playlist.images), snapshotID: playlist.snapshot_id,
                    creator: playlist.owner?.display_name ?? playlist.owner?.id,
                    isOwned: isOwned,
                    isEditable: isOwned || playlist.collaborative == true
                ))
            }
            next = page.next.flatMap(URL.init(string:))
            pages += 1
        }
        return result
    }

    /// Saved albums, then saved podcasts. Either can fail alone, for example a
    /// login without the scope for it, without hiding the other.
    func albumsAndShows() async throws -> [Playlist] {
        let limit = URLQueryItem(name: "limit", value: "50")
        var albums: [Playlist] = []
        do {
            try await collectPages(from: api.url("me/albums", query: [limit]), as: SpotifySavedAlbum.self, maxPages: 20) { saved in
                let album = saved.album
                albums.append(Playlist(
                    id: album.id, name: album.name, kind: .album, imageURL: Self.smallest(album.images),
                    creator: (album.artists ?? []).map(\.name).joined(separator: ", "),
                    isOwned: false, isEditable: false
                ))
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.spotify.error("albums failed: \(String(describing: error), privacy: .public)")
        }
        var shows: [Playlist] = []
        do {
            try await collectPages(from: api.url("me/shows", query: [limit]), as: SpotifySavedShow.self, maxPages: 10) { saved in
                let show = saved.show
                shows.append(Playlist(
                    id: show.id, name: show.name, kind: .show, imageURL: Self.smallest(show.images),
                    creator: show.publisher, isOwned: false, isEditable: false
                ))
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Log.spotify.error("shows failed: \(String(describing: error), privacy: .public)")
        }
        return albums + shows
    }

    func playlistsContaining(
        _ track: Track,
        among playlists: [Playlist],
        progress: (Set<Playlist.ID>) -> Void
    ) async throws -> Set<Playlist.ID> {
        var found: Set<Playlist.ID> = []
        if try await isLiked(track) {
            found.insert(Self.likedSongsID)
            progress(found)
        }
        for playlist in playlists where playlist.kind == .regular && playlist.isEditable {
            try Task.checkCancellation()
            if try await uris(in: playlist).contains(track.id) {
                found.insert(playlist.id)
                progress(found)
            }
        }
        return found
    }

    func add(_ track: Track, to playlist: Playlist) async throws -> Playlist {
        if playlist.kind == .favorites {
            try await api.send("PUT", api.url("me/library", query: [URLQueryItem(name: "uris", value: track.id)]))
            return playlist
        }
        let data = try await api.send("POST", api.url("playlists/\(playlist.id)/items"), body: ["uris": [track.id]])
        return recordChange(in: playlist, response: data) { $0.insert(track.id) }
    }

    func remove(_ track: Track, from playlist: Playlist) async throws -> Playlist {
        if playlist.kind == .favorites {
            try await api.send("DELETE", api.url("me/library", query: [URLQueryItem(name: "uris", value: track.id)]))
            return playlist
        }
        let body = RemoveItems(items: [.init(uri: track.id)], snapshot_id: nil)
        let data = try await api.send("DELETE", api.url("playlists/\(playlist.id)/items"), body: body)
        return recordChange(in: playlist, response: data) { $0.remove(track.id) }
    }

    func canPlay(_ playlist: Playlist) -> Bool { true }

    func play(_ playlist: Playlist) async throws {
        let context = try await contextURI(for: playlist)
        try await startPlayback(context: context, offset: nil, fallback: try PlayerScripts.spotifyPlay(context))
    }

    func play(_ track: PlaylistTrack, in playlist: Playlist) async throws {
        let context = try await contextURI(for: playlist)
        // Position is exact even when a song appears twice in the playlist.
        let offset = playlist.kind == .regular || playlist.kind == .album
            ? SpotifyPlayRequest.Offset(position: track.position)
            : SpotifyPlayRequest.Offset(uri: track.trackID)
        try await startPlayback(
            context: context,
            offset: offset,
            fallback: try PlayerScripts.spotifyPlay(track.trackID, inContext: context)
        )
    }

    var canQueue: Bool { auth.canControlPlayback }

    func addToQueue(_ track: PlaylistTrack) async throws {
        let uri = URLQueryItem(name: "uri", value: track.trackID)
        do {
            try await api.send("POST", api.url("me/player/queue", query: [uri]))
        } catch SpotifyError.http(404, _) {
            // No active device: aim at this Mac's Spotify app instead.
            guard let device = try await localDeviceID() else { throw SpotifyError.http(404, "Spotify isn't open on this Mac.") }
            try await api.send("POST", api.url("me/player/queue", query: [uri, URLQueryItem(name: "device_id", value: device)]))
        }
    }

    func tracks(in playlist: Playlist, progress: ([PlaylistTrack]) -> Void) async throws -> [PlaylistTrack] {
        var tracks: [PlaylistTrack] = []
        let limit = URLQueryItem(name: "limit", value: "50")
        switch playlist.kind {
        case .favorites, .library:
            try await collectTracks(from: api.url("me/tracks", query: [limit]), into: &tracks, progress: progress)
            return tracks
        case .album:
            let url = api.url("albums/\(playlist.id)/tracks", query: [limit])
            try await collectPages(from: url, as: SpotifyPlaylistEntry.Ref.self, maxPages: 10) { track in
                Self.append(track, to: &tracks)
            }
            return tracks
        case .show:
            // Newest first, like Spotify; a few pages is plenty.
            let url = api.url("shows/\(playlist.id)/episodes", query: [limit])
            try await collectPages(from: url, as: SpotifyEpisode.self, maxPages: 4) { episode in
                guard let uri = episode.uri, let name = episode.name else { return }
                tracks.append(PlaylistTrack(
                    position: tracks.count, trackID: uri, title: name,
                    artist: episode.release_date ?? "",
                    duration: TimeInterval(episode.duration_ms ?? 0) / 1000
                ))
            }
            return tracks
        case .downloaded:
            return []
        case .regular:
            break
        }
        let fields = "next,items(item(uri,name,duration_ms,artists(name)),track(uri,name,duration_ms,artists(name)))"
        do {
            let url = api.url("playlists/\(playlist.id)/items", query: [limit, URLQueryItem(name: "fields", value: fields)])
            try await collectTracks(from: url, into: &tracks, progress: progress)
        } catch SpotifyError.http(400, _) {
            // In case the `fields` filter rejects the new key, fetch whole pages instead.
            tracks.removeAll()
            try await collectTracks(from: api.url("playlists/\(playlist.id)/items", query: [limit]), into: &tracks, progress: progress)
        }
        return tracks
    }

    func forgetAccount() {
        userID = nil
        index = [:]
        try? FileManager.default.removeItem(at: Self.indexURL)
    }

    // MARK: Private

    private struct RemoveItems: Encodable {
        struct Item: Encodable { let uri: String }
        let items: [Item]
        let snapshot_id: String?
    }

    private func currentUserID() async throws -> String {
        if let userID { return userID }
        let user = try await api.get(api.url("me"), as: SpotifyUser.self)
        userID = user.id
        userName = user.display_name ?? user.id
        return user.id
    }

    /// Starts playback through Spotify Connect (`PUT /me/player/play`), which plays
    /// without touching the Spotify window. Falls back to Spotify's own play command,
    /// which brings Spotify forward, so it's sent back again right after.
    private func startPlayback(context: String, offset: SpotifyPlayRequest.Offset?, fallback script: String) async throws {
        if auth.canControlPlayback {
            do {
                try await playThroughConnect(SpotifyPlayRequest(context_uri: context, offset: offset))
                return
            } catch {
                // For example Liked Songs, which the API doesn't list as a playable context.
                Log.spotify.error("Connect playback failed, using Spotify's play command: \(String(describing: error), privacy: .public)")
            }
        }
        try await StayInBackground.run(bundleID: MusicSource.spotify.bundleID) {
            try await AppleScriptRunner.shared.run(script, cache: false)
        }
    }

    private func playThroughConnect(_ request: SpotifyPlayRequest) async throws {
        do {
            try await api.send("PUT", api.url("me/player/play"), body: request)
        } catch SpotifyError.http(404, _) {
            // No active device: aim at this Mac's Spotify app instead.
            guard let device = try await localDeviceID() else { throw SpotifyError.http(404, "Spotify isn't open on this Mac.") }
            try await api.send("PUT", api.url("me/player/play", query: [URLQueryItem(name: "device_id", value: device)]), body: request)
        }
    }

    private func localDeviceID() async throws -> String? {
        let devices = try await api.get(api.url("me/player/devices"), as: SpotifyDevices.self).devices
            .filter { !$0.is_restricted && $0.id != nil }
        let device = devices.first { $0.is_active } ?? devices.first { $0.type.lowercased() == "computer" }
        return device?.id
    }

    /// What Spotify plays through: the playlist, or the user's Liked Songs collection.
    private func contextURI(for playlist: Playlist) async throws -> String {
        switch playlist.kind {
        case .favorites, .library, .downloaded: "spotify:user:\(try await currentUserID()):collection"
        case .regular: "spotify:playlist:\(playlist.id)"
        case .album: "spotify:album:\(playlist.id)"
        case .show: "spotify:show:\(playlist.id)"
        }
    }

    /// Up to 2,000 songs, 50 per request, reported page by page.
    private func collectTracks(
        from url: URL,
        into tracks: inout [PlaylistTrack],
        progress: ([PlaylistTrack]) -> Void
    ) async throws {
        var next: URL? = url
        var pages = 0
        while let current = next, pages < 40 {
            try Task.checkCancellation()
            let page = try await api.get(current, as: SpotifyPage<SpotifyPlaylistEntry>.self)
            for entry in page.items {
                if let ref = entry.ref { Self.append(ref, to: &tracks) }
            }
            progress(tracks)
            next = page.next.flatMap(URL.init(string:))
            pages += 1
        }
    }

    private static func append(_ ref: SpotifyPlaylistEntry.Ref, to tracks: inout [PlaylistTrack]) {
        guard let uri = ref.uri, let name = ref.name else { return }
        tracks.append(PlaylistTrack(
            position: tracks.count,
            trackID: uri,
            title: name,
            artist: (ref.artists ?? []).compactMap(\.name).joined(separator: ", "),
            duration: TimeInterval(ref.duration_ms ?? 0) / 1000
        ))
    }

    /// Walks `maxPages` pages of 50, skipping the empty entries Spotify sometimes sends.
    private func collectPages<Item: Decodable>(
        from url: URL,
        as item: Item.Type,
        maxPages: Int,
        each: (Item) -> Void
    ) async throws {
        var next: URL? = url
        var pages = 0
        while let current = next, pages < maxPages {
            try Task.checkCancellation()
            let page = try await api.get(current, as: SpotifyPage<Item?>.self)
            page.items.compactMap { $0 }.forEach(each)
            next = page.next.flatMap(URL.init(string:))
            pages += 1
        }
    }

    private static func smallest(_ images: [SpotifyPlaylist.Image]?) -> URL? {
        images?
            .min { ($0.width ?? .max) < ($1.width ?? .max) }
            .flatMap { URL(string: $0.url) }
    }

    private func isLiked(_ track: Track) async throws -> Bool {
        let url = api.url("me/library/contains", query: [URLQueryItem(name: "uris", value: track.id)])
        return try await api.get(url, as: [Bool].self).first ?? false
    }

    private func uris(in playlist: Playlist) async throws -> Set<String> {
        if let cached = index[playlist.id], cached.snapshotID == playlist.snapshotID {
            return cached.uris
        }
        var uris = Set<String>()
        do {
            try await collectURIs(of: playlist, fields: "next,items(item(uri),track(uri))", into: &uris)
        } catch SpotifyError.http(400, _) {
            // In case the `fields` filter rejects the new key, fetch whole pages instead.
            uris.removeAll()
            try await collectURIs(of: playlist, fields: nil, into: &uris)
        }
        index[playlist.id] = CachedPlaylist(snapshotID: playlist.snapshotID ?? "", uris: uris)
        saveIndex()
        return uris
    }

    private func collectURIs(of playlist: Playlist, fields: String?, into uris: inout Set<String>) async throws {
        var query = [URLQueryItem(name: "limit", value: "50")]
        if let fields { query.append(URLQueryItem(name: "fields", value: fields)) }
        var next: URL? = api.url("playlists/\(playlist.id)/items", query: query)
        var pages = 0
        while let url = next, pages < 200 {
            try Task.checkCancellation()
            let page = try await api.get(url, as: SpotifyPage<SpotifyPlaylistEntry>.self)
            uris.formUnion(page.items.compactMap(\.uri))
            next = page.next.flatMap(URL.init(string:))
            pages += 1
        }
    }

    /// Keeps the cache valid after our own edit, so the next check needs no request.
    private func recordChange(in playlist: Playlist, response: Data, edit: (inout Set<String>) -> Void) -> Playlist {
        var updated = playlist
        guard let snapshot = try? JSONDecoder().decode(SpotifySnapshot.self, from: response).snapshot_id else {
            index[playlist.id] = nil
            return updated
        }
        updated.snapshotID = snapshot
        if var cached = index[playlist.id], cached.snapshotID == playlist.snapshotID {
            edit(&cached.uris)
            cached.snapshotID = snapshot
            index[playlist.id] = cached
        } else {
            index[playlist.id] = nil
        }
        saveIndex()
        return updated
    }

    private static var indexURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appending(path: "com.ghalielouahdani.MusicNotch/spotify-playlists.json")
    }

    private static func loadIndex() -> [Playlist.ID: CachedPlaylist] {
        guard let data = try? Data(contentsOf: indexURL) else { return [:] }
        return (try? JSONDecoder().decode([Playlist.ID: CachedPlaylist].self, from: data)) ?? [:]
    }

    private func saveIndex() {
        let url = Self.indexURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(index).write(to: url, options: .atomic)
    }
}
