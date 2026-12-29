import 'package:echoglass/glass.dart';
import 'package:echoglass/lrc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('line LRC interpolates words and letters', () {
    final lyrics = parseLrc(
      '[00:01.00]Hello brave world\n[00:05.00]Next line',
      trackDuration: const Duration(seconds: 9),
    );
    expect(lyrics.synced, isTrue);
    expect(lyrics.lines.length, 2);
    final line = lyrics.lines.first;
    expect(line.words.length, 3);
    expect(line.words.first.start, const Duration(seconds: 1));
    // letters are strictly increasing inside a word
    final w = line.words.first;
    expect(w.letterStart(0) < w.letterStart(1), isTrue);
    expect(w.letterEnd(4), w.end);
    expect(lyrics.lineIndexAt(const Duration(seconds: 3)), 0);
    expect(lyrics.lineIndexAt(const Duration(seconds: 6)), 1);
  });

  test('enhanced word timestamps are honored', () {
    final lyrics = parseLrc(
      '[00:10.00]<00:10.00>Every <00:10.60>letter <00:11.20>counts',
    );
    final words = lyrics.lines.first.words;
    expect(words[1].start, const Duration(milliseconds: 10600));
    expect(words[2].start, const Duration(milliseconds: 11200));
  });

  test('demo lyrics parse and cover the demo track', () {
    final lyrics = parseLrc(
      demoLyricsLrc,
      trackDuration: const Duration(seconds: 36),
    );
    expect(lyrics.lines.length, 9);
    expect(lyrics.lines.last.start, const Duration(milliseconds: 32500));
  });

  test('glass presets are exactly Shawon list and scale monotonically', () {
    expect(GlassSettings.presets, [5, 10, 13, 14, 15, 16, 18, 90, 100]);
    final g = GlassSettings();
    g.setPercent(5);
    final lowBlur = g.blurSigma;
    final lowTint = g.tintAlpha;
    g.setPercent(100);
    expect(g.blurSigma > lowBlur, isTrue);
    expect(
      g.tintAlpha < lowTint,
      isTrue,
    ); // higher % = more frost, less dark veil
    expect(
      g.frostAlpha,
      lessThanOrEqualTo(0.08),
    ); // frost is blur, not white paint (ash)
    g.setEnabled(false);
    expect(g.blurSigma, 0);
  });

  test('glass is transparent, no ash fill, at every preset', () {
    final g = GlassSettings();
    for (final preset in GlassSettings.presets) {
      g.setPercent(preset);
      // Dark translucent veil, never opaque, never invisible.
      expect(
        g.tintAlpha,
        lessThanOrEqualTo(0.45),
        reason: 'preset $preset: dark veil',
      );
      expect(
        g.tintAlpha,
        greaterThanOrEqualTo(0.02),
        reason: 'preset $preset: dark glass',
      );
      // Frost blur bounded; colour recognisable, text melted.
      expect(g.blurSigma, lessThanOrEqualTo(28), reason: 'preset $preset');
      expect(
        g.lensFillAlpha,
        lessThanOrEqualTo(0.55),
        reason: 'preset $preset: total lens fill, no ash slab',
      );
    }
    g.setPercent(5); // clear LIQUID interior (v1.1.2)
    // Liquid is clearer than frosted but still melts background text
    // — never a zoomed readable copy under the pill.
    expect(g.blurSigma, greaterThan(6));
    expect(g.blurSigma, lessThan(10)); // displacement-first, blur second
    // Frosted style is the matte one, at any percent.
    expect(g.frostedBlurSigma, greaterThan(14));
    expect(g.frostAlpha, lessThan(0.01));
    g.setPercent(100); // frosted
    expect(g.blurSigma, greaterThan(24)); // frosted = strong diffusion
    // Uniform subtle outline, no white-to-ash gradient stroke.
    expect(glassOutlineAlpha(g.t), inInclusiveRange(0.4, 0.5));
  });
}
