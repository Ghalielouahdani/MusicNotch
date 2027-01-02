import AppKit
import Observation
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let spotifyAuth = SpotifyAuth()
    private let nowPlaying = NowPlayingController()
    private let lyrics = LyricsController()
    private lazy var lockPlayer = LockPlayerController(nowPlaying: nowPlaying, settings: settings, lyrics: lyrics)
    private let audioPulse = AudioPulse()
    private lazy var playlists = PlaylistsController(spotifyAuth: spotifyAuth)
    private lazy var contributions = ContributionsController(auth: spotifyAuth)
    private lazy var fullScreen = FullScreenWindowController(nowPlaying: nowPlaying, pulse: audioPulse, settings: settings, lyrics: lyrics)

    private var notch: NotchWindowController?
    private var notchIsOpen = false
    private var fullScreenIsOpen = false { didSet { updateLyrics() } }
    private var spotifyStatus: SpotifyAuth.Status?
    private var settingsWindow: NSWindow?
    private var contributionsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private lazy var lockItem = NSMenuItem(title: "Plein écran avec paroles au prochain verrouillage",
                                           action: #selector(toggleLockLyrics), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let spotifyAPI = SpotifyAPI(auth: spotifyAuth)
        nowPlaying.artistLookup = { [spotifyAuth] track in
            guard track.source == .spotify, spotifyAuth.status == .connected else { return nil }
            return try? await spotifyAPI.artistNames(ofTrack: track.id)
        }
        nowPlaying.start()
        lockPlayer.visibilityChanged = { [weak self] in
            self?.updateLyrics()
            self?.updateLiveUpdates()
        }
        lockPlayer.start()
        updateLyrics()

        guard let screen = NotchGeometry.preferredScreen else { return }
        let model = NotchViewModel(geometry: NotchGeometry(screen: screen), nowPlaying: nowPlaying, settings: settings)
        let root = NotchRootView(model: model, nowPlaying: nowPlaying, playlists: playlists, pulse: audioPulse, actions: notchActions)
        let controller = NotchWindowController(
            model: model,
            rootView: root,
            pinnedOpen: CommandLine.arguments.contains("--pin-open")
        )
        controller.onOpen = { [weak self] in self?.notchOpened() }
        controller.onClose = { [weak self] in self?.notchClosed() }
        notch = controller
        if CommandLine.arguments.contains("--pin-open") { notchOpened() }

        fullScreen.onOpen = { [weak self] in
            self?.notch?.close()
            if let self, settings.sleepWallpaper, nowPlaying.track != nil {
                settings.lyricsOnNextLock = settings.lyricsInFullScreen
            }
            self?.fullScreenIsOpen = true
            self?.updateLiveUpdates()
        }
        fullScreen.onClose = { [weak self] in
            self?.fullScreenIsOpen = false
            self?.updateLiveUpdates()
        }

        updateStatusItem()
        observeChanges()
        observeAudioPulse()
        spotifyAuth.restoreSession()

        if !UserDefaults.standard.bool(forKey: "hasLaunchedBefore") {
            UserDefaults.standard.set(true, forKey: "hasLaunchedBefore")
            showSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        lockPlayer.unlock()
    }

    private func updateLyrics() {
        let playerNeedsLyrics = fullScreenIsOpen && settings.lyricsInFullScreen
        let lockNeedsLyrics = lockPlayer.showsLyrics || (settings.sleepWallpaper && settings.lyricsOnNextLock)
        var track = playerNeedsLyrics || lockNeedsLyrics ? nowPlaying.track : nil
        // Spotify's scripting interface only returns the lead artist. Include the
        // full credits as soon as they are available, without waiting for login.
        if track?.source == .spotify { track?.artist = nowPlaying.artistName }
        lyrics.request(track)
    }

    // MARK: Notch

    private var notchActions: NotchActions {
        NotchActions(
            openSettings: { [weak self] in self?.showSettings() },
            connectSpotify: { [weak self] in self?.connectSpotify() },
            openAutomationSettings: {
                let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
                NSWorkspace.shared.open(url)
            },
            retryPlaylists: { [weak self] in
                guard let self else { return }
                playlists.refresh(for: nowPlaying.track, force: true)
            },
            openPlayer: { [weak self] in
                guard let source = self?.nowPlaying.track?.source,
                      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleID) else { return }
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            },
            openFullScreen: { [weak self] in
                guard let self else { return }
                settings.lyricsInFullScreen = true
                if settings.sleepWallpaper { settings.lyricsOnNextLock = true }
                fullScreen.open()
            }
        )
    }

    private func notchOpened() {
        notchIsOpen = true
        updateLiveUpdates()
        playlists.refresh(for: nowPlaying.track)
    }

    private func notchClosed() {
        notchIsOpen = false
        updateLiveUpdates()
    }

    /// Keeps the position fresh, and the cover's light following the music, while
    /// anything showing them is on screen.
    private func updateLiveUpdates() {
        nowPlaying.setLiveUpdates(notchIsOpen || fullScreenIsOpen || lockPlayer.isVisible)
        updateAudioPulse()
    }

    /// Listens only while the cover is visible and the song is playing, so the tap
    /// costs nothing the rest of the time.
    private func updateAudioPulse() {
        let isVisible = notchIsOpen || (fullScreenIsOpen && settings.glowInFullScreen)
        let source = isVisible && settings.glowWithMusic && nowPlaying.isPlaying ? nowPlaying.track?.source : nil
        audioPulse.listen(to: source)
    }

    private func observeAudioPulse() {
        withObservationTracking {
            _ = nowPlaying.isPlaying
            _ = nowPlaying.track?.source
            _ = settings.glowWithMusic
            _ = settings.glowInFullScreen
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.updateAudioPulse()
                self?.observeAudioPulse()
            }
        }
    }

    @objc private func toggleFullScreen() {
        fullScreen.toggle()
    }

    private func connectSpotify() {
        if spotifyAuth.clientID.trimmingCharacters(in: .whitespaces).isEmpty {
            showSettings()
        } else {
            Task { await spotifyAuth.connect() }
        }
    }

    /// Re-checks playlists when the song or the Spotify login changes, and keeps
    /// the menu bar icon in sync with settings.
    private func observeChanges() {
        withObservationTracking {
            _ = nowPlaying.track?.id
            _ = nowPlaying.artistName
            _ = nowPlaying.isPlaying
            _ = spotifyAuth.status
            _ = settings.showMenuBarIcon
            _ = settings.lyricsOnNextLock
            _ = settings.sleepWallpaper
            _ = settings.lyricsInFullScreen
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.applyChanges()
                self.observeChanges()
            }
        }
    }

    private func applyChanges() {
        updateLyrics()
        lockPlayer.refresh()
        if notchIsOpen { playlists.refresh(for: nowPlaying.track) }
        if spotifyAuth.status != spotifyStatus {
            spotifyStatus = spotifyAuth.status
            if spotifyStatus == .connected { nowPlaying.lookUpArtists(retry: true) }
        }
        updateStatusItem()
    }

    // MARK: Settings

    @objc private func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(
                settings: settings,
                auth: spotifyAuth,
                disconnectSpotify: { [weak self] in
                    guard let self else { return }
                    playlists.disconnectSpotify()
                    contributions.forgetAccount()
                    playlists.refresh(for: nowPlaying.track, force: true)
                },
                showContributions: { [weak self] in self?.showContributions() },
                lockPlayer: lockPlayer
            )
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "MusicNotch"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Contributions

    @objc private func showContributions() {
        if contributionsWindow == nil {
            let view = ContributionsView(model: contributions) { [weak self] in self?.connectSpotify() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Spotify Contributions"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            contributionsWindow = window
        }
        if contributions.phase != .loaded { contributions.refresh() }
        NSApp.activate()
        contributionsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleLockLyrics() {
        settings.lyricsOnNextLock.toggle()
    }

    private func updateStatusItem() {
        lockItem.isHidden = !settings.sleepWallpaper
        lockItem.state = settings.lyricsOnNextLock ? .on : .off
        guard settings.showMenuBarIcon else {
            lockItem.menu?.removeItem(lockItem)
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "MusicNotch")
        let menu = NSMenu()
        menu.addItem(withTitle: "Full Screen Player", action: #selector(toggleFullScreen), keyEquivalent: "").target = self
        lockItem.target = self
        menu.addItem(lockItem)
        menu.addItem(withTitle: "Spotify Contributions…", action: #selector(showContributions), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit MusicNotch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }
}
