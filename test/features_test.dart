import 'package:echoglass/features.dart';
import 'package:echoglass/models.dart';
import 'package:flutter_test/flutter_test.dart';

Song song(
  String id, {
  String? title,
  String artist = 'Artist',
  String album = 'Album',
  String folder = 'Music',
  String? path,
  String? uri,
  int durationMs = 180000,
  int sizeBytes = 1000,
  int dateAdded = 0,
  bool isDemo = false,
  String genre = '',
  int year = 0,
}) => Song(
  id: id,
  uri: uri ?? 'content://media/$id',
  path: path ?? '/music/$id.mp3',
  title: title ?? 'Title $id',
  artist: artist,
  album: album,
  folder: folder,
  durationMs: durationMs,
  sizeBytes: sizeBytes,
  dateAdded: dateAdded,
  isDemo: isDemo,
  genre: genre,
  year: year,
);

PlayEvent event(String songId, DateTime at, {int listenedMs = 60000}) =>
    PlayEvent(
      songId: songId,
      atMs: at.millisecondsSinceEpoch,
      listenedMs: listenedMs,
    );

List<String> ids(List<Song> songs) => songs.map((s) => s.id).toList();

void main() {
  final now = DateTime(2026, 12, 26, 12);

  group('PlayEvent JSON', () {
    test('encode/decode round-trips', () {
      final events = [
        PlayEvent(songId: 'a', atMs: 1000, listenedMs: 500),
        PlayEvent(songId: 'b', atMs: 2000),
      ];
      expect(decodePlayEvents(encodePlayEvents(events)), events);
    });

    test('listenedMs is mutable for in-place accumulation', () {
      final e = PlayEvent(songId: 'a', atMs: 1000, listenedMs: 500);
      e.listenedMs += 250;
      expect(e.listenedMs, 750);
    });

    test('decode tolerates null, empty and garbage', () {
      expect(decodePlayEvents(null), isEmpty);
      expect(decodePlayEvents(''), isEmpty);
      expect(decodePlayEvents('not json'), isEmpty);
      expect(decodePlayEvents('{"songId":"a"}'), isEmpty);
    });
  });

  group('smart playlists', () {
    final songs = [
      song('a', title: 'Alpha', dateAdded: 100),
      song('b', title: 'Beta', dateAdded: 300),
      song('c', title: 'Gamma', dateAdded: 200),
      song('d', title: 'Delta', dateAdded: 300),
    ];
    final counts = {'a': 5, 'b': 0, 'c': 12};

    test('recentlyAdded sorts by dateAdded desc with limit', () {
      // b and d tie on dateAdded; title breaks the tie.
      expect(ids(recentlyAdded(songs)), ['b', 'd', 'c', 'a']);
      expect(ids(recentlyAdded(songs, limit: 2)), ['b', 'd']);
      expect(recentlyAdded(songs, limit: 0), isEmpty);
    });

    test('mostPlayedSongs keeps only played, most first', () {
      expect(ids(mostPlayedSongs(songs, counts)), ['c', 'a']);
      expect(ids(mostPlayedSongs(songs, counts, limit: 1)), ['c']);
    });

    test('neverPlayed keeps zero/missing counts in library order', () {
      expect(ids(neverPlayed(songs, counts)), ['b', 'd']);
    });

    test('onRepeat counts only events inside the window', () {
      final history = [
        event('a', now),
        event('a', now.subtract(const Duration(days: 30))), // boundary: in
        event('a', now.subtract(const Duration(days: 30, milliseconds: 1))),
        event('c', now.subtract(const Duration(days: 1))),
        event('c', now.subtract(const Duration(days: 2))),
        event('c', now.subtract(const Duration(days: 3))),
        event('b', now.add(const Duration(hours: 1))), // future: out
        event('missing', now), // not in library: ignored
      ];
      expect(ids(onRepeat(songs, history, now: now)), ['c', 'a']);
      expect(ids(onRepeat(songs, history, now: now, days: 7)), ['c', 'a']);
      // In the last day only a (played at `now`) qualifies.
      expect(ids(onRepeat(songs, history, now: now, days: 0)), ['a']);
    });

    test('byDecade groups by decade, skips unknown years, newest first', () {
      final library = [
        song('a', year: 1994),
        song('b', year: 1999),
        song('c', year: 2003),
        song('d', year: 0),
        song('e', year: 1985),
      ];
      final decades = byDecade(library);
      expect(decades.keys.toList(), ['2000s', '1990s', '1980s']);
      expect(ids(decades['1990s']!), ['a', 'b']);
      expect(ids(decades['2000s']!), ['c']);
    });

    test('byGenre is case-insensitive and keeps first-seen label', () {
      final library = [
        song('a', genre: 'Rock'),
        song('b', genre: 'rock'),
        song('c', genre: ' Jazz '),
        song('d', genre: ''),
        song('e', genre: 'ROCK'),
      ];
      final genres = byGenre(library);
      expect(genres.keys.toList(), ['Jazz', 'Rock']);
      expect(ids(genres['Rock']!), ['a', 'b', 'e']);
      expect(ids(genres['Jazz']!), ['c']);
    });
  });

  group('computeStats', () {
    final songs = [
      song('a', title: 'Alpha', artist: 'Adele'),
      song('b', title: 'Beta', artist: 'adele'),
      song('c', title: 'Gamma', artist: 'Björk'),
    ];

    test('totals, tops, streaks and last-30-days from history', () {
      DateTime day(int daysAgo) => DateTime(2026, 12, 26 - daysAgo, 10);
      final history = [
        // Current streak: today, yesterday, day before.
        event('a', day(0), listenedMs: 1000),
        event('a', day(1), listenedMs: 2000),
        event('b', day(2), listenedMs: 3000),
        // Gap, then a longer 4-day streak earlier in the month.
        event('c', day(5)),
        event('c', day(6)),
        event('a', day(7)),
        event('a', day(8)),
        // Outside the 30-day window.
        event('c', day(40)),
      ];
      final stats = computeStats(songs, history, const {}, now: now);
      expect(stats.totalPlays, 8);
      expect(stats.totalListenedMs, 1000 + 2000 + 3000 + 5 * 60000);
      expect(stats.playsLast30Days, 7);
      expect(stats.currentStreakDays, 3);
      expect(stats.longestStreakDays, 4);
      expect(stats.topSongs.first.$1.id, 'a');
      expect(stats.topSongs.first.$2, 4);
      // Adele/adele aggregate under the first-seen label.
      expect(stats.topArtists, [('Adele', 5), ('Björk', 3)]);
    });

    test('current streak survives when today has no play yet', () {
      final history = [
        event('a', DateTime(2026, 12, 25, 23)),
        event('a', DateTime(2026, 12, 24, 1)),
      ];
      final stats = computeStats(songs, history, const {}, now: now);
      expect(stats.currentStreakDays, 2);
      expect(stats.longestStreakDays, 2);
    });

    test('streak is zero when last play was before yesterday', () {
      final history = [event('a', DateTime(2026, 12, 20, 10))];
      final stats = computeStats(songs, history, const {}, now: now);
      expect(stats.currentStreakDays, 0);
      expect(stats.longestStreakDays, 1);
    });

    test('falls back to playCounts when history is empty', () {
      final stats = computeStats(songs, const [], {
        'a': 3,
        'c': 9,
        'gone': 100,
      }, now: now);
      expect(stats.totalPlays, 112);
      expect(stats.totalListenedMs, 0);
      expect(stats.playsLast30Days, 0);
      expect(stats.currentStreakDays, 0);
      expect(stats.topSongs.map((e) => e.$1.id).toList(), ['c', 'a']);
      expect(stats.topArtists, [('Björk', 9), ('Adele', 3)]);
    });
  });

  group('dailyMix', () {
    final library = [
      for (var i = 0; i < 40; i++)
        song(
          's$i',
          artist: 'Artist ${i % 5}',
          genre: i.isEven ? 'Rock' : 'Jazz',
        ),
      song('demo', isDemo: true),
    ];
    final counts = {'s0': 50, 's5': 40, 's10': 30};

    test('is deterministic for a day, with no dupes and no demo', () {
      final first = dailyMix(library, counts, const [], now: now);
      final second = dailyMix(library, counts, const [], now: now);
      expect(ids(first), ids(second));
      expect(first.length, 25);
      expect(ids(first).toSet().length, 25);
      expect(ids(first), isNot(contains('demo')));
    });

    test('does not depend on library order', () {
      final shuffledInput = library.reversed.toList();
      expect(
        ids(dailyMix(shuffledInput, counts, const [], now: now)),
        ids(dailyMix(library, counts, const [], now: now)),
      );
    });

    test('small library returns everything (minus demo), shuffled', () {
      final small = [
        song('a'),
        song('b'),
        song('c'),
        song('demo', isDemo: true),
      ];
      final mix = dailyMix(small, const {}, const [], now: now, limit: 25);
      expect(mix.length, 3);
      expect(ids(mix).toSet(), {'a', 'b', 'c'});
      // Still deterministic.
      expect(ids(dailyMix(small, const {}, const [], now: now)), ids(mix));
    });

    test('respects a smaller limit and empty library', () {
      expect(dailyMix(library, counts, const [], now: now, limit: 5).length, 5);
      expect(dailyMix(const [], const {}, const [], now: now), isEmpty);
      expect(dailyMix(library, counts, const [], now: now, limit: 0), isEmpty);
    });
  });

  group('findDuplicates', () {
    test('groups by normalized title+artist and duration within 2s', () {
      final library = [
        song('a', title: 'Hello!', artist: 'Adele', durationMs: 180000),
        song('b', title: 'hello', artist: 'ADELE', durationMs: 181500),
        // Same title/artist but 10s longer: a different recording.
        song('c', title: 'Hello', artist: 'Adele', durationMs: 190000),
        // Same title, different artist.
        song('d', title: 'Hello', artist: 'Lionel', durationMs: 180500),
        song('e', title: 'Unique', artist: 'Adele', durationMs: 100000),
        // Demo never counts as a duplicate.
        song(
          'demo',
          title: 'Hello',
          artist: 'Adele',
          durationMs: 180100,
          isDemo: true,
        ),
      ];
      final groups = findDuplicates(library);
      expect(groups.length, 1);
      expect(ids(groups.single), ['a', 'b']);
    });

    test('no duplicates yields no groups', () {
      expect(findDuplicates([song('a'), song('b')]), isEmpty);
      expect(findDuplicates(const []), isEmpty);
    });
  });

  test('storageByFolder sums bytes, largest folder first', () {
    final library = [
      song('a', folder: 'Music', sizeBytes: 300),
      song('b', folder: 'Downloads', sizeBytes: 500),
      song('c', folder: 'Music', sizeBytes: 200),
      song('d', folder: 'Podcasts', sizeBytes: 100),
    ];
    final storage = storageByFolder(library);
    expect(storage.keys.toList(), ['Downloads', 'Music', 'Podcasts']);
    expect(storage['Music'], 500);
    expect(storage['Downloads'], 500);
  });

  group('M3U', () {
    final library = [
      song(
        'a',
        title: 'Alpha',
        artist: 'Adele',
        path: '/music/adele/alpha.mp3',
        durationMs: 185000,
      ),
      song(
        'b',
        title: 'Beta',
        artist: 'Björk',
        path: '',
        uri: 'content://media/external/audio/42',
        durationMs: 60000,
      ),
      song('c', title: 'Gamma', artist: 'Chet', path: '/music/chet/gamma.flac'),
    ];

    test('export writes EXTINF and path-or-uri lines', () {
      final m3u = exportM3u(library, name: 'My Mix');
      expect(m3u, contains('#EXTM3U\n'));
      expect(m3u, contains('#PLAYLIST:My Mix\n'));
      expect(m3u, contains('#EXTINF:185,Adele - Alpha\n'));
      expect(m3u, contains('/music/adele/alpha.mp3\n'));
      // No path: falls back to the uri.
      expect(m3u, contains('content://media/external/audio/42\n'));
    });

    test('export/parse round-trips in order', () {
      final parsed = parseM3u(exportM3u(library), library);
      expect(ids(parsed), ['a', 'b', 'c']);
    });

    test('parse matches by filename, then EXTINF title; skips unmatched', () {
      const text = '''
#EXTM3U
#PLAYLIST:Imported
#EXTINF:185,Wrong Artist - Wrong Title
/other/device/alpha.mp3
#EXTINF:200,Chet - Gamma
/missing/wherever.mp3
#EXTINF:60,Beta
#EXTINF:10,Nobody - Nothing
/missing/nothing.mp3
''';
      // alpha by filename, gamma by EXTINF label, beta by title alone,
      // the last entry matches nothing and is skipped.
      expect(ids(parseM3u(text, library)), ['a', 'c', 'b']);
    });

    test('parse keeps duplicates (no dedupe)', () {
      const text = '/music/adele/alpha.mp3\n/music/adele/alpha.mp3\n';
      expect(ids(parseM3u(text, library)), ['a', 'a']);
    });
  });

  group('ReplayGain', () {
    test('parses common tag formats', () {
      expect(parseReplayGainDb('-7.32 dB'), -7.32);
      expect(parseReplayGainDb('+2.1'), 2.1);
      expect(parseReplayGainDb('-3'), -3.0);
      expect(parseReplayGainDb('  -6.0 DB '), -6.0);
      expect(parseReplayGainDb('0 dB'), 0.0);
    });

    test('returns null for missing or invalid values', () {
      expect(parseReplayGainDb(null), isNull);
      expect(parseReplayGainDb(''), isNull);
      expect(parseReplayGainDb('loud'), isNull);
      expect(parseReplayGainDb('dB'), isNull);
    });

    test('gainToVolume converts dB and caps at 1', () {
      expect(gainToVolume(0), 1.0);
      expect(gainToVolume(-6.0206), closeTo(0.5, 0.001));
      expect(gainToVolume(-20), closeTo(0.1, 0.0001));
      expect(gainToVolume(6), 1.0); // positive gain capped
      expect(gainToVolume(-6.0206, preampDb: 6.0206), closeTo(1.0, 0.001));
      expect(gainToVolume(-12, preampDb: -8), closeTo(0.1, 0.0001));
    });
  });

  group('LRC shifting', () {
    test('shifts line and word timestamps forward', () {
      const lrc =
          '[ti:Song]\n'
          '[00:01.00]<00:01.00>Hello <00:01.50>world\n'
          '[00:05.25]Next line';
      expect(
        shiftLrc(lrc, 500),
        '[ti:Song]\n'
        '[00:01.50]<00:01.50>Hello <00:02.00>world\n'
        '[00:05.75]Next line',
      );
    });

    test('shifts backward and clamps at zero', () {
      expect(shiftLrc('[00:01.00]Hi', -2000), '[00:00.00]Hi');
      expect(shiftLrc('[01:00.00]Hi', -1500), '[00:58.50]Hi');
    });

    test('handles timestamps without fractions and minute rollover', () {
      expect(shiftLrc('[00:59]Hi', 1000), '[01:00.00]Hi');
      expect(shiftLrc('[00:00.5]Hi', 0), '[00:00.50]Hi');
    });

    test('formatLrcTimestamp formats and clamps', () {
      expect(
        formatLrcTimestamp(const Duration(milliseconds: 83450)),
        '[01:23.45]',
      );
      expect(formatLrcTimestamp(Duration.zero), '[00:00.00]');
      expect(formatLrcTimestamp(const Duration(seconds: -5)), '[00:00.00]');
      expect(formatLrcTimestamp(const Duration(minutes: 90)), '[90:00.00]');
    });
  });
}
