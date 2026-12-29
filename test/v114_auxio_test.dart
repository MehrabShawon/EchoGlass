// v1.1.4 (build 5/10, Auxio-inspired rational library): persistent
// multi-key sort with direction, letter fast-scroll index, library
// totals, and queue clarity (up-next remaining / clear up-next).
import 'package:echoglass/controller.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/library_screen.dart';
import 'package:echoglass/library_sort.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/theme.dart';
import 'package:echoglass/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Song _s(
  String id,
  String title, {
  String artist = 'Artist',
  String album = 'Album',
  int durationMs = 180000,
  int dateAdded = 0,
}) => Song(
  id: id,
  uri: 'test://$id',
  path: '',
  title: title,
  artist: artist,
  album: album,
  folder: 'Music',
  durationMs: durationMs,
  dateAdded: dateAdded,
);

void main() {
  group('multi-key sort (Auxio rational ordering)', () {
    final songs = [
      _s('1', 'Same', artist: 'Beta', album: 'Zoo'),
      _s('2', 'Same', artist: 'Alpha', album: 'Yard'),
      _s('3', 'Another', artist: 'Alpha', album: 'Yard'),
      _s('4', 'Another', artist: 'Alpha', album: 'Apple'),
    ];

    test('artist sort chains artist -> album -> title', () {
      final out = sortSongs(songs, SortMode.artist);
      expect(out.map((s) => s.id), ['4', '3', '2', '1']);
    });

    test('album sort chains album -> artist -> title', () {
      final out = sortSongs(songs, SortMode.album);
      expect(out.map((s) => s.id), ['4', '3', '2', '1']);
    });

    test('descending reverses the whole ordering', () {
      final asc = sortSongs(songs, SortMode.title);
      final desc = sortSongs(songs, SortMode.title, descending: true);
      expect(desc.map((s) => s.id), asc.reversed.map((s) => s.id));
    });

    test('recently added is newest first, toggle flips it', () {
      final list = [
        _s('old', 'Old', dateAdded: 10),
        _s('new', 'New', dateAdded: 99),
      ];
      expect(sortSongs(list, SortMode.dateAdded).first.id, 'new');
      expect(
        sortSongs(list, SortMode.dateAdded, descending: true).first.id,
        'old',
      );
    });

    test('most played uses play counts with title tiebreak', () {
      final list = [_s('a', 'Bravo'), _s('b', 'Alpha'), _s('c', 'Charlie')];
      final out = sortSongs(
        list,
        SortMode.plays,
        playCounts: {'a': 5, 'b': 5, 'c': 9},
      );
      expect(out.map((s) => s.id), ['c', 'b', 'a']);
    });

    test('unknown persisted name falls back to title', () {
      expect(sortModeFromName('bogus'), SortMode.title);
      expect(sortModeFromName(null), SortMode.title);
      expect(sortModeFromName('album'), SortMode.album);
    });
  });

  group('letter index', () {
    test('first index per initial, non-letters under #', () {
      final list = sortSongs([
        _s('1', '99 Luftballons'),
        _s('2', 'apple'),
        _s('3', 'Avocado'),
        _s('4', 'Banana'),
        _s('5', 'zebra'),
      ], SortMode.title);
      final index = letterIndexFor(list, SortMode.title);
      expect(index, {'#': 0, 'A': 1, 'B': 3, 'Z': 4});
    });

    test('artist sort indexes by artist initial', () {
      final list = sortSongs([
        _s('1', 'One', artist: 'Muse'),
        _s('2', 'Two', artist: 'ABBA'),
      ], SortMode.artist);
      expect(letterIndexFor(list, SortMode.artist), {'A': 0, 'M': 1});
    });
  });

  test('library stats count unique albums/artists case-insensitively', () {
    final stats = libraryStats([
      _s('1', 'A', artist: 'Muse', album: 'Absolution', durationMs: 60000),
      _s('2', 'B', artist: 'muse', album: 'absolution', durationMs: 120000),
      _s('3', 'C', artist: 'ABBA', album: 'Gold', durationMs: 180000),
    ]);
    expect(stats.songs, 3);
    expect(stats.albums, 2);
    expect(stats.artists, 2);
    expect(stats.total, const Duration(minutes: 6));
    expect(fmtTotal(const Duration(hours: 3, minutes: 12)), '3h 12m');
    expect(fmtTotal(const Duration(minutes: 48)), '48m');
  });

  group('queue clarity', () {
    AppController controller() {
      final c = AppController();
      c.queue = [
        _s('1', 'Played', durationMs: 60000),
        _s('2', 'Now', durationMs: 120000),
        _s('3', 'Next', durationMs: 180000),
        _s('4', 'Later', durationMs: 240000),
      ];
      c.queueIndex = 1;
      return c;
    }

    test('upNext and remaining time exclude played/current', () {
      final c = controller();
      expect(c.upNext.map((s) => s.id), ['3', '4']);
      expect(c.upNextRemaining, const Duration(minutes: 7));
    });

    test('clearUpNext keeps history and current, drops the tail', () async {
      final c = controller();
      await c.clearUpNext();
      expect(c.queue.map((s) => s.id), ['1', '2']);
      expect(c.current?.id, '2');
      expect(c.upNext, isEmpty);
      // Second call is a safe no-op.
      await c.clearUpNext();
      expect(c.queue.length, 2);
    });
  });

  testWidgets('songs tab shows summary strip and letter rail', (tester) async {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final c = AppController();
    c.loadingLibrary = false;
    c.permissionGranted = true;
    c.lyricsIntroSeen = true;
    c.navElements = ['home', 'songs', 'settings'];
    c.songs = [
      for (var i = 0; i < 40; i++)
        _s(
          's$i',
          '${String.fromCharCode(65 + (i % 26))} Track $i',
          artist: 'Artist ${i % 5}',
          album: 'Album ${i % 4}',
        ),
    ];
    await tester.pumpWidget(
      GlassScope(
        settings: c.glass,
        child: MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: schemeFromSeed(paletteSeeds.first.color),
            scaffoldBackgroundColor: Colors.black,
          ),
          home: Stack(
            children: [
              Positioned.fill(
                child: GlowBackdrop(song: demoSong, accent: accentOf(c)),
              ),
              LibraryScreen(c, showBackdrop: false, initialSection: 'songs'),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('songs'), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    // Rail letters present (A..Z initials exist in the fixture).
    expect(find.text('Z'), findsOneWidget);
    expect(find.byIcon(Icons.shuffle_rounded), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
