import Foundation

/// A music app MusicNotch can read from and write playlists to.
enum MusicSource: String, Sendable, CaseIterable {
    case spotify
    case appleMusic

    var bundleID: String {
        switch self {
        case .spotify: "com.spotify.client"
        case .appleMusic: "com.apple.Music"
        }
    }

    var displayName: String {
        switch self {
        case .spotify: "Spotify"
        case .appleMusic: "Music"
        }
    }

    var favoritesName: String {
        switch self {
        case .spotify: "Liked Songs"
        case .appleMusic: "Favorite Songs"
        }
    }
}

struct Track: Equatable, Sendable {
    /// Spotify URI (`spotify:track:…`) or the Music persistent ID.
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var artworkURL: URL?
    var source: MusicSource

    /// Spotify can't put local files or ads in a playlist.
    var canAddToPlaylists: Bool {
        switch source {
        case .spotify: id.hasPrefix("spotify:track:") || id.hasPrefix("spotify:episode:")
        case .appleMusic: !id.isEmpty
        }
    }
}

struct PlaybackState: Equatable, Sendable {
    var track: Track
    var isPlaying: Bool
    /// Position in seconds when the state was sampled.
    var position: TimeInterval
    var sampledAt: Date
    /// Nil when the player didn't say.
    var isShuffling: Bool? = nil
    /// The player's own volume, 0...1. Nil when the player didn't say.
    var volume: Double? = nil
    /// Nil when the player didn't say.
    var repeatMode: RepeatMode? = nil

    /// Extrapolates the position so the progress bar moves without polling the player.
    func position(at date: Date) -> TimeInterval {
        guard isPlaying else { return position }
        let elapsed = position + date.timeIntervalSince(sampledAt)
        return track.duration > 0 ? min(elapsed, track.duration) : elapsed
    }
}

/// The player's own repeat setting.
enum RepeatMode: String, Sendable {
    case off, all, one
}

/// What the repeat button shows and steps through on press.
enum RepeatSetting: Sendable {
    case off
    /// The whole playlist or album, by the player.
    case all
    /// The playing song one more time, then on as usual.
    case once
    /// The playing song until turned off.
    case forever

    var next: RepeatSetting {
        switch self {
        case .off: .all
        case .all: .once
        case .once: .forever
        case .forever: .off
        }
    }
}

extension Collection {
    /// The element at `index`, or nil when it's out of bounds.
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// A song inside a playlist, in playlist order.
struct PlaylistTrack: Identifiable, Equatable, Sendable {
    /// Position in the playlist. The same song can appear twice, so it can't be the ID.
    var position: Int
    /// Spotify URI or Music persistent ID.
    var trackID: String
    var title: String
    var artist: String
    var duration: TimeInterval

    var id: Int { position }

    func matches(_ track: Track?) -> Bool {
        guard let track else { return false }
        if trackID == track.id { return true }
        // Spotify relinks some songs to a different URI; fall back to title and artist.
        return title == track.title && artist.hasPrefix(track.artist)
    }
}

/// Something in the user's library that holds songs: a playlist, an album, a
/// podcast, or a view of the whole library.
struct Playlist: Identifiable, Equatable, Sendable {
    enum Kind: Sendable {
        case favorites, regular
        /// Every song in Music's library.
        case library
        /// Music's songs that play offline.
        case downloaded
        case album
        /// A podcast; its songs are episodes.
        case show
    }

    var id: String
    var name: String
    var kind: Kind
    var imageURL: URL?
    /// Spotify's version marker, used to know when a cached track list is stale.
    var snapshotID: String?
    /// Who made it: the playlist's owner, the album's artists, the podcast's publisher.
    var creator: String? = nil
    /// The user made it, as opposed to following it.
    var isOwned = true
    /// The current song can be added to it.
    var isEditable = true
}

/// The chips over the library, like Spotify's.
enum LibraryFilter: Sendable, CaseIterable {
    case playlists, byYou, albums, podcasts, downloaded

    var title: String {
        switch self {
        case .playlists: "Playlists"
        case .byYou: "By You"
        case .albums: "Albums"
        case .podcasts: "Podcasts"
        case .downloaded: "Downloaded"
        }
    }

    func includes(_ item: Playlist) -> Bool {
        switch self {
        case .playlists: [.favorites, .regular, .library, .downloaded].contains(item.kind)
        case .byYou: item.kind == .favorites || (item.kind == .regular && item.isOwned)
        case .albums: item.kind == .album
        case .podcasts: item.kind == .show
        case .downloaded: item.kind == .downloaded
        }
    }
}
