# Orbital

Offline music player (formerly EchoGlass, renamed Orbital
2026-12-30) rebuilt from scratch around one thing: **proper
liquid glass**.

## Liquid glass

The glass optics are a faithful translation of the Morphe liquid-glass
shader (MorpheApp/morphe-patches, GPL-3.0) from Android AGSL to
Flutter GLSL — same SDF geometry, Snell refraction (IOR ~1.5),
Cauchy per-channel dispersion, Schlick Fresnel, gloss, adaptive dark
tint, selected-tab white zoom lens, and parameter values (blur 0,
refraction shift ~19dp, bevel band min(44% height, 30.8dp),
dispersion, vibrance 124%).

Like Morphe, the shader samples a recorded backdrop: we capture the
content behind each glass surface (region + margin) and refract that
image in a regular fragment shader. This runs on every Android
GPU/renderer — unlike `ImageFilter.shader` backdrop filters, which
silently did not run on the target device in v1.x and left a
transparent pill.

Glass proof: `test/glass_proof_test.dart` renders the real shader
over marker bars and measures rim displacement in pixels
(left 9.7px, right 3.7px, interior 0.2px at proof time).

## Features

- 100% offline library from MediaStore (songs/albums/artists)
- Playback with queue, shuffle, repeat, speed, background audio +
  media notification (just_audio + audio_service)
- **Per-song theme**: artwork colour morphs the whole app —
  background shapes, surfaces, glass tint — with animated transitions
- One liquid-glass navigation pill (customizable sections,
  long-press to edit), floating now-playing glass circle
- Search + sorting, playlists, favorites, letter-synced karaoke lyrics (sidecar `.lrc`, embedded ID3 USLT, editor + per-song timing offset)
- Glass intensity 5% clear liquid → 100% frosted

Package `com.shawon.echoglass`, signed arm64 releases via GitHub
Actions with the permanent signing key (updates install over EchoGlass v1.x/v2.x).

Version scheme (Maximoff, 2026-12-30): Orbital starts at 1.0.0, then 1.0.1, 1.0.2, … incrementing the last number each release (versionCode keeps increasing for install-over).

Current release: **1.0.1** — cleaner Liquid Glass backdrop, centred
player with aligned glass controls, Studio always in the header,
Folders/Genres, resume playback, butter-smooth letter-synced lyrics,
adaptive navigation rail with full-width content. (Built as 1.0.2+28
internally, renamed to 1.0.1+28 before publishing so only one release
ships; next release is 1.0.2.)
