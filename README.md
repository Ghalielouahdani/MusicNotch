<p align="center">
  <img src="docs/logo.png" width="160" alt="MusicNotch logo">
</p>

<h1 align="center">MusicNotch</h1>

<p align="center">
  Hover your MacBook's notch to see what's playing, then add it to a playlist in one click.<br>
  Works with <b>Spotify</b> and <b>Apple Music</b>.
</p>

<p align="center">
  <img src="docs/demo.gif" alt="MusicNotch demo: hover the notch, add the song to a playlist, play a playlist and pick a song" width="760"><br>
  <sub><a href="docs/demo.mp4">Watch in full quality</a></sub>
</p>

## What it does

- **Lives in the notch.** While music plays, the cover sits to the left of the notch and a
  small visualizer, tinted with the cover's color, sits to the right.
- **Opens on hover.** Point at the notch and it swells right away, then opens into a pill
  with the cover, title, a draggable progress bar and playback controls.
- **Play a playlist.** Hover a playlist and press ▶ next to the (+). Its songs slide in with
  the one playing highlighted. Click any song to play it and keep going through the playlist,
  and use the back arrow to return to your playlists. In Spotify, hover a song and press the
  queue button next to its length to add it to your queue (Apple Music doesn't let other apps
  reach Up Next).
- **Lights up with the beat.** While the notch or the full-screen player is open, the glow
  around the cover swells with each drum hit and fades back out, and the notch takes on a
  faint, slowly flowing wash of the cover's colors. MusicNotch hears only
  Spotify or Music, and only while it's open. macOS asks once; nothing is recorded. Turn it
  off in Settings, or just in full screen with the lightbulb button.
- **Lyrics in full screen.** The full-screen player shows the song's lyrics beside the cover,
  following along and lighting up the line being sung. Click a line to jump there. Show or
  hide them with the speech-bubble button or the L key. Lyrics come from
  [LRCLIB](https://lrclib.net), so the song's title and artist are sent there.
- **[Musique sur l’écran verrouillé](#musique-sur-lécran-verrouillé).** Changez de morceau,
  agrandissez la pochette ou suivez les paroles sans déverrouiller votre Mac.
- **Shuffle, repeat and volume.** Shuffle and repeat sit on either side of the controls and light
  up in the player's color when on. In Apple Music, a second click on repeat repeats just the song. The speaker on the right fills with the volume level: hover it to slide out a volume
  slider, or click it to mute.
- **One click to a playlist.** Your playlists are listed on the right. Click one to add the
  song; checkmarks show where it already is. Click a checked one to take it back out.
  Click a playlist's name instead to see its songs without adding anything.
  *Liked Songs* (Spotify) and *Favorite Songs* (Apple Music) are always at the top.
- **Search your playlists.** Click *Add to Playlist* at the top to search them by name. Press
  Return to add the song to the top match, or Esc to close the search.
- **Spotify contributions.** A GitHub-style graph of the last year: one square per day, greener
  the more songs you added to your playlists or liked. Click a day to see what you added.
- **Stays out of the way.** No Dock icon, never takes keyboard focus, and closes as soon as
  the pointer leaves. It uses almost no CPU while idle.

The motion follows Apple's fluid-interface principles. Springs can be interrupted mid-flight,
buttons respond on press rather than release, the pill grows out of the notch and returns into
it, and Reduce Motion is respected.

## Requirements

- macOS 15 or later. It looks best on a MacBook with a notch; on other displays it draws one.
- Swift 6.0 or later and the macOS 15 SDK to build: Xcode 16 or newer, or just its Command
  Line Tools (`xcode-select --install`). `scripts/build.sh` checks both and says what's missing.

## Install

```sh
git clone https://github.com/Ghalielouahdani/MusicNotch.git
cd MusicNotch
scripts/build.sh --install
```

`scripts/build.sh --run` builds into `build/` and launches from there instead.

The first time it runs, macOS asks whether MusicNotch may control Spotify or Music. Click
**OK**. If you declined, turn it back on in **System Settings › Privacy & Security › Automation**.

## Musique sur l’écran verrouillé

Contrôlez Spotify ou Apple Music sans déverrouiller votre Mac. Si aucun morceau ne joue
au moment du verrouillage, votre écran habituel reste visible.

<p align="center">
  <img src="docs/lock-screen.png" width="760" alt="Vue plein écran avec l’heure en haut, la pochette et les commandes à gauche, et les paroles synchronisées à droite">
</p>

### Activer les commandes

1. Lancez un morceau dans Spotify ou Apple Music.
2. Dans la barre des menus, ouvrez **♪ → Settings…** et activez **Lecteur sur l’écran verrouillé**.
3. Cliquez sur **Aperçu** pour essayer les commandes ou appuyez sur **Contrôle + Commande + Q**
   pour verrouiller votre Mac.

### Passer du mini-lecteur au plein écran

Cliquez sur la pochette pour l’agrandir. Un dégradé aux couleurs de l’album remplit l’écran
et l’heure reste visible en haut. Cliquez à nouveau sur la pochette pour revenir au mini-lecteur.

| Action | Commande |
| --- | --- |
| Changer de morceau | Les boutons Précédent et Suivant |
| Mettre en pause ou reprendre la lecture | Le bouton central |
| Avancer ou reculer dans le morceau | La barre de progression, par clic ou glissement |
| Couper ou rétablir le son | L’icône du haut-parleur |
| Afficher ou masquer les paroles | L’icône en forme de bulle |

### Afficher les paroles dès le verrouillage

Dans le menu **♪**, choisissez **Plein écran avec paroles au prochain verrouillage**.
L’option se désactive après utilisation. Les paroles s’affichent à côté de la pochette
et défilent au rythme de la musique lorsqu’une version synchronisée est disponible.

Vous pouvez aussi cliquer sur la pochette dans l’encoche pour ouvrir cette vue immédiatement
et la retrouver au prochain verrouillage. Un clic sur le titre ouvre Spotify ou Apple Music.

Pour revenir à l’écran de déverrouillage de macOS, déplacez le pointeur vers le bas de l’écran,
au centre, ou commencez à taper au clavier. Votre fond d’écran reste inchangé.

> **Confidentialité** — Cette fonction est désactivée par défaut. Une fois activée, toute
> personne devant le Mac verrouillé peut voir le morceau et contrôler la lecture.
> Pour obtenir les paroles, MusicNotch transmet à [LRCLIB](https://lrclib.net) le titre,
> le nom de l’artiste, l’album et, si elle est connue, la durée du morceau.

<details>
<summary>Compatibilité avec macOS</summary>

Une session utilisateur doit être ouverte. L’affichage repose sur des API privées de SkyLight
qui peuvent évoluer avec macOS. Pour réduire le lecteur, MusicNotch mesure le temps écoulé
depuis la dernière frappe sans lire les touches utilisées.

</details>

## Apple Music

No setup. Playlists, the "already in this playlist" checks, adding and removing all go through
Music's own scripting support. A song streamed from Apple Music is added to your library first
when Music requires that.

## Spotify

Now playing, playback controls, shuffle, repeat and volume work right away. Seeing your playlists and
adding songs to them takes one extra step, because Spotify only shares playlists with apps
registered on its developer site. It's free, takes about two minutes, and you only do it once:

1. Open the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard), log in, and
   click **Create app**. Any name and description will do.
2. Under **Redirect URIs**, paste `http://127.0.0.1:47823/callback`. Tick **Web API**, then save.
3. Copy the app's **Client ID** into MusicNotch Settings (gear in the notch, or ♪ in the menu
   bar) and click **Connect Spotify**.

Spotify asks for Premium on the account that owns the developer app.

<details>
<summary>Privacy and details</summary>

- Login uses the Authorization Code flow with PKCE. There's no client secret, the browser
  redirect is caught by a listener bound to `127.0.0.1` only, and tokens stay in your Keychain.
- Playlists you start from the notch play through Spotify Connect, so the Spotify window stays
  where it is. If you connected before this was added, click **Reconnect** in Settings once.
- Spotify has no "is this song in that playlist" endpoint, so MusicNotch caches each playlist's
  track list in `~/Library/Caches/com.ghalielouahdani.MusicNotch/` and re-fetches a playlist
  only when it changes.

</details>

## Spotify contributions

<p align="center">
  <img src="docs/contributions.png" alt="Spotify Contributions window: a year of days as green squares, streak stats, and the songs added on the selected day" width="760">
</p>

Open it from **Spotify Contributions…** in the menu bar, or **Contributions…** in Settings once
Spotify is connected. Each square is a day, and its shade grows with what you did that day:

- songs you added to your playlists, using the date Spotify records for each one. In
  collaborative playlists, only the songs you added count;
- songs you liked;
- playlists you created. Spotify doesn't share creation dates, so this is the day of the
  playlist's first song.

Hover a square to see its count, click it to list the songs. The switch at the top shows
playlists and Liked Songs together or apart. Spotify keeps no record of songs you removed, and
songs added before about 2014 often have no date, so those don't appear. Each playlist is cached
in `~/Library/Caches/com.ghalielouahdani.MusicNotch/` and re-read only when it changes.

## How it works

| Folder | What's inside |
| --- | --- |
| `Sources/MusicNotch/Notch` | The floating panel, hover tracking, the notch shape and every notch view |
| `Sources/MusicNotch/Media` | Spotify and Music notifications, AppleScript controls and live playback updates |
| `Sources/MusicNotch/Sleep` | Gestion du verrouillage et du réveil, vues du lecteur et placement des fenêtres avec SkyLight |
| `Sources/MusicNotch/Playlists` | A shared playlist interface and the Apple Music implementation |
| `Sources/MusicNotch/Spotify` | PKCE login, loopback listener, Keychain, Web API client, playlist index |
| `Sources/MusicNotch/Contributions` | Spotify activity from playlist and Liked Songs dates, the yearly grid and its window |
| `Sources/MusicNotch/App` | Entry point, settings window, snapshot renderer |

Useful flags while hacking on it:

```sh
build/MusicNotch.app/Contents/MacOS/MusicNotch --snapshot /tmp/shots   # render notch, lock screen and contributions previews to PNG
build/MusicNotch.app/Contents/MacOS/MusicNotch --check-scripts         # compile every AppleScript, run none
build/MusicNotch.app/Contents/MacOS/MusicNotch --pin-open              # keep the notch open
/usr/bin/log stream --predicate 'subsystem == "com.ghalielouahdani.MusicNotch"' --level info
```

`scripts/make-icon.swift` draws the logo and app icon from code.

`scripts/build.sh` calls `swiftc` directly rather than `swift build`, because some Command Line
Tools installs ship a broken package-manifest library. `Package.swift` still works in Xcode.
The script signs with your Apple Development certificate if you have one, which keeps macOS
permissions across rebuilds; otherwise it signs ad hoc.

## Credits

Inspired by [boring.notch](https://github.com/TheBoredTeam/boring.notch). MusicNotch is a separate,
from-scratch app focused on getting songs into playlists.

Le placement des fenêtres sur l’écran verrouillé s’appuie sur les API de SkyLight décrites dans [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow).
