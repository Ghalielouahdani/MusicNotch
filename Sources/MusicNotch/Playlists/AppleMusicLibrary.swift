import Foundation

/// Music.app playlists through AppleScript. Works with no setup.
@MainActor
final class AppleMusicLibrary: PlaylistProvider {
    static let favoritesID = "music:favorites"
    static let libraryID = "music:library"
    static let downloadedID = "music:downloaded"

    let collections = [
        Playlist(id: libraryID, name: "Songs", kind: .library, isEditable: false),
        Playlist(id: downloadedID, name: "Downloaded", kind: .downloaded, isEditable: false),
    ]

    /// Music's scripting can't list albums without reading every song.
    func albumsAndShows() async throws -> [Playlist] { [] }

    let filters: [LibraryFilter] = [.playlists, .downloaded]

    func playlists() async throws -> [Playlist] {
        let value = try await AppleScriptRunner.shared.run(MusicScripts.playlists)
        let ids = value[0].list.compactMap(\.string)
        let names = value[1].list.compactMap(\.string)
        let playlists = zip(ids, names).map { Playlist(id: $0, name: $1, kind: .regular) }
        return [Playlist(id: Self.favoritesID, name: MusicSource.appleMusic.favoritesName, kind: .favorites)] + playlists
    }

    func playlistsContaining(
        _ track: Track,
        among playlists: [Playlist],
        progress: (Set<Playlist.ID>) -> Void
    ) async throws -> Set<Playlist.ID> {
        let value = try await AppleScriptRunner.shared.run(MusicScripts.membership)
        // The song may have changed since the request started.
        guard value[0].string == track.title, value[1].string == track.artist else { return [] }
        var found = Set(value[3].list.compactMap(\.string))
        if value[2].bool == true { found.insert(Self.favoritesID) }
        return found
    }

    func add(_ track: Track, to playlist: Playlist) async throws -> Playlist {
        let trackID = try Self.validated(track.id)
        let script = playlist.kind == .favorites
            ? MusicScripts.setFavorite(true, trackID: trackID)
            : MusicScripts.add(trackID: trackID, playlistID: try Self.validated(playlist.id))
        try await AppleScriptRunner.shared.run(script, cache: false)
        return playlist
    }

    func remove(_ track: Track, from playlist: Playlist) async throws -> Playlist {
        let trackID = try Self.validated(track.id)
        let script = playlist.kind == .favorites
            ? MusicScripts.setFavorite(false, trackID: trackID)
            : MusicScripts.remove(trackID: trackID, playlistID: try Self.validated(playlist.id))
        try await AppleScriptRunner.shared.run(script, cache: false)
        return playlist
    }

    /// Favorites and downloads are filters on the library, not playlists Music can start.
    func canPlay(_ playlist: Playlist) -> Bool { playlist.kind == .regular || playlist.kind == .library }

    func play(_ playlist: Playlist) async throws {
        let script = playlist.kind == .library
            ? MusicScripts.playLibrary
            : MusicScripts.play(playlistID: try Self.validated(playlist.id))
        try await AppleScriptRunner.shared.run(script, cache: false)
    }

    /// A song from a filter on the library keeps going through the library.
    func play(_ track: PlaylistTrack, in playlist: Playlist) async throws {
        let trackID = try Self.validated(track.trackID)
        let script = playlist.kind == .regular
            ? MusicScripts.play(trackID: trackID, playlistID: try Self.validated(playlist.id))
            : MusicScripts.playInLibrary(trackID: trackID)
        try await AppleScriptRunner.shared.run(script, cache: false)
    }

    /// Music's scripting dictionary has no way to reach Up Next.
    var canQueue: Bool { false }

    func addToQueue(_ track: PlaylistTrack) async throws {
        throw ScriptError(number: -1, message: "Music can't queue songs from here.")
    }

    func tracks(in playlist: Playlist, progress: ([PlaylistTrack]) -> Void) async throws -> [PlaylistTrack] {
        let script = switch playlist.kind {
        case .regular: MusicScripts.tracks(playlistID: try Self.validated(playlist.id))
        case .library: MusicScripts.libraryTracks
        case .favorites: MusicScripts.favoriteTracks
        case .downloaded: MusicScripts.downloadedTracks
        case .album, .show: throw ScriptError(number: -1, message: "Music can't show this here.")
        }
        let value = try await AppleScriptRunner.shared.run(script, cache: false)
        let ids = value[0].list, names = value[1].list, artists = value[2].list, durations = value[3].list
        // Only the downloads script sends locations: songs with none are in the cloud.
        let locations = playlist.kind == .downloaded ? value[4].list : nil
        var songs: [PlaylistTrack] = []
        for index in ids.indices {
            guard let id = ids[index].string, let name = names[safe: index]?.string else { continue }
            if let locations, (locations[safe: index] ?? .missing) == .missing { continue }
            songs.append(PlaylistTrack(
                position: songs.count,
                trackID: id,
                title: name,
                artist: artists[safe: index]?.string ?? "",
                duration: durations[safe: index]?.double ?? 0
            ))
        }
        return songs
    }

    /// Persistent IDs are hex. Anything else must not reach a script.
    private static func validated(_ id: String) throws -> String {
        guard !id.isEmpty, id.allSatisfy(\.isHexDigit) else {
            throw ScriptError(number: -1, message: "This song can't be added from here.")
        }
        return id
    }
}

/// AppleScript sources for Music's library. IDs passed in must already be validated hex.
enum MusicScripts {
    private static let editablePlaylists = "every user playlist whose smart is false and special kind is none"

    static let playlists = """
        tell application id "com.apple.Music"
            with timeout of 10 seconds
                return {persistent ID of (\(editablePlaylists)), name of (\(editablePlaylists))}
            end timeout
        end tell
        """

    /// Matches on title + artist: a song streamed from Apple Music and its library
    /// copy don't share a persistent ID.
    static let membership = """
        tell application id "com.apple.Music"
            with timeout of 15 seconds
                set theTrack to current track
                set trackName to name of theTrack
                set trackArtist to artist of theTrack
                set isFavorite to false
                try
                    set isFavorite to favorited of theTrack
                end try
                set foundIDs to {}
                repeat with thePlaylist in (\(editablePlaylists))
                    try
                        if (count of (tracks of thePlaylist whose name is trackName and artist is trackArtist)) > 0 then
                            set end of foundIDs to (persistent ID of thePlaylist)
                        end if
                    end try
                end repeat
                return {trackName, trackArtist, isFavorite, foundIDs}
            end timeout
        end tell
        """

    static func add(trackID: String, playlistID: String) -> String {
        """
        tell application id "com.apple.Music"
            with timeout of 15 seconds
                \(currentTrack(trackID))
                set thePlaylist to (first user playlist whose persistent ID is "\(playlistID)")
                try
                    duplicate theTrack to thePlaylist
                on error errMsg number errNum
                    -- A song streamed from Apple Music has to be in the library before it can go
                    -- in a playlist, and Music only accepts it into the library source itself.
                    set trackName to name of theTrack
                    set trackArtist to artist of theTrack
                    set libraryCopies to (tracks of library playlist 1 whose name is trackName and artist is trackArtist)
                    if libraryCopies is {} then
                        try
                            duplicate theTrack to (first source whose kind is library)
                        end try
                        -- The copy can take a moment to show up.
                        repeat 10 times
                            set libraryCopies to (tracks of library playlist 1 whose name is trackName and artist is trackArtist)
                            if libraryCopies is not {} then exit repeat
                            delay 0.3
                        end repeat
                    end if
                    if libraryCopies is {} then error "Music couldn't add this song to your library." number 9002
                    duplicate (item 1 of libraryCopies) to thePlaylist
                end try
            end timeout
        end tell
        """
    }

    static func remove(trackID: String, playlistID: String) -> String {
        """
        tell application id "com.apple.Music"
            with timeout of 15 seconds
                \(currentTrack(trackID))
                set thePlaylist to (first user playlist whose persistent ID is "\(playlistID)")
                set trackName to name of theTrack
                set trackArtist to artist of theTrack
                delete (every track of thePlaylist whose name is trackName and artist is trackArtist)
            end timeout
        end tell
        """
    }

    static func setFavorite(_ favorite: Bool, trackID: String) -> String {
        """
        tell application id "com.apple.Music"
            with timeout of 10 seconds
                \(currentTrack(trackID))
                set favorited of theTrack to \(favorite)
            end timeout
        end tell
        """
    }

    static func play(playlistID: String) -> String {
        """
        tell application id "com.apple.Music"
            play (first user playlist whose persistent ID is "\(playlistID)")
        end tell
        """
    }

    /// Playing the playlist's own entry keeps playback going through that playlist.
    static func play(trackID: String, playlistID: String) -> String {
        """
        tell application id "com.apple.Music"
            set thePlaylist to (first user playlist whose persistent ID is "\(playlistID)")
            play (first track of thePlaylist whose persistent ID is "\(trackID)")
        end tell
        """
    }

    /// Four bulk reads instead of one per song, so long playlists stay fast.
    static func tracks(playlistID: String) -> String {
        """
        tell application id "com.apple.Music"
            with timeout of 20 seconds
                set thePlaylist to (first user playlist whose persistent ID is "\(playlistID)")
                return {persistent ID of every track of thePlaylist, name of every track of thePlaylist, artist of every track of thePlaylist, duration of every track of thePlaylist}
            end timeout
        end tell
        """
    }

    static let playLibrary = """
        tell application id "com.apple.Music"
            play library playlist 1
        end tell
        """

    static func playInLibrary(trackID: String) -> String {
        """
        tell application id "com.apple.Music"
            play (first track of library playlist 1 whose persistent ID is "\(trackID)")
        end tell
        """
    }

    static let libraryTracks = bulkTracks(of: "every track of library playlist 1")
    static let favoriteTracks = bulkTracks(of: "every track of library playlist 1 whose favorited is true")
    /// Only file tracks can be on disk; those still in the cloud have no location.
    static let downloadedTracks = bulkTracks(of: "every file track of library playlist 1", withLocation: true)

    /// Bulk reads of the songs `specifier` names, one list per property, so a big
    /// library stays fast. Empty lists when nothing matches, since Music can refuse
    /// to read a property of no songs; a timeout still fails.
    private static func bulkTracks(of specifier: String, withLocation: Bool = false) -> String {
        let properties = ["persistent ID", "name", "artist", "duration"] + (withLocation ? ["location"] : [])
        let reads = properties.map { "\($0) of (\(specifier))" }.joined(separator: ", ")
        let empty = properties.map { _ in "{}" }.joined(separator: ", ")
        return """
            tell application id "com.apple.Music"
                with timeout of 60 seconds
                    try
                        return {\(reads)}
                    on error errMsg number errNum
                        if errNum is -1712 or errNum is -1743 then error errMsg number errNum
                        return {\(empty)}
                    end try
                end timeout
            end tell
            """
    }

    /// Binds `theTrack` to the current track, refusing to act if the song changed meanwhile.
    private static func currentTrack(_ trackID: String) -> String {
        """
        set theTrack to current track
                if persistent ID of theTrack is not "\(trackID)" then error "The song changed. Try again." number 9001
        """
    }

    /// Every script, for `--check-scripts`.
    static var all: [(String, String)] {
        [
            ("music.playlists", playlists),
            ("music.membership", membership),
            ("music.add", add(trackID: "ABCDEF0123456789", playlistID: "0123456789ABCDEF")),
            ("music.remove", remove(trackID: "ABCDEF0123456789", playlistID: "0123456789ABCDEF")),
            ("music.favorite", setFavorite(true, trackID: "ABCDEF0123456789")),
            ("spotify.state", PlayerScripts.state(for: .spotify)),
            ("music.state", PlayerScripts.state(for: .appleMusic)),
            ("music.artwork", PlayerScripts.musicArtwork),
            ("spotify.playpause", PlayerScripts.command(.playPause, for: .spotify)),
            ("music.next", PlayerScripts.command(.next, for: .appleMusic)),
            ("spotify.seek", PlayerScripts.seek(to: 42.5, for: .spotify)),
            ("spotify.shuffle", PlayerScripts.setShuffle(true, for: .spotify)),
            ("music.shuffle", PlayerScripts.setShuffle(false, for: .appleMusic)),
            ("spotify.repeat", PlayerScripts.setRepeat(.all, for: .spotify)),
            ("music.repeat", PlayerScripts.setRepeat(.one, for: .appleMusic)),
            ("spotify.volume", PlayerScripts.setVolume(40, for: .spotify)),
            ("spotify.playPlaylist", (try? PlayerScripts.spotifyPlay("spotify:playlist:37i9dQZF1DXcBWIGoYBM5M")) ?? "FAIL"),
            ("spotify.playInContext", (try? PlayerScripts.spotifyPlay(
                "spotify:track:4uLU6hMCjMI75M1A2tKUQC", inContext: "spotify:user:someone_1:collection")) ?? "FAIL"),
            ("music.playPlaylist", play(playlistID: "0123456789ABCDEF")),
            ("music.playTrack", play(trackID: "ABCDEF0123456789", playlistID: "0123456789ABCDEF")),
            ("music.tracks", tracks(playlistID: "0123456789ABCDEF")),
            ("music.playLibrary", playLibrary),
            ("music.playInLibrary", playInLibrary(trackID: "ABCDEF0123456789")),
            ("music.libraryTracks", libraryTracks),
            ("music.favoriteTracks", favoriteTracks),
            ("music.downloadedTracks", downloadedTracks),
            ("music.volume", PlayerScripts.setVolume(75, for: .appleMusic)),
        ]
    }
}
