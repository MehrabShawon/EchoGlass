import 'package:echoglass/lrc.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LRC engine (ported from EchoGlass)', () {
    test('offset tag and BOM shift lines, clamped at zero', () {
      final l = parseLrc('\uFEFF[offset:+500]\n[00:01.00]A\n[00:00.20]B');
      expect(l.lines.first.start, Duration.zero);
      expect(l.lines.last.start, const Duration(milliseconds: 500));
    });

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
      final l = parseLrc(
        '[00:00.00]aa bbbb',
        trackDuration: const Duration(seconds: 7),
      );
      final words = l.lines.single.words;
      // weights 3 and 5 of 8 over a 7s span
      expect(words[0].end.inMilliseconds, 2625);
      expect(words[1].start.inMilliseconds, 2625);
      // letters share the word duration evenly
      expect(words[1].letterStart(2).inMilliseconds, 4812);
      expect(words[1].letterEnd(3).inMilliseconds, 7000);
    });

    test('lineIndexAt and long-gap cap', () {
      final l = parseLrc(
        '[00:01.00]One\n[00:30.00]Two',
        trackDuration: const Duration(seconds: 40),
      );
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

    test('letter activation is continuous — no snap between frames', () {
      const start = Duration(milliseconds: 1000);
      const end = Duration(milliseconds: 1200);
      // Monotonic, bounded, and a 16ms frame step never jumps far:
      // the highlight flows instead of stepping letter to letter.
      var prev = letterActivation(Duration.zero, start, end);
      expect(prev, 0);
      for (var ms = 800; ms <= 1500; ms += 16) {
        final a = letterActivation(Duration(milliseconds: ms), start, end);
        expect(a, greaterThanOrEqualTo(prev));
        expect(a - prev, lessThan(0.16), reason: 'jump at ${ms}ms');
        expect(a, inInclusiveRange(0, 1));
        prev = a;
      }
      expect(prev, 1);
      // Mid-slice the letter is about half lit, and neighbours overlap:
      // as one letter finishes, the next is already warming up.
      final mid = letterActivation(
        const Duration(milliseconds: 1100),
        start,
        end,
      );
      expect(mid, closeTo(0.5, 0.05));
      final nextAtHandoff = letterActivation(
        end,
        end,
        const Duration(milliseconds: 1400),
      );
      expect(nextAtHandoff, greaterThan(0.05));
      expect(nextAtHandoff, lessThan(0.5));
    });

    test('letter fill fraction sweeps continuously 0 to 1', () {
      const start = Duration(milliseconds: 1000);
      const end = Duration(milliseconds: 1300);
      expect(letterFillFraction(start, start, end), 0);
      expect(
        letterFillFraction(const Duration(milliseconds: 1150), start, end),
        closeTo(0.5, 0.001),
      );
      expect(letterFillFraction(end, start, end), 1);
      var prev = 0.0;
      for (var ms = 1000; ms <= 1300; ms += 16) {
        final f = letterFillFraction(Duration(milliseconds: ms), start, end);
        expect(f - prev, lessThan(0.06));
        prev = f;
      }
    });

    test('CUE shifted lyrics drop next-track lines', () {
      final l =
          parseLrc(
            '[00:30.00]before\n[01:10.00]inside\n[02:10.00]after',
            trackDuration: const Duration(seconds: 180),
          ).shiftedBy(
            const Duration(seconds: 60),
            sliceDuration: const Duration(seconds: 60),
          );
      expect(l.lines.map((e) => e.text), ['inside']);
      expect(l.lines.single.start, const Duration(seconds: 10));
    });

    test('CUE edited/picked whole-file lyrics shift to slice', () {
      final song = Song(
        id: '1#cue1',
        uri: 'content://media/1',
        path: '/music/album.flac',
        title: 'Slice',
        artist: 'Artist',
        album: 'Album',
        albumId: 1,
        durationMs: 180000,
        folder: '/music',
        dateAdded: 1700000000,
        genre: '',
        year: 2020,
        cueStartMs: 180000,
        cueEndMs: 360000,
      );
      final whole = parseLyricsForSong(
        song,
        '[03:10.00]line\n[06:10.00]next slice',
        source: 'Edited in Orbital',
      );
      expect(whole.lines.map((e) => e.text), ['line']);
      expect(whole.lines.single.start, const Duration(seconds: 10));
      // Slice-relative lines written from scratch stay put.
      final relative = parseLyricsForSong(
        song,
        '[00:10.00]line',
        source: 'Edited in Orbital',
      );
      expect(relative.lines.single.start, const Duration(seconds: 10));
    });

    test('CUE edited lyrics shift only with a line in the slice '
        'window', () {
      // Slice [600s, 780s] of the album file.
      final song = Song(
        id: '1#cue3',
        uri: 'content://media/1',
        path: '/music/album.flac',
        title: 'Slice',
        artist: 'Artist',
        album: 'Album',
        albumId: 1,
        durationMs: 180000,
        folder: '/music',
        dateAdded: 1700000000,
        genre: '',
        year: 2020,
        cueStartMs: 600000,
        cueEndMs: 780000,
      );
      // Slice-relative lines, one running past the slice end:
      // the old beyond-slice heuristic shifted by cueStart and
      // dropped every line. No line in [600, 780] = no shift.
      final relative = parseLyricsForSong(
        song,
        '[00:10.00]a\n[03:10.00]b',
        source: 'Edited in Orbital',
      );
      expect(relative.lines.map((e) => e.text), ['a', 'b']);
      expect(relative.lines.map((e) => e.start.inSeconds), [10, 190]);
      // A line at cueStart itself is whole-file evidence.
      final whole = parseLyricsForSong(
        song,
        '[10:00.00]start\n[10:10.00]line\n[13:10.00]next slice',
        source: 'Edited in Orbital',
      );
      expect(whole.lines.map((e) => e.text), ['start', 'line']);
      expect(whole.lines.map((e) => e.start.inSeconds), [0, 10]);
    });

    test('demo lyrics parse synced', () {
      final l = parseLrc(
        demoLyricsLrc,
        trackDuration: const Duration(seconds: 36),
      );
      expect(l.synced, isTrue);
      expect(l.lines.length, greaterThan(5));
    });
  });
}
