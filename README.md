# Orbital

Offline music player — built around one thing: **proper
liquid glass**.

## Liquid glass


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
