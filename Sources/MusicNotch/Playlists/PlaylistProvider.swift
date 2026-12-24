import Foundation

/// A music service whose library can be browsed and played from, and whose
/// playlists the current song can be added to.
@MainActor
protocol PlaylistProvider: AnyObject {
    /// Every playlist in the user's library, with the favorites collection first.
    /// The current song can be added to those marked editable.
    func playlists() async throws -> [Playlist]

    /// Views of the whole library, listed before the playlists.
    var collections: [Playlist] { get }
    /// Saved albums and podcasts, listed after the playlists.
    func albumsAndShows() async throws -> [Playlist]
    /// The chips offered over the library.
    var filters: [LibraryFilter] { get }

    /// IDs of the playlists that already hold `track`. Calls `progress` as results
    /// arrive so checkmarks can appear before a slow check finishes.
    func playlistsContaining(
        _ track: Track,
        among playlists: [Playlist],
        progress: (Set<Playlist.ID>) -> Void
    ) async throws -> Set<Playlist.ID>

    /// Returns the playlist with any updated version marker.
    func add(_ track: Track, to playlist: Playlist) async throws -> Playlist
    func remove(_ track: Track, from playlist: Playlist) async throws -> Playlist

    /// Whether the player can start this playlist as a whole.
    func canPlay(_ playlist: Playlist) -> Bool
    func play(_ playlist: Playlist) async throws
    /// Plays one song and keeps going through the rest of the playlist.
    func play(_ track: PlaylistTrack, in playlist: Playlist) async throws

    /// Whether songs can be added to the player's queue from here.
    var canQueue: Bool { get }
    /// Adds one song to the end of the player's queue.
    func addToQueue(_ track: PlaylistTrack) async throws

    /// The playlist's (or collection's) songs in order. Calls `progress` as pages arrive so long
    /// playlists show their first songs right away.
    func tracks(in playlist: Playlist, progress: ([PlaylistTrack]) -> Void) async throws -> [PlaylistTrack]
}
