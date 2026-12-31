import 'package:echoglass/models.dart';
import 'package:flutter_test/flutter_test.dart';

Song song(
  String id,
  String title,
  String artist, {
  String album = '',
  String genre = '',
  String folder = '',
  int year = 0,
}) => Song(
  id: id,
  uri: 'content://$id',
  path: '/music/$id.mp3',
  title: title,
  artist: artist,
  album: album,
  albumId: 0,
  durationMs: 180000,
  folder: folder,
  dateAdded: 0,
  genre: genre,
  year: year,
);

void main() {
  final library = [
    song('1', 'R U Mine?', 'Arctic Monkeys', album: 'AM', year: 2013),
    song('2', 'Halo', 'Beyoncé', album: 'I Am... Sasha Fierce', genre: 'Pop'),
    song(
      '3',
      'Blue in Green',
      'Miles Davis',
      album: 'Kind of Blue',
      genre: 'Jazz',
      folder: '/music/Jazz Classics',
    ),
  ];

  group('searchSongs', () {
    test('empty query returns everything', () {
      expect(searchSongs(library, '  '), library);
    });

    test('multi-token AND across fields', () {
      expect(searchSongs(library, 'arctic am').single.id, '1');
      expect(searchSongs(library, 'arctic jazz'), isEmpty);
    });

    test('accent and case insensitive', () {
      expect(searchSongs(library, 'BEYONCE').single.id, '2');
    });

    test('genre, folder and year are searchable', () {
      expect(searchSongs(library, 'jazz').single.id, '3');
      expect(searchSongs(library, 'classics').single.id, '3');
      expect(searchSongs(library, '2013').single.id, '1');
    });
  });

  group('SavedQueue', () {
    test('round-trips through encode/decode', () {
      final queues = [
        SavedQueue(
          name: 'Night drive',
          songIds: ['1', '3'],
          index: 1,
          positionMs: 42000,
          savedAtMs: 123,
        ),
      ];
      final decoded = SavedQueue.decodeAll(SavedQueue.encodeAll(queues));
      expect(decoded.single.name, 'Night drive');
      expect(decoded.single.songIds, ['1', '3']);
      expect(decoded.single.index, 1);
      expect(decoded.single.positionMs, 42000);
    });

    test('wrong-typed numeric fields do not wipe queues', () {
      const raw = '[{"name":"A","songIds":["1"],"index":"x","positionMs":-5}]';
      final d = SavedQueue.decodeAll(raw);
      expect(d.single.index, 0);
      expect(d.single.positionMs, 0);
    });

    test('corrupt entries are skipped, valid ones survive', () {
      const raw =
          '[{"name":"Ok","songIds":["1"],"index":0},'
          '{"name":"Empty","songIds":[]},42,null]';
      final decoded = SavedQueue.decodeAll(raw);
      expect(decoded.single.name, 'Ok');
      expect(SavedQueue.decodeAll('not json'), isEmpty);
      expect(SavedQueue.decodeAll(null), isEmpty);
    });
  });

  group('Playlist decode hardening', () {
    test('one corrupt entry does not wipe the rest', () {
      const raw =
          '[{"name":"A","songIds":["1",7]},{"songIds":"bad"},'
          '{"name":"B","songIds":["2"]}]';
      final decoded = Playlist.decodeAll(raw);
      expect(decoded.map((p) => p.name), containsAll(['A', 'B']));
      // Numeric id 7 coerces to '7' instead of being dropped.
      expect(decoded.first.songIds, ['1', '7']);
    });
  });

  group('parseM3u hardening', () {
    test('BOM, windows paths, duplicates kept', () {
      const text = '\uFEFF#EXTM3U\nC:\\Music\\1.mp3\n/music/1.mp3\n';
      final out = parseM3u(text, library);
      expect(out.map((s) => s.id), ['1', '1']);
    });
  });
  albumOrderTests();
}

void albumOrderTests() {
  group('album identity + order', () {
    test('MediaStore TRACK packs disc and track', () {
      final s = Song.fromMap({'id': '1', 'track': 2003});
      expect(s.discNumber, 2);
      expect(s.trackNumber, 3);
      final plain = Song.fromMap({'id': '2', 'track': 7});
      expect(plain.discNumber, 0);
      expect(plain.trackNumber, 7);
    });

    test('same-name albums with different ids stay separate', () {
      Song mk(String id, int albumId, String artist) => Song(
        id: id,
        uri: '',
        path: '',
        title: 'T$id',
        artist: artist,
        album: 'Greatest Hits',
        albumId: albumId,
        durationMs: 1,
        folder: '',
        dateAdded: 0,
      );
      expect(mk('1', 10, 'A').albumKey, isNot(mk('2', 11, 'B').albumKey));
      expect(mk('1', 0, 'A').albumKey, isNot(mk('2', 0, 'B').albumKey));
    });

    test('album order is disc, track, title; untagged last', () {
      Song mk(String title, int disc, int track) => Song(
        id: title,
        uri: '',
        path: '',
        title: title,
        artist: 'A',
        album: 'Al',
        albumId: 1,
        durationMs: 1,
        folder: '',
        dateAdded: 0,
        discNumber: disc,
        trackNumber: track,
      );
      final sorted = [
        mk('Zulu', 0, 0),
        mk('Beta', 1, 2),
        mk('Alpha', 1, 1),
        mk('Gamma', 2, 1),
      ]..sort(compareAlbumOrder);
      expect(sorted.map((s) => s.title), ['Alpha', 'Beta', 'Gamma', 'Zulu']);
    });
  });
}
