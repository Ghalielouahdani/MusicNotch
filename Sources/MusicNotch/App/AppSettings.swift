import Foundation
import Observation

@MainActor
@Observable
final class AppSettings {
    var showSongBesideNotch: Bool {
        didSet { UserDefaults.standard.set(showSongBesideNotch, forKey: Keys.showSongBesideNotch) }
    }

    var showMenuBarIcon: Bool {
        didSet { UserDefaults.standard.set(showMenuBarIcon, forKey: Keys.showMenuBarIcon) }
    }

    /// Lets the cover's light flare with the music, which means listening to the player.
    var glowWithMusic: Bool {
        didSet { UserDefaults.standard.set(glowWithMusic, forKey: Keys.glowWithMusic) }
    }

    /// The same light in the full-screen player, switched from a button there.
    var glowInFullScreen: Bool {
        didSet { UserDefaults.standard.set(glowInFullScreen, forKey: Keys.glowInFullScreen) }
    }

    /// Lyrics beside the cover in the full-screen player, switched from a button there.
    var lyricsInFullScreen: Bool {
        didSet { UserDefaults.standard.set(lyricsInFullScreen, forKey: Keys.lyricsInFullScreen) }
    }

    /// A one-time choice consumed when the lock player first appears.
    var lyricsOnNextLock = false

    var sleepWallpaper: Bool {
        didSet {
            UserDefaults.standard.set(sleepWallpaper, forKey: Keys.sleepWallpaper)
            if !sleepWallpaper { lyricsOnNextLock = false }
        }
    }

    private enum Keys {
        static let sleepWallpaper = "sleepWallpaper"
        static let showSongBesideNotch = "showSongBesideNotch"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let glowWithMusic = "glowWithMusic"
        static let glowInFullScreen = "glowInFullScreen"
        static let lyricsInFullScreen = "lyricsInFullScreen"
    }

    init() {
        let defaults = UserDefaults.standard
        sleepWallpaper = defaults.bool(forKey: Keys.sleepWallpaper)
        defaults.register(defaults: [Keys.showSongBesideNotch: true, Keys.showMenuBarIcon: true, Keys.glowWithMusic: true, Keys.glowInFullScreen: true, Keys.lyricsInFullScreen: true])
        showSongBesideNotch = defaults.bool(forKey: Keys.showSongBesideNotch)
        showMenuBarIcon = defaults.bool(forKey: Keys.showMenuBarIcon)
        glowWithMusic = defaults.bool(forKey: Keys.glowWithMusic)
        glowInFullScreen = defaults.bool(forKey: Keys.glowInFullScreen)
        lyricsInFullScreen = defaults.bool(forKey: Keys.lyricsInFullScreen)
    }
}
