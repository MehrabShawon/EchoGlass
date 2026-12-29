import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// Where the Material 3 seed color comes from.
enum ThemeSource { wallpaper, palette, artwork }

extension ThemeSourceX on ThemeSource {
  String get prefValue => name;
  String get label => switch (this) {
    ThemeSource.wallpaper => 'Wallpaper',
    ThemeSource.palette => 'Palette',
    ThemeSource.artwork => 'Song artwork',
  };
  String get description => switch (this) {
    ThemeSource.wallpaper =>
      'Material You dynamic color from your wallpaper (Android 12+).',
    ThemeSource.palette => 'Pick a seed color; the whole theme follows.',
    ThemeSource.artwork =>
      'Theme follows the current song thumbnail, track by track.',
  };
  static ThemeSource fromPref(String? v) => ThemeSource.values.firstWhere(
    (e) => e.name == v,
    orElse: () => ThemeSource.wallpaper,
  );
}

class PaletteSeed {
  final String name;
  final Color color;
  const PaletteSeed(this.name, this.color);
}

/// Curated Material You style seed colors. These are *seeds* — the full
/// tonal ColorScheme is generated from them, so no raw neon is ever painted
/// directly on surfaces.
const paletteSeeds = <PaletteSeed>[
  PaletteSeed('Indigo', Color(0xFF5B6CFF)),
  PaletteSeed('Teal', Color(0xFF0E9594)),
  PaletteSeed('Forest', Color(0xFF3E7C4F)),
  PaletteSeed('Rose', Color(0xFFC24B6D)),
  PaletteSeed('Amber', Color(0xFFB7791F)),
  PaletteSeed('Violet', Color(0xFF7C5CBF)),
  PaletteSeed('Sky', Color(0xFF2E7FC2)),
  PaletteSeed('Coral', Color(0xFFC75B39)),
  PaletteSeed('Slate', Color(0xFF5A6B7C)),
  PaletteSeed('Mint', Color(0xFF2E9E7B)),
  // Retro Music Player inspiration (build 6, secondary): warm/cool
  // retro theme seeds, solid MD3 colour from the seed as always.
  PaletteSeed('Retro Sunset', Color(0xFFD96C33)),
  PaletteSeed('Retro Teal', Color(0xFF1F7A72)),
  // Rhythm inspiration (build 7, secondary): vivid MD3 identity seed.
  PaletteSeed('Rhythm', Color(0xFF7C4DFF)),
];

/// Material 3 dark scheme from a seed, tuned for AMOLED: the base surface is
/// true black, while containers keep the scheme's tonal steps so hierarchy
/// still reads. Everything else (primary, containers, outlines) comes from
/// ColorScheme.fromSeed — no hardcoded accent pairs.
Color _deep(Color seed, double lightness) =>
    HSLColor.fromColor(seed)
        .withSaturation(0.42)
        .withLightness(lightness)
        .toColor();

ColorScheme schemeFromSeed(Color seed) {
  final base = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: Brightness.dark,
    dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
  );
  return base.copyWith(
    surface: Colors.black,
    surfaceDim: Colors.black,
    // Keep tonal containers but pull them toward black for AMOLED depth.
    surfaceContainerLowest: Colors.black,
    // Neutral tonal containers — accent lives on small elements only.
    // Deep scheme-tinted dark tones — no ash grey containers.
    surfaceContainerLow: _deep(seed, 0.035),
    surfaceContainer: _deep(seed, 0.05),
    surfaceContainerHigh: _deep(seed, 0.07),
    surfaceContainerHighest: _deep(seed, 0.095),
    secondaryContainer: _deep(seed, 0.13),
    onSecondaryContainer: Colors.white,
  );
}

/// Dominant, theme-worthy color from raw RGBA pixels (row-major, 4 bytes/px).
/// Quantizes into buckets, weights saturated mid-tone pixels highest, and
/// averages the winning bucket. Returns null for empty/gray/black art so the
/// caller can fall back to the palette seed.
Color? dominantColorFromRgba(Uint8List rgba) {
  if (rgba.length < 4) return null;
  final buckets = <int, _Bucket>{};
  final pixels = rgba.length ~/ 4;
  // Sample at most ~4096 pixels.
  final step = (pixels / 4096).ceil().clamp(1, 1 << 30);
  for (var i = 0; i < pixels; i += step) {
    final o = i * 4;
    final r = rgba[o], g = rgba[o + 1], b = rgba[o + 2], a = rgba[o + 3];
    if (a < 128) continue;
    final maxC = [r, g, b].reduce((x, y) => x > y ? x : y);
    final minC = [r, g, b].reduce((x, y) => x < y ? x : y);
    final lightness = (maxC + minC) / 510.0;
    if (lightness < 0.06 || lightness > 0.96) continue; // near black/white
    final saturation = maxC == minC
        ? 0.0
        : (maxC - minC) / (255 - (maxC + minC - 255).abs());
    if (saturation < 0.12) continue; // gray carries no theme
    final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    final bucket = buckets.putIfAbsent(key, _Bucket.new);
    final weight = 0.35 + saturation; // vivid pixels vote louder
    bucket
      ..weight += weight
      ..r += r * weight
      ..g += g * weight
      ..b += b * weight;
  }
  if (buckets.isEmpty) return null;
  final best = buckets.values.reduce((x, y) => x.weight >= y.weight ? x : y);
  return Color.fromARGB(
    255,
    (best.r / best.weight).round().clamp(0, 255),
    (best.g / best.weight).round().clamp(0, 255),
    (best.b / best.weight).round().clamp(0, 255),
  );
}

class _Bucket {
  double weight = 0, r = 0, g = 0, b = 0;
}

/// Decode artwork bytes small and extract its dominant color. Pure Dart +
/// dart:ui codec, no extra dependency.
Future<Color?> dominantColorFromImageBytes(Uint8List bytes) async {
  if (bytes.isEmpty) return null;
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 48);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    return dominantColorFromRgba(data.buffer.asUint8List());
  } catch (_) {
    return null;
  }
}
