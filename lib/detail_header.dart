import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'models.dart';

/// Colour-header detail pages (v1.1.8, Phonograph Plus inspiration):
/// album / artist / folder / genre pages open with a solid saturated
/// colour band derived from the artwork (or a stable per-title colour
/// when the artwork carries none), large centred artwork, and floating
/// liquid-glass play/shuffle actions overlapping the band's edge so
/// saturated colour passes behind the glass. Phonograph Plus
/// (GPL-3.0) inspired the classic colour-header idea only; this is
/// EchoGlass's own implementation — no code or assets copied, no
/// network, artwork stays the embedded local art.
enum GroupKind { album, artist, folder, genre, generic }

extension GroupKindLabel on GroupKind {
  /// Small caps label shown in the header chip.
  String get headerLabel => switch (this) {
    GroupKind.album => 'ALBUM',
    GroupKind.artist => 'ARTIST',
    GroupKind.folder => 'FOLDER',
    GroupKind.genre => 'GENRE',
    GroupKind.generic => 'COLLECTION',
  };
}

/// WCAG contrast ratio between two opaque colours (1.0–21.0).
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// Stable hue (0–359) from a title, so the same album/artist always
/// gets the same header colour even with grey or missing artwork.
double titleHue(String title) {
  var hash = 0;
  for (final unit in title.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return (hash % 360).toDouble();
}

/// Seed colour for a detail header when no artwork colour is known:
/// the scheme primary hue-rotated by the title, so neighbouring
/// albums/artists get distinct solid colours instead of one flat tint.
Color fallbackDetailSeed(Color schemePrimary, String title) {
  final base = HSLColor.fromColor(schemePrimary);
  return base
      .withHue((base.hue + titleHue(title)) % 360)
      .withSaturation(0.72)
      .withLightness(0.46)
      .toColor();
}

/// The solid header band colour derived from [seed] (artwork dominant
/// colour or [fallbackDetailSeed]).
///
/// Rules, all tested:
///  * SOLID and saturated — saturation is lifted into a vivid band,
///    never a grey/ash wash, never a gradient.
///  * Light artwork colours (pale yellow, white, pastel pink) are
///    DARKENED step by step until white header text clears WCAG AA
///    (contrast >= 4.5), so the title stays readable on every band.
///  * A near-grey seed carries no hue worth keeping, so the hue comes
///    from [title] instead — the band is still a unique colour.
Color detailBandColor(Color seed, {required String title}) {
  final hsl = HSLColor.fromColor(seed);
  final hue = hsl.saturation < 0.16 ? titleHue(title) : hsl.hue;
  final saturation = hsl.saturation.clamp(0.58, 0.88);
  var lightness = hsl.lightness.clamp(0.30, 0.44);
  var band = HSLColor.fromAHSL(1, hue, saturation, lightness).toColor();
  // Darken light bands (yellow/cyan/pastel hues read far brighter at
  // the same HSL lightness) until white text is AA-readable.
  while (contrastRatio(band, Colors.white) < 4.5 && lightness > 0.16) {
    lightness -= 0.02;
    band = HSLColor.fromAHSL(1, hue, saturation, lightness).toColor();
  }
  return band;
}

/// Solid chip colour that sits ON the band (kind label, song count,
/// total time): the band hue taken darker, still saturated, white
/// text on it clears AA by construction (darker than the band).
Color detailChipColor(Color band) {
  final hsl = HSLColor.fromColor(band);
  return hsl.withLightness((hsl.lightness * 0.68).clamp(0.10, 0.30)).toColor();
}

/// Subtitle line under the header title, Phonograph-style:
/// album → artist (plus year when the tracks agree on one),
/// artist → album count, folder → full folder path when it adds
/// information beyond the title, genre → plain tag note.
/// Null when there is nothing honest to add.
String? detailSubtitle(GroupKind kind, String title, List<Song> songs) {
  if (songs.isEmpty) return null;
  switch (kind) {
    case GroupKind.album:
      final artist = _mostCommon(songs.map((s) => s.artist));
      final year = _mostCommon(
        songs.where((s) => s.year > 0).map((s) => '${s.year}'),
      );
      if (artist == null) return year;
      return year == null ? artist : '$artist • $year';
    case GroupKind.artist:
      final albums = songs.map((s) => s.album).toSet().length;
      return albums == 1 ? '1 album' : '$albums albums';
    case GroupKind.folder:
      final folder = _mostCommon(songs.map((s) => s.folder));
      if (folder == null || folder.isEmpty || folder == title) return null;
      return folder;
    case GroupKind.genre:
      return 'Genre from your file tags';
    case GroupKind.generic:
      return null;
  }
}

String? _mostCommon(Iterable<String> values) {
  final counts = <String, int>{};
  for (final v in values) {
    if (v.isEmpty) continue;
    counts[v] = (counts[v] ?? 0) + 1;
  }
  if (counts.isEmpty) return null;
  return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

/// "12 songs" / "1 song" chip text.
String detailCountLabel(List<Song> songs) =>
    songs.length == 1 ? '1 song' : '${songs.length} songs';

/// "48 min" / "1 h 5 min" / "under a minute" chip text.
String detailDurationLabel(List<Song> songs) {
  final total = Duration(
    milliseconds: songs.fold(0, (sum, s) => sum + s.durationMs),
  );
  if (total.inMinutes < 1) return 'under a minute';
  if (total.inHours < 1) return '${total.inMinutes} min';
  final rest = total.inMinutes.remainder(60);
  return rest == 0 ? '${total.inHours} h' : '${total.inHours} h $rest min';
}
