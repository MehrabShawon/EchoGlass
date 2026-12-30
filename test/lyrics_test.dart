import 'package:echoglass/lrc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LRC engine (ported from EchoGlass)', () {
    test('metadata tags skipped, lines sorted, multi-timestamp expanded', () {
      final l = parseLrc(
        '[ti:Title]\n[ar:Artist]\n[00:03.00]World\n[00:01.50][00:05.00]Hello',
        trackDuration: const Duration(seconds: 10),
      );
      expect(l.synced, isTrue);
      expect(l.lines.map((e) => e.text), ['Hello', 'World', 'Hello']);
      expect(l.lines.first.start.inMilliseconds, 1500);
    });

    test('enhanced word tags give per-word timing, stripped from text', () {
      final l = parseLrc(
        '[00:01.00]<00:01.00>Hello <00:02.00>brave <00:03.00>world',
        trackDuration: const Duration(seconds: 6),
      );
      final words = l.lines.single.words;
      expect(words.map((w) => w.text), ['Hello', 'brave', 'world']);
      expect(words[1].start.inSeconds, 2);
      expect(l.lines.single.text, 'Hello brave world');
    });

    test('proportional word + letter timing without word tags', () {
      final l = parseLrc('[00:00.00]aa bbbb',
          trackDuration: const Duration(seconds: 7));
      final words = l.lines.single.words;
      // weights 3 and 5 of 8 over a 7s span
      expect(words[0].end.inMilliseconds, 2625);
      expect(words[1].start.inMilliseconds, 2625);
      // letters share the word duration evenly
      expect(words[1].letterStart(2).inMilliseconds, 4812);
      expect(words[1].letterEnd(3).inMilliseconds, 7000);
    });

    test('lineIndexAt and long-gap cap', () {
      final l = parseLrc('[00:01.00]One\n[00:30.00]Two',
          trackDuration: const Duration(seconds: 40));
      expect(l.lineIndexAt(const Duration(milliseconds: 500)), -1);
      expect(l.lineIndexAt(const Duration(seconds: 5)), 0);
      expect(l.lineIndexAt(const Duration(seconds: 31)), 1);
      // first line interpolation capped at start+8s, not crawling to 30s
      expect(l.lines.first.end.inSeconds, 9);
    });

    test('plain text is unsynced, metadata-only is empty', () {
      final plain = parseLrc('just some words\nsecond line');
      expect(plain.synced, isFalse);
      expect(plain.lines.length, 2);
      expect(parseLrc('[ti:Only]\n[ar:Meta]').lines, isEmpty);
    });

    test('demo lyrics parse synced', () {
      final l = parseLrc(demoLyricsLrc,
          trackDuration: const Duration(seconds: 36));
      expect(l.synced, isTrue);
      expect(l.lines.length, greaterThan(5));
    });
  });
}
