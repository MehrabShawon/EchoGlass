import 'package:echoglass/models.dart';
import 'package:echoglass/smart.dart';
import 'package:flutter_test/flutter_test.dart';

Song song(
  String id,
  String title,
  String artist, {
  String album = 'Album',
  String genre = '',
  int durationMs = 200000,
  int dateAdded = 0,
  int year = 0,
  String folder = '/music',
  int? cueStartMs,
  int albumId = 1,
}) => Song(
  id: id,
  uri: 'content://$id',
  path: '$folder/$title.mp3',
  title: title,
  artist: artist,
  album: album,
  albumId: albumId,
  durationMs: durationMs,
  folder: folder,
  dateAdded: dateAdded,
  genre: genre,
  year: year,
  cueStartMs: cueStartMs,
);

void main() {
  final now = DateTime(2026, 12, 31).millisecondsSinceEpoch;
  final songs = [
    song('1', 'Alpha', 'Neon Coast', genre: 'Synth', year: 2024),
    song('2', 'Beta', 'Neon Coast', genre: 'Rock', year: 1998),
    song('3', 'Gamma', 'Mira Sol', genre: 'Synth', durationMs: 120000),
    song('4', 'Delta', 'Mira Sol', dateAdded: now ~/ 1000 - 86400, year: 2025),
  ];
  final counts = {'1': 10, '2': 3, '3': 0};
  final favs = {'1', '3'};

  List<String> ids(SmartPlaylist p) => p
      .evaluate(songs, playCounts: counts, favorites: favs, nowMs: now)
      .map((s) => s.id)
      .toList();

  test('smart rules match all / any', () {
    final all = SmartPlaylist(
      name: 'Synth favorites',
      rules: [
        SmartRule(field: SmartField.genre, text: 'synth'),
        SmartRule(field: SmartField.favorite),
      ],
    );
    expect(ids(all), ['1', '3']);
    final any = SmartPlaylist(
      name: 'Any',
      matchAll: false,
      rules: [
        SmartRule(field: SmartField.artist, text: 'mira'),
        SmartRule(field: SmartField.minPlays, number: 10),
      ],
    );
    expect(ids(any), ['1', '4', '3']); // title sort
  });

  test('smart numeric rules: plays, minutes, year, added, never', () {
    SmartPlaylist one(SmartRule r) => SmartPlaylist(name: 'x', rules: [r]);
    expect(ids(one(SmartRule(field: SmartField.minPlays, number: 3))), [
      '1',
      '2',
    ]);
    expect(ids(one(SmartRule(field: SmartField.maxMinutes, number: 3))), ['3']);
    expect(ids(one(SmartRule(field: SmartField.minYear, number: 2020))), [
      '1',
      '4',
    ]);
    expect(ids(one(SmartRule(field: SmartField.addedDays, number: 7))), ['4']);
    expect(ids(one(SmartRule(field: SmartField.neverPlayed))), ['4', '3']);
  });

  test('smart sort + limit + persistence roundtrip', () {
    final p = SmartPlaylist(
      name: 'Top',
      rules: [],
      sort: SmartSort.mostPlayed,
      limit: 2,
    );
    expect(ids(p), ['1', '2']);
    final back = SmartPlaylist.decodeAll(SmartPlaylist.encodeAll([p]));
    expect(back.single.name, 'Top');
    expect(back.single.sort, SmartSort.mostPlayed);
    expect(back.single.limit, 2);
    expect(SmartPlaylist.decodeAll('garbage'), isEmpty);
    expect(SmartPlaylist.decodeAll('[{"name":1,"rules":"x"}]').length, 1);
  });

  test('listening stats', () {
    final st = computeStats(songs, playCounts: counts, favorites: favs);
    expect(st.totalPlays, 13);
    expect(st.playedSongs, 2);
    expect(st.neverPlayed, 2);
    expect(st.favorites, 2);
    expect(st.topSongs.first.$1.id, '1');
    expect(st.topArtists.first, ('Neon Coast', 13));
    expect(st.decades, [('1990s', 1), ('2020s', 2)]);
    expect(st.listenedEstimate.inMinutes, greaterThan(0));
  });

  test('duplicate finder clusters, keeps favorite, skips cue/live', () {
    final lib = [
      song('a', 'Song (Remaster)', 'Artist', durationMs: 200000),
      song('b', 'Song', 'Artist', durationMs: 201500, folder: '/other'),
      song('c', 'Song', 'Artist', durationMs: 400000), // live, separate
      song('d', 'Other', 'Artist'),
      song('e', 'Cue', 'Artist', cueStartMs: 0),
      song('f', 'Cue', 'Artist', cueStartMs: 1000),
    ];
    final groups = findDuplicates(
      lib,
      playCounts: {'a': 1, 'b': 9},
      favorites: {'a'},
    );
    expect(groups.length, 1);
    expect(groups.single.songs.map((s) => s.id), ['a', 'b']);
    expect(groups.single.keep.id, 'a'); // favorite beats plays
  });
  test('duplicates: non-Latin titles keep identity', () {
    final lib = [
      song('a', 'আমার সোনার বাংলা', 'শিল্পী', durationMs: 200000),
      song('b', 'আমার সোনার বাংলা', 'শিল্পী', durationMs: 201000, folder: '/o'),
      song('c', 'অন্য গান', 'শিল্পী', durationMs: 200500),
      song('d', '!!!', 'শিল্পী', durationMs: 200000),
      song('e', '???', 'শিল্পী', durationMs: 200100),
    ];
    final groups = findDuplicates(lib, playCounts: {}, favorites: {});
    expect(groups.length, 1);
    expect(groups.single.songs.map((x) => x.id), ['a', 'b']);
  });

  test('smart sort tiebreaks are deterministic; stats albums split', () {
    final lib = [
      song('1', 'Beta', 'A', album: 'Greatest', dateAdded: 5, albumId: 10),
      song('2', 'Alpha', 'B', album: 'Greatest', dateAdded: 5, albumId: 11),
    ];
    final p = SmartPlaylist(
      name: 'x',
      rules: [],
      sort: SmartSort.recentlyAdded,
    );
    expect(
      p.evaluate(lib, playCounts: {}, favorites: {}).map((x) => x.id).toList(),
      ['2', '1'],
    );
    final st = computeStats(lib, playCounts: {'1': 3, '2': 3}, favorites: {});
    expect(st.topAlbums.length, 2);
    expect(st.topAlbums.map((e) => e.$1).toSet().length, 2);
  });
}
