import 'package:material_ui/material_ui.dart';

import 'models.dart';

/// Playlist identity (v1.1.7, Booming Music inspiration): every playlist
/// can carry its own description and a cover colour set. The cover is a
/// 2x2 mosaic of the first songs' artwork over four solid, saturated
/// colour quadrants — no gradients, no downloaded art, fully offline.
/// Booming Music (GPL-3.0) inspired the idea only; this is EchoGlass's
/// own implementation and artwork.
class PlaylistCoverPreset {
  final String name;

  /// Four solid quadrant colours, clockwise from top-left.
  final List<Color> quadrants;
  const PlaylistCoverPreset(this.name, this.quadrants);

  Color get lead => quadrants.first;
}

const playlistCoverPresets = <PlaylistCoverPreset>[
  PlaylistCoverPreset('Booming Violet', [
    Color(0xFF6C3CE9),
    Color(0xFFE93C8A),
    Color(0xFF1FB6A6),
    Color(0xFFFFB020),
  ]),
  PlaylistCoverPreset('Sunset Blocks', [
    Color(0xFFE4572E),
    Color(0xFFF2A03D),
    Color(0xFFC62F5D),
    Color(0xFF5B2EE5),
  ]),
  PlaylistCoverPreset('Lagoon', [
    Color(0xFF0E9594),
    Color(0xFF2E7FC2),
    Color(0xFF2E9E7B),
    Color(0xFF7C5CBF),
  ]),
  PlaylistCoverPreset('Berry', [
    Color(0xFFC24B6D),
    Color(0xFFB01E72),
    Color(0xFFE4572E),
    Color(0xFF1F8A4C),
  ]),
  PlaylistCoverPreset('Citrus', [
    Color(0xFFB7791F),
    Color(0xFF7A9E1F),
    Color(0xFFE4572E),
    Color(0xFF0E9594),
  ]),
  PlaylistCoverPreset('Indigo Pop', [
    Color(0xFF5B6CFF),
    Color(0xFF00A8A8),
    Color(0xFFFF5D8F),
    Color(0xFFFFC24B),
  ]),
  PlaylistCoverPreset('Forest Signal', [
    Color(0xFF1F7A4D),
    Color(0xFFB7791F),
    Color(0xFF2E7FC2),
    Color(0xFFC62F5D),
  ]),
  PlaylistCoverPreset('Coral Reef', [
    Color(0xFFC75B39),
    Color(0xFF1FB6A6),
    Color(0xFF6C3CE9),
    Color(0xFFF2A03D),
  ]),
];

/// Effective preset for a playlist: an explicit [coverIndex] wins;
/// -1 (auto, including playlists saved before v1.1.7) derives a stable
/// preset from the name so old playlists gain colour with no migration.
int effectiveCoverIndex(String name, int coverIndex) {
  if (coverIndex >= 0 && coverIndex < playlistCoverPresets.length) {
    return coverIndex;
  }
  var hash = 0;
  for (final unit in name.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return hash % playlistCoverPresets.length;
}

PlaylistCoverPreset coverPresetFor(Playlist p) =>
    playlistCoverPresets[effectiveCoverIndex(p.name, p.coverIndex)];

/// Descriptions are short identity lines, not notes: trimmed, internal
/// whitespace collapsed, capped so cards stay symmetrical.
String normalizePlaylistDescription(String raw) {
  final collapsed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (collapsed.length <= 120) return collapsed;
  return collapsed.substring(0, 120).trimRight();
}

Duration playlistTotalDuration(List<Song> songs) =>
    Duration(milliseconds: songs.fold(0, (sum, s) => sum + s.durationMs));

/// "12 songs • 48 min" / "3 songs • 1 h 5 min" / "No songs yet".
String playlistMetaLabel(List<Song> songs) {
  if (songs.isEmpty) return 'No songs yet';
  final total = playlistTotalDuration(songs);
  final count = songs.length == 1 ? '1 song' : '${songs.length} songs';
  if (total.inMinutes < 1) return '$count • under a minute';
  if (total.inHours < 1) return '$count • ${total.inMinutes} min';
  final rest = total.inMinutes.remainder(60);
  return rest == 0
      ? '$count • ${total.inHours} h'
      : '$count • ${total.inHours} h $rest min';
}
