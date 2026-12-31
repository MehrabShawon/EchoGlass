import 'package:echoglass/cue.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/smart.dart';
import 'package:flutter_test/flutter_test.dart';

Song mk(
  String id, {
  String title = 'Title',
  String artist = 'Artist',
  String album = 'Album',
  int albumId = 0,
  String albumArtist = '',
  String genre = '',
  String folder = '/music',
  String? path,
  String? uri,
  int durationMs = 200000,
  int dateAdded = 0,
  int year = 0,
  int track = 0,
  int disc = 0,
  int sizeBytes = 0,
  int? cueStartMs,
}) => Song(
  id: id,
  uri: uri ?? 'content://media/$id',
  path: path ?? '$folder/$id.mp3',
  title: title,
  artist: artist,
  album: album,
  albumId: albumId,
  durationMs: durationMs,
  folder: folder,
  dateAdded: dateAdded,
  genre: genre,
  year: year,
  albumArtist: albumArtist,
  trackNumber: track,
  discNumber: disc,
  sizeBytes: sizeBytes,
  cueStartMs: cueStartMs,
);

void main() {
  group('album identity', () {
    test('unknown album never merges strangers via shared albumId', () {
      final a = mk('1', artist: 'A', album: 'Unknown album', albumId: 99);
      final b = mk('2', artist: 'B', album: '<unknown>', albumId: 99);
      expect(a.albumKey, isNot(b.albumKey));
      // Same artist, same folder: untagged singles stay together.
      final c = mk('3', artist: 'a', album: 'Unknown', albumId: 99);
      expect(a.albumKey, c.albumKey);
      // Same artist, different folder: separate.
      final d = mk(
        '4',
        artist: 'A',
        album: 'Unknown album',
        albumId: 99,
        folder: '/other',
      );
      expect(a.albumKey, isNot(d.albumKey));
    });

    test('compilation with album artist is one album', () {
      final a = mk('1', artist: 'X', album: 'Hits', albumArtist: 'Various');
      final b = mk('2', artist: 'Y', album: 'hits', albumArtist: 'various');
      expect(a.albumKey, b.albumKey);
      expect(albumArtistLabel([a, b]), 'Various');
      final noTag = [
        mk('3', artist: 'X', album: 'Hits'),
        mk('4', artist: 'Y', album: 'Hits'),
      ];
      expect(albumArtistLabel(noTag), 'Various artists');
    });

    test('spelling variants merge, delimiter tricks do not', () {
      final a = mk('1', artist: 'Beyoncé', album: 'Renaissance');
      final b = mk('2', artist: 'BEYONCE', album: ' renaissance ');
      expect(a.albumKey, b.albumKey);
      expect(a.artistKey, b.artistKey);
      final c = mk('3', artist: 'c', album: 'a|b');
      final d = mk('4', artist: 'b|c', album: 'a');
      expect(c.albumKey, isNot(d.albumKey));
    });

    test('unknown-artist same-name albums split by folder', () {
      final a = mk('1', artist: 'Unknown artist', album: 'Greatest');
      final b = mk(
        '2',
        artist: '<unknown>',
        album: 'Greatest',
        folder: '/other',
      );
      expect(a.albumKey, isNot(b.albumKey));
      expect(a.artistKey, b.artistKey); // one unknown-artist bucket
    });
  });

  group('artist / genre / folder identity', () {
    test('genre codes and multi-genre tags', () {
      expect(genreLabelsOf('(17)'), ['Rock']);
      expect(genreLabelsOf('17'), ['Rock']);
      expect(genreLabelsOf('Rock; Pop'), ['Rock', 'Pop']);
      expect(genreLabelsOf('Rock, pop, ROCK'), ['Rock', 'pop']);
      expect(genreLabelsOf('R&B/Soul'), ['R&B/Soul']);
      expect(genreLabelsOf('Unknown genre'), isEmpty);
      expect(mk('1', genre: 'Rock; Pop').genreKeys.length, 2);
      expect(mk('2').genreKeys, ['\u0000unknown-genre']);
    });

    test('folder aliases, slashes and case are one folder', () {
      final a = mk('1', folder: '/sdcard/Music/Rock/');
      final b = mk('2', folder: '/storage/emulated/0/Music//rock');
      final c = mk('3', folder: '/storage/self/primary/Music/Rock/.');
      expect(a.folderKey, b.folderKey);
      expect(a.folderKey, c.folderKey);
      expect(
        mk('4', folder: '/a-b').folderKey,
        isNot(mk('5', folder: '/a/b').folderKey),
      );
      expect(mk('6', folder: '').folderLeaf, 'Unknown folder');
      expect(mk('7', folder: '/').folderLeaf, 'Root folder');
      // A real folder named like the unknown bucket stays apart.
      expect(
        mk('8', folder: 'Unknown folder').folderKey,
        isNot(mk('9', folder: '').folderKey),
      );
    });

    test('representative label picks common mixed-case spelling', () {
      expect(
        representativeLabel([
          'arctic monkeys',
          'Arctic Monkeys',
          'Arctic Monkeys',
        ]),
        'Arctic Monkeys',
      );
      expect(representativeLabel(['BEYONCE', 'Beyoncé']), 'Beyoncé');
      expect(representativeLabel(['Unknown artist', 'Real']), 'Real');
    });
  });

  group('Song.fromMap identity', () {
    test('unknown spellings, whitespace and NBSP collapse', () {
      final s = Song.fromMap({
        'id': '0042',
        'title': '  My\u00A0 Song ',
        'artist': '<Unknown>',
        'album': 'N/A',
        'albumArtist': 'unknown',
        'genre': '(17)',
        'path': '/music/x.mp3',
      });
      expect(s.id, '42');
      expect(s.title, 'My Song');
      expect(s.artist, 'Unknown artist');
      expect(s.album, 'Unknown album');
      expect(s.albumArtist, '');
      expect(s.genre, 'Rock');
      expect(s.folder, '/music'); // derived from path
    });

    test('id 0 is no identity; display name rescues untagged title', () {
      final s = Song.fromMap({
        'id': 0,
        'uri': 'content://x/0',
        'title': '<unknown>',
        'displayName': 'Blue Suede Shoes.mp3',
        'relativePath': 'Music/Oldies/',
      });
      expect(s.id, '');
      expect(s.title, 'Blue Suede Shoes');
      expect(s.folder, '/storage/emulated/0/Music/Oldies');
    });

    test('year and track string forms', () {
      expect(Song.fromMap({'year': '2013-05-01'}).year, 2013);
      expect(Song.fromMap({'year': '99'}).year, 1999);
      expect(Song.fromMap({'year': 9999}).year, 0);
      final t = Song.fromMap({'track': '3/12'});
      expect((t.discNumber, t.trackNumber), (0, 3));
      final d = Song.fromMap({'track': '2-03'});
      expect((d.discNumber, d.trackNumber), (2, 3));
      // Audiobook chapter numbers are not disc-packed.
      final chapter = Song.fromMap({'track': 100001});
      expect((chapter.discNumber, chapter.trackNumber), (0, 100001));
    });
  });

  group('dedupeLibrarySongs', () {
    test('same file under different ids/aliases collapses', () {
      final poor = mk(
        '1',
        artist: 'Unknown artist',
        album: 'Unknown album',
        path: '/sdcard/Music/song.mp3',
        folder: '/sdcard/Music',
      );
      final rich = mk(
        '2',
        path: '/storage/emulated/0/Music/song.mp3',
        folder: '/storage/emulated/0/Music',
        genre: 'Rock',
        year: 2001,
      );
      final other = mk('3', path: '/music/other.mp3');
      final out = dedupeLibrarySongs([poor, rich, other]);
      expect(out.map((s) => s.id), ['2', '3']); // richer copy, first slot
    });

    test('missing ids do not collapse the library', () {
      final songs = [
        mk('', path: '/m/a.mp3', uri: 'content://a'),
        mk('', path: '/m/b.mp3', uri: 'content://b'),
        mk('0', path: '/m/c.mp3', uri: 'content://c'),
      ];
      expect(dedupeLibrarySongs(songs).length, 3);
    });

    test('cue slices sharing a path survive', () {
      final songs = [
        mk('1#cue1', path: '/m/album.flac', cueStartMs: 0),
        mk('1#cue2', path: '/m/album.flac', cueStartMs: 60000),
      ];
      expect(dedupeLibrarySongs(songs).length, 2);
    });
  });

  group('order and sort', () {
    test('untagged disc 1 plays before tagged disc 2', () {
      final sorted = [
        mk('a', title: 'D2', disc: 2, track: 1),
        mk('b', title: 'D1b', track: 2),
        mk('c', title: 'D1a', track: 1),
        mk('d', title: 'Bonus'), // fully untagged: last
      ]..sort(compareAlbumOrder);
      expect(sorted.map((s) => s.title), ['D1a', 'D1b', 'D2', 'Bonus']);
    });

    test('artist order keeps same-name albums in blocks', () {
      final sorted = [
        mk('1', title: 'One', album: 'Greatest', albumId: 10, track: 1),
        mk('2', title: 'One', album: 'Greatest', albumId: 11, track: 1),
        mk('3', title: 'Two', album: 'Greatest', albumId: 10, track: 2),
        mk('4', title: 'Two', album: 'Greatest', albumId: 11, track: 2),
      ]..sort(compareArtistOrder);
      expect(sorted.map((s) => s.id), ['1', '3', '2', '4']);
    });

    test('natural sort: numbers, accents, unknown last', () {
      final songs = [
        mk('1', title: 'Track 10'),
        mk('2', title: 'Track 2'),
        mk('3', title: 'Éclair'),
        mk('4', title: 'Zebra'),
        mk('5', title: 'Unknown title'),
        mk('6', title: 'Apple'),
      ];
      expect(sortLibrarySongs(songs, 'Title').map((s) => s.title), [
        'Apple',
        'Éclair',
        'Track 2',
        'Track 10',
        'Zebra',
        'Unknown title',
      ]);
    });

    test('album sort keeps track order; duplicate ids sort by own key', () {
      final songs = [
        mk('', title: 'Second', album: 'AM', track: 2, path: '/m/2.mp3'),
        mk('', title: 'First', album: 'AM', track: 1, path: '/m/1.mp3'),
        mk('', title: 'Zulu', album: 'Aardvark', track: 1, path: '/m/3.mp3'),
      ];
      expect(sortLibrarySongs(songs, 'Album').map((s) => s.title), [
        'Zulu',
        'First',
        'Second',
      ]);
      expect(sortLibrarySongs(songs, 'Title').map((s) => s.title), [
        'First',
        'Second',
        'Zulu',
      ]);
    });

    test('recent sort tolerates seconds vs milliseconds', () {
      final songs = [
        mk('1', title: 'Old', dateAdded: 1700000000),
        mk('2', title: 'New', dateAdded: 1800000000000),
      ];
      expect(sortLibrarySongs(songs, 'Recent').first.id, '2');
    });
  });

  group('search', () {
    final library = [
      mk('1', title: "Don't Stop", artist: 'Fleetwood Mac', genre: '(17)'),
      mk('2', title: 'Back in Black', artist: 'AC/DC', album: 'Back in Black'),
      mk('3', title: 'Halo', artist: 'Beyonce\u0301', album: 'Sasha'),
      mk('4', title: 'Dream', artist: 'Someone', folder: '/music/am'),
      mk('5', title: 'AM', artist: 'Arctic Monkeys', album: 'AM'),
    ];

    test('punctuation, accents and decomposed text fold', () {
      expect(searchSongs(library, 'dont stop').single.id, '1');
      expect(searchSongs(library, 'ac dc').single.id, '2');
      expect(searchSongs(library, 'beyoncé').single.id, '3');
      expect(searchSongs(library, 'rock').single.id, '1'); // genre code
    });

    test('exact title outranks folder substring hit', () {
      final out = searchSongs(library, 'am');
      expect(out.first.id, '5');
      expect(out.map((s) => s.id), contains('4'));
    });
  });

  group('stats and duplicates identity', () {
    test('stats fold spelling variants and compilations', () {
      final songs = [
        mk(
          '1',
          artist: 'Beyoncé',
          album: 'Hits',
          albumArtist: 'Various',
          genre: 'Rock; Pop',
        ),
        mk(
          '2',
          artist: 'beyonce',
          album: 'Hits',
          albumArtist: 'Various',
          genre: 'rock',
        ),
      ];
      final st = computeStats(
        songs,
        playCounts: {'1': 3, '2': 2},
        favorites: {},
      );
      expect(st.topArtists, [('Beyoncé', 5)]);
      expect(st.topAlbums, [('Hits — Various', 5)]);
      expect(st.topGenres.first, ('Rock', 5));
      expect(st.topGenres, contains(('Pop', 3)));
    });

    test('duplicate clusters anchor, unknown titles skipped', () {
      final songs = [
        mk('a', title: 'Song', durationMs: 180000),
        mk('b', title: 'Song', durationMs: 183000),
        mk('c', title: 'Song', durationMs: 186000), // chained before
        mk('d', title: 'Unknown title', durationMs: 180000),
        mk('e', title: 'Unknown title', durationMs: 180500),
      ];
      final groups = findDuplicates(songs, playCounts: {}, favorites: {});
      expect(groups.length, 1);
      expect(groups.single.songs.map((s) => s.id), ['a', 'b']);
    });

    test('duplicate keeper prefers the bigger file', () {
      final songs = [
        mk('a', title: 'Song', sizeBytes: 3000000, dateAdded: 1),
        mk('b', title: 'Song', sizeBytes: 9000000, dateAdded: 2),
      ];
      final groups = findDuplicates(songs, playCounts: {}, favorites: {});
      expect(groups.single.keep.id, 'b');
    });
  });

  group('cue album identity', () {
    test('various-artists cue album stays one album', () {
      final file = mk(
        '9',
        title: 'Mix',
        artist: 'Someone',
        album: 'Mix',
        albumId: 0,
        durationMs: 240000,
        path: '/music/mix.flac',
      );
      const sheet = '''
PERFORMER "Various Artists"
TITLE "Mix"
FILE "mix.flac" WAVE
  TRACK 01 AUDIO
    TITLE "One"
    PERFORMER "Artist X"
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    TITLE "Two"
    PERFORMER "Artist Y"
    INDEX 01 02:00:00
''';
      final tracks = expandCue(file, parseCue(sheet)!)!;
      expect(tracks[0].albumKey, tracks[1].albumKey);
      expect(tracks[0].albumArtist, 'Various Artists');
    });

    test('sheet album differing from file album drops albumId', () {
      final file = mk(
        '9',
        album: 'File Album',
        albumId: 77,
        durationMs: 240000,
        path: '/music/mix.flac',
      );
      const sheet = '''
TITLE "Sheet Album"
FILE "mix.flac" WAVE
  TRACK 01 AUDIO
    TITLE "One"
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    TITLE "Two"
    INDEX 01 02:00:00
''';
      final tracks = expandCue(file, parseCue(sheet)!)!;
      expect(tracks.first.albumId, 0);
      expect(tracks.first.albumKey, isNot('album:id:77'));
    });
  });
}
