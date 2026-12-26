import 'dart:typed_data';

import 'package:echoglass/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Uint8List rgba(List<(int, int, int)> pixels) {
  final out = Uint8List(pixels.length * 4);
  for (var i = 0; i < pixels.length; i++) {
    out[i * 4] = pixels[i].$1;
    out[i * 4 + 1] = pixels[i].$2;
    out[i * 4 + 2] = pixels[i].$3;
    out[i * 4 + 3] = 255;
  }
  return out;
}

void main() {
  group('schemeFromSeed', () {
    test('AMOLED true-black surface, tonal containers above it', () {
      final s = schemeFromSeed(const Color(0xFF5B6CFF));
      expect(s.surface, Colors.black);
      expect(s.surfaceContainerLowest, Colors.black);
      expect(s.surfaceContainer, isNot(Colors.black));
      expect(s.brightness, Brightness.dark);
    });

    test('different seeds produce different primaries', () {
      final a = schemeFromSeed(paletteSeeds[0].color);
      final b = schemeFromSeed(paletteSeeds[3].color);
      expect(a.primary, isNot(b.primary));
    });

    test('every palette seed yields a usable dark scheme', () {
      for (final seed in paletteSeeds) {
        final s = schemeFromSeed(seed.color);
        expect(s.primary, isNot(s.surface), reason: seed.name);
        expect(
          s.onPrimaryContainer,
          isNot(s.primaryContainer),
          reason: seed.name,
        );
      }
    });
  });

  group('ThemeSource persistence values', () {
    test('round-trips through pref strings', () {
      for (final source in ThemeSource.values) {
        expect(ThemeSourceX.fromPref(source.prefValue), source);
      }
    });

    test('unknown/missing value defaults to wallpaper', () {
      expect(ThemeSourceX.fromPref(null), ThemeSource.wallpaper);
      expect(ThemeSourceX.fromPref('bogus'), ThemeSource.wallpaper);
    });
  });

  group('dominantColorFromRgba', () {
    test('picks the dominant vivid color', () {
      final pixels = <(int, int, int)>[
        for (var i = 0; i < 80; i++) (200, 40, 60), // red-ish
        for (var i = 0; i < 20; i++) (40, 80, 200), // blue-ish
      ];
      final color = dominantColorFromRgba(rgba(pixels))!;
      expect(color.r, greaterThan(color.b));
    });

    test('saturated minority can outweigh dull majority', () {
      final pixels = <(int, int, int)>[
        for (var i = 0; i < 60; i++) (110, 100, 95), // dull warm gray
        for (var i = 0; i < 40; i++) (20, 180, 120), // vivid green
      ];
      final color = dominantColorFromRgba(rgba(pixels))!;
      expect(color.g, greaterThan(color.r));
    });

    test('gray/black/white art returns null for palette fallback', () {
      expect(
        dominantColorFromRgba(
          rgba([(128, 128, 128), (10, 10, 10), (250, 250, 250)]),
        ),
        isNull,
      );
      expect(dominantColorFromRgba(Uint8List(0)), isNull);
    });
  });
}
