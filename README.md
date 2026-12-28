<div align="center">

<img src="assets/icon.png" width="128" alt="EchoGlass icon" />

# EchoGlass

### Your music. Pure black. Liquid glass. Every letter in sync.

An offline Android music player with Material 3 / Material You theming, an
AMOLED true-black base, liquid-glass surfaces you can dial from 5% to 100%,
and karaoke lyrics that light up **letter by letter** — tap any letter and the
song jumps straight there.

[![Latest release](https://img.shields.io/github/v/release/MehrabShawon/EchoGlass?label=latest&color=22D3EE)](https://github.com/MehrabShawon/EchoGlass/releases/latest)
[![Platform](https://img.shields.io/badge/platform-Android-34D399)](#install)
[![Offline](https://img.shields.io/badge/100%25-offline-A78BFA)](#privacy)
[![License](https://img.shields.io/badge/license-MIT-F472B6)](LICENSE)

**[⬇ Download the latest APK](https://github.com/MehrabShawon/EchoGlass/releases/latest)**

</div>

---

## Screenshots

| Library | Now Playing | Letter-synced lyrics | Liquid glass settings |
|---|---|---|---|
| ![Library](docs/screenshots/library-phone.png) | ![Now Playing](docs/screenshots/now-playing-phone.png) | ![Lyrics](docs/screenshots/lyrics-phone.png) | ![Settings](docs/screenshots/settings-phone.png) |

| Tablet / foldable two-pane |
|---|
| ![Tablet](docs/screenshots/library-tablet.png) |

> Screenshots are rendered from the app's own UI. EchoGlass has not yet been
> device-tested on the maintainer's phone — see [Status](#status) below.

## Highlights

### 🎤 Letter-synced karaoke lyrics
- Every **letter** fills with a popped gradient exactly when it is sung.
- **Tap any letter or word** to seek there instantly — no scrubbing guesswork.
- Current line is large and glowing; surrounding lines dim, shrink and blur.
- Smooth auto-scroll keeps the singing line centered; scroll away freely and
  it glides back.
- Reads sidecar `.lrc` files (same name as the song), enhanced word-timestamp
  LRC, and lyrics embedded in MP3 tags (ID3 USLT). No lyrics? Pick an `.lrc`
  file manually.
- A **built-in demo track** with perfectly synced lyrics is included, so you
  can feel the letter-sync the second you install — no files needed.
- Lyrics are driven directly by the player's position stream, so they cannot
  drift after seeks, pauses or track changes.

### 🫧 Liquid glass, your percentage
- Real liquid glass (v1.0.9, no ash): transparent lenses (fill alpha ~0.02, black scrim only, no grey/white wash, no sheen band) over a rich seed-colour field; cards deep scheme-tinted near-black, never ash grey. (v1.0.6 backdrop:) glass over plain black reads as grey
  shapes, so the backdrop is a rich seed-colour field — deep saturated
  gradient plus large soft primary/tertiary/secondary orbs, visible in
  the gaps between cards. Floating elements (mini-player pill, search,
  header buttons) are near-clear NEUTRAL lenses (fill alpha ~0.02) with
  a fragment-shader refraction pass (`assets/shaders/liquid_glass.frag`:
  SDF edge bend, chromatic split, specular rim; Impeller, blur fallback)
  so colour and scrolling content visibly bend through them. The pill
  floats over full-height scrolling content — no solid strip behind it.
  Cards/rows stay deep tinted dark; accent colour lives on small
  elements (play/Lyrics buttons, icons). Solid MD3 colours, no icon
  gradients.
- **Motion (v1.0.5)**: Eclipse-2-style tab/page transitions (shared-axis
  fade-through with slide+scale, sliding pill indicator), staggered home
  card entrances, hero-like mini-player expand to the player, smooth
  lyrics line transitions. Transform/opacity only; respects reduced
  motion.
- **On/off toggle**, preset chips at exactly
  **5% · 10% · 13% · 14% · 15% · 16% · 18% · 90% · 100%**,
  plus a fine 0–100% slider.
- The percentage visibly scales blur, tint and shine everywhere, applies
  instantly, and is remembered across restarts.

### 🎨 Material You theme, AMOLED black (v1.0.2, glass rebuilt v1.0.9)
- The whole UI is built from a Material 3 `ColorScheme.fromSeed` — primary,
  containers, surfaces and outlines all follow one seed color. No fixed
  neon gradients. The base surface stays true `#000000` for OLED, with
  tonal containers above it.
- **Theme source** (Settings → Material You theme): **Wallpaper** (Android
  12+ dynamic color from your wallpaper), **Palette** (curated seed
  swatches), or **Song artwork** (dominant color extracted from the current
  thumbnail, updating per track). Wallpaper/artwork fall back to your
  palette seed when unavailable. Choice is remembered.
- Expressive corner radii, emphasized typography, and a regular seekbar —
  a line, the played part highlighted, a circle thumb. Tap to seek
  instantly; drag to scrub with live time labels.
- Songs without embedded art get a tonal container cover from the scheme.

### 🎧 A real offline library
- Scans your device with MediaStore. Tabs for **Home, Songs, Albums, Artists,
  Folders, Playlists**, with search across everything and six sort modes.
- Albums in grid or list. Favorites, recently played and most played on Home.
- Create, rename and delete playlists; add songs from any song menu.
- Song details (tags, folder, size, play count) one tap away.

### ▶️ Playback that keeps up
- Background playback with media notification and headset/Bluetooth buttons.
- Gapless queue, shuffle, repeat off/all/one, swipe artwork for next/previous.
- **Queue view** with drag reorder and swipe-to-remove, plus
  **multiple saved queues** — keep one for the gym, one for study, switch
  anytime.
- Sleep timer, playback speed and pitch, fade in/out on play and pause,
  resume position remembered per track.
- **Equalizer** with device presets, band sliders, bass boost, treble,
  3D virtualizer and loudness (Android audio effects).
- Animated spectrum bars and a glass mini-player with progress.

### ✨ Smart playlists, stats & tools (v1.0.1)
- **Smart playlists** computed locally: Recently Added, Most Played,
  On Repeat (last 30 days), Never Played, by decade and by genre — plus a
  **Daily Mix** seeded by what you actually play, refreshed every day.
- **Your Wrapped**: top songs/artists, minutes listened, current and
  longest streaks, with a shareable summary card. All from on-device play
  history; nothing leaves the phone.
- **Crossfade** 0–12s (volume blend across the gapless transition) and a
  gapless toggle in Settings. Note: this is a single-player fade blend,
  not a true two-player overlap.
- **Sleep timer fade-out**: volume ramps down over the final 30 seconds.
- **Lyrics timing offset** per song (±5s slider, remembered) and an
  in-app **LRC editor** — edits are stored inside EchoGlass only, your
  original files are never modified.
- **A-B repeat** and **playback bookmarks** on the now-playing screen.
- **M3U playlist import/export**, **duplicate finder** and
  **storage-by-folder** view (EchoGlass never deletes your files).
- **Volume normalization trim** (ReplayGain-style preamp; per-track RG
  tags are not read from files yet).
- **Home-screen widget** with title/artist and prev/play-pause/next.

### 📱 Every shape and size
- Small phones, large phones, tablets and foldables: adaptive layout with a
  two-pane library + now-playing view on wide screens, safe-area aware,
  tolerant of large text scaling.

## Install

1. Download `echoglass-vX.Y.Z.apk` from
   [Releases](https://github.com/MehrabShawon/EchoGlass/releases/latest).
2. Open it on your Android phone and allow installs from your browser/files
   app if asked.
3. Grant music access when EchoGlass asks — it only reads audio already on
   your device.
4. Press **Lyrics** on the demo track to see letter-sync immediately.

Requires Android 7.0+ (API 24+). No account, no ads, no internet needed.

## Privacy

EchoGlass is fully offline. It requests audio-library access to find and play
your songs, and notification/foreground-service permission for background
playback. It collects nothing and sends nothing anywhere.

## Tech stack

- **Flutter** (Material 3 Expressive UI) — one codebase, adaptive layouts
- **just_audio** + **audio_service** — gapless playback, media session,
  background notification
- **MediaStore** via a small Kotlin platform channel — library, artwork,
  sidecar/embedded lyrics
- **Android audiofx** — equalizer, bass boost, virtualizer, loudness
- **shared_preferences** — glass settings, favorites, playlists, queues,
  play counts, resume positions

## Inspiration

EchoGlass stands on the shoulders of great players, and borrows their best
ideas with credit:

- **Metrolist / Metro** — word-by-word synced lyrics, sleep timer, tempo and
  pitch, queue reordering, black theme
- **Gramophone** — Material 3 library, folder browsing, list/grid views,
  karaoke lyrics, dynamic color
- **Auxio** — rational library tabs, gapless playback, search, shuffle-first
  home
- **Retro Music** — AMOLED black with accent colors, colorful player
- **OuterTune / InnerTune** — expressive Material 3 player polish
- **Oto Music** — blurred-artwork backdrop, accent/highlight colors, fade
  in/out on pause, AMOLED theme, built-in equalizer
- **Musicolet** — multiple queues, folder browsing, embedded + LRC lyrics,
  headset controls
- **Poweramp** — bass/treble tone controls, deep equalizer, spectrum flair
- **AIMP** — speed/pitch control, playlist-first power features

## Roadmap

- True two-player crossfade overlap
- Tag editor (with backup-first file safety)
- Per-track ReplayGain tag reading
- Widget artwork
- Android Auto
- Visualizer styles, karaoke duet colors, share-lyrics card
- Online features are intentionally out of scope: EchoGlass stays
  100% offline.

## Status

EchoGlass is young (v1.0.9, following v1.0.6, v1.0.5, v1.0.4, v1.0.3, v1.0.2 and v1.0.1). The code passes
`flutter analyze` with no issues and all 44 unit tests pass (smart
playlists, stats, Daily Mix, duplicates, M3U, ReplayGain, LRC,
lyrics/glass, Material You theming). It still needs device testing —
especially wallpaper dynamic color, the home-screen widget and
crossfade. Reports from real phones are very
welcome in
[Issues](https://github.com/MehrabShawon/EchoGlass/issues).

## Screenshot previews

Every CI build renders screenshot previews (home + player controls at
glass 5% clear-liquid and 100% frosted) via `test/screenshot_test.dart`
and uploads them as the `echoglass-screenshots` workflow artifact
(`home-glass-005.png`, `home-glass-100.png`, `player-glass-005.png`,
`player-glass-100.png`). They are previews to eyeball, not golden
comparisons, so they never fail a build over a deliberate visual change.
Locally: `flutter test test/screenshot_test.dart` writes the same PNGs
to `build/screenshots/`. The test renderer has no refraction shader, so
lens surfaces show the blur fallback; the on-device screenshot remains
the verdict on liquid glass.

## Contributing

Issues and pull requests are welcome. Please keep the standing priorities:
**1) quality and usefulness, 2) smoothness, 3) size** — never trade quality
for a smaller APK.

## License

[MIT](LICENSE) © Mehrab Hossan Shawon

<div align="center">

*EchoGlass — hear the glass, see every letter.*

</div>
