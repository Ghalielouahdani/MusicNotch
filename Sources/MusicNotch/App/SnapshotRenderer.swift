import AppKit
import SwiftUI

/// Renders the notch with sample data to PNGs: `MusicNotch --snapshot <folder>`.
/// Used to review the design without touching the real notch.
@MainActor
enum SnapshotRenderer {
    static func render(into folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let track = Track(
            id: "spotify:track:sample", title: "Midnight City", artist: "M83",
            album: "Hurry Up, We're Dreaming", duration: 243, artworkURL: nil, source: .spotify
        )
        let playlistsSample = [
            Playlist(id: SpotifyLibrary.likedSongsID, name: "Liked Songs", kind: .favorites, creator: "ghali"),
            Playlist(id: "a", name: "Late night drives", kind: .regular, creator: "ghali"),
            Playlist(id: "b", name: "Focus — deep work", kind: .regular, creator: "ghali"),
            Playlist(id: "t", name: "Your Top Songs 2026", kind: .regular, creator: "Spotify", isOwned: false, isEditable: false),
            Playlist(id: "c", name: "Summer '26", kind: .regular, creator: "ghali"),
            Playlist(id: "d", name: "Running", kind: .regular, creator: "ghali"),
        ]
        let albumsSample = [
            Playlist(id: "al1", name: "Hurry Up, We're Dreaming", kind: .album, creator: "M83", isOwned: false, isEditable: false),
            Playlist(id: "al2", name: "Que la famille", kind: .album, creator: "PNL", isOwned: false, isEditable: false),
            Playlist(id: "sh1", name: "Song Exploder", kind: .show, creator: "Hrishikesh Hirway", isOwned: false, isEditable: false),
        ]

        for (name, state, configure) in variants {
            let settings = AppSettings()
            let nowPlaying = NowPlayingController()
            nowPlaying.showPreview(
                PlaybackState(track: track, isPlaying: true, position: 81, sampledAt: .now, isShuffling: true, volume: 0.6, repeatMode: .all),
                artwork: sampleArtwork()
            )
            let playlists = PlaylistsController(spotifyAuth: SpotifyAuth())
            playlists.showPreview(playlists: playlistsSample, containing: [SpotifyLibrary.likedSongsID, "a"], albumsAndShows: albumsSample)
            configure(playlists)

            let geometry = NotchGeometry(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                notchSize: CGSize(width: 185, height: 32)
            )
            let model = NotchViewModel(geometry: geometry, nowPlaying: nowPlaying, settings: settings)
            model.state = state
            // Adding to a playlist happens in the playlist search.
            if ["open-search", "open-adding", "open-playing-playlist"].contains(name) {
                model.isSearching = true
                model.searchQuery = name == "open-search" ? "night" : ""
            }

            let view = NotchRootView(model: model, nowPlaying: nowPlaying, playlists: playlists, pulse: AudioPulse(), actions: NotchActions())
                .frame(width: 720, height: 230)
                .background(
                    LinearGradient(colors: [Color(white: 0.92), Color(white: 0.78)], startPoint: .top, endPoint: .bottom)
                )
                .environment(\.isSnapshot, true)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: folder.appending(path: "\(name).png"))
        }
        renderContributions(into: folder)
        renderLockPlayer(into: folder)
    }

    static func renderLockPlayer(into folder: URL) {
        let cover = sampleArtwork()
        let track = Track(id: "sample", title: "Dernier métro", artist: "Nuit claire",
                          album: "Les heures bleues", duration: 226, source: .appleMusic)
        let playback = PlaybackState(track: track, isPlaying: true, position: 83, sampledAt: .now)
        let player = NowPlayingController()
        player.showPreview(playback, artwork: cover)
        // Render the real full-display layer as well as the cropped player previews.
        let screen = CGSize(width: 1512, height: 982)
        let backdrop = LockBackground(nowPlaying: player)
            .frame(width: screen.width, height: screen.height)
        if let image = ImageRenderer(content: backdrop).cgImage,
           let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? png.write(to: folder.appending(path: "lock-background.png"))
        }
        for (name, mode) in [("lock-compact", LockMode.compact), ("lock-cover", .cover)] {
            let view = ZStack(alignment: .bottom) {
                AlbumWash(nowPlaying: player)
                LockPlayerView(nowPlaying: player, lyrics: LyricsController(), mode: mode, change: { _ in })
                    .padding(.bottom, 36)
            }
            .frame(width: 520, height: 652)
            .environment(\.isSnapshot, true)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: folder.appending(path: "\(name).png"))
        }
    }

    private static func renderContributions(into folder: URL) {
        let model = ContributionsController(auth: SpotifyAuth())
        model.showPreview()
        for (name, scheme) in [("contributions", ColorScheme.light), ("contributions-dark", .dark)] {
            let view = ContributionsView(model: model)
                .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.98))
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: folder.appending(path: "\(name).png"))
        }
    }

    private static let variants: [(String, NotchViewModel.State, (PlaylistsController) -> Void)] = [
        ("open", .open, { _ in }),
        ("open-albums", .open, { controller in controller.filter = .albums }),
        ("open-adding", .open, { controller in
            controller.showPreview(
                playlists: controller.playlists,
                containing: [SpotifyLibrary.likedSongsID, "a"],
                inFlight: ["b"],
                notice: .init(kind: .added, text: "Added to Late night drives")
            )
        }),
        ("open-playing-playlist", .open, { controller in
            controller.showPreview(
                playlists: controller.playlists,
                containing: [SpotifyLibrary.likedSongsID, "a"],
                notice: .init(kind: .playing, text: "Playing Late night drives"),
                playingPlaylistID: "a"
            )
        }),
        ("open-songs", .open, { controller in
            controller.showPreview(
                playlists: controller.playlists,
                containing: [SpotifyLibrary.likedSongsID, "a"],
                notice: .init(kind: .playing, text: "Playing Late night drives"),
                playingPlaylistID: "a"
            )
            controller.showSongsPreview(of: controller.playlists[1], songs: sampleSongs, source: .spotify)
        }),
        ("open-search", .open, { _ in }),
        ("closed-playing", .closed, { _ in }),
        ("peek", .peek, { _ in }),
    ]

    private static let sampleSongs = [
        ("Intro", "M83", 332.0), ("Midnight City", "M83", 243.0), ("Nightcall", "Kavinsky", 258.0),
        ("Wounder", "Burial", 291.0), ("A Real Hero", "College, Electric Youth", 268.0),
    ].enumerated().map { index, song in
        PlaylistTrack(position: index, trackID: index == 1 ? "spotify:track:sample" : "spotify:track:\(index)",
                      title: song.0, artist: song.1, duration: song.2)
    }

    private static func sampleArtwork() -> NSImage {
        NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSGradient(colors: [
                NSColor(red: 0.95, green: 0.35, blue: 0.55, alpha: 1),
                NSColor(red: 0.35, green: 0.2, blue: 0.75, alpha: 1),
                NSColor(red: 0.08, green: 0.1, blue: 0.3, alpha: 1),
            ])?.draw(in: rect, angle: -60)
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: NSRect(x: 170, y: 170, width: 60, height: 60)).fill()
            return true
        }
    }
}
