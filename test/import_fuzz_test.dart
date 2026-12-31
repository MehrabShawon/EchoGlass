// Pass 1 (2026-12-31): backup/import fuzz.
// Malformed/edge inputs for backup export/import, M3U
// import/export, lyrics import and settings persistence.
// Deterministic (seeded) so failures reproduce.
import 'dart:convert';
import 'dart:math';

import 'package:echoglass/app.dart';
import 'package:echoglass/lrc.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:echoglass/smart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppState makeState() =>
    AppState(PlayerController(EchoAudioHandler(AudioPlayer())));

Song mk(
  String id, {
  String path = '',
  String uri = '',
  String title = '',
  String artist = '',
  int durationMs = 180000,
}) => Song(
  id: id,
  uri: uri,
  path: path,
  title: title.isEmpty ? 'Title $id' : title,
  artist: artist.isEmpty ? 'Artist $id' : artist,
  album: 'Album',
  albumId: 0,
  durationMs: durationMs,
  folder: '/music',
  dateAdded: 0,
);

void expectSane(AppState s) {
  expect(s.glassIntensity, inInclusiveRange(0.05, 1.0));
  expect(s.pill.length, inInclusiveRange(2, 5));
  expect(s.pill.toSet().length, s.pill.length);
  expect(s.player.crossfadeSecs, inInclusiveRange(0, 12));
  expect(s.player.speed, inInclusiveRange(0.25, 4.0));
  expect(s.player.pitch, inInclusiveRange(0.5, 2.0));
  expect(s.player.loudnessDb, inInclusiveRange(0, 10));
  expect(s.player.eqGains.every((g) => g.isFinite && g.abs() <= 15), isTrue);
  expect(s.lyricsOffsets.values.every((v) => v.abs() <= 10000), isTrue);
  expect(s.player.playCounts.values.every((v) => v >= 0), isTrue);
  if (s.fixedAccent != null) {
    expect(s.fixedAccent!.a, 1.0, reason: 'accent must be opaque');
  }
  // Whatever state an import produced, exporting it must work
  // and the export must itself be importable.
  final exported = s.exportBackup();
  expect(() => jsonDecode(exported), returnsNormally);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final rng = Random(20261231);

  group('backup import fuzz', () {
    test('random field mutations never throw, state stays sane', () {
      final junk = <Object?>[
        null,
        true,
        false,
        0,
        -1,
        1e30,
        -1e30,
        3.7,
        '',
        'NaN',
        'dark',
        '🎵' * 100,
        <Object?>[],
        <Object?>[1, 'x', null, true],
        <String, Object?>{'a': 1},
        '{"name":"A","songIds":[1,2]}',
        '[{"name":"A","songIds":["1"]}]',
        'not json',
        '{"1":999999999999,"2":"x"}',
      ];
      final base = jsonDecode(makeState().exportBackup()) as Map;
      final keys = base.keys.cast<String>().toList();
      final s = makeState();
      for (var n = 0; n < 250; n++) {
        final m = Map<String, dynamic>.from(base);
        for (var k = 0; k < 4; k++) {
          final key = keys[rng.nextInt(keys.length)];
          if (rng.nextInt(5) == 0) {
            m.remove(key);
          } else {
            m[key] = junk[rng.nextInt(junk.length)];
          }
        }
        m['app'] = 'Orbital'; // keep it a backup; fields are junk
        final ok = s.importBackup(jsonEncode(m));
        expect(ok, isTrue);
        expectSane(s);
      }
    });

    test('random text corruption never throws', () {
      final valid = makeState().exportBackup();
      final s = makeState();
      const chars = '{}[]",:0123456789truefalsnOrbital \uFEFF\u0000';
      for (var n = 0; n < 250; n++) {
        var text = valid;
        switch (rng.nextInt(3)) {
          case 0: // truncate
            text = text.substring(0, rng.nextInt(text.length));
          case 1: // splice junk in
            final at = rng.nextInt(text.length);
            text =
                text.substring(0, at) +
                List.generate(
                  rng.nextInt(20),
                  (_) => chars[rng.nextInt(chars.length)],
                ).join() +
                text.substring(at);
          default: // pure junk
            text = List.generate(
              rng.nextInt(200),
              (_) => chars[rng.nextInt(chars.length)],
            ).join();
        }
        expect(() => s.importBackup(text), returnsNormally);
        expectSane(s);
      }
    });

    test('BOM-prefixed backup (Windows editor) imports', () {
      final a = makeState()..glassIntensity = 0.42;
      final b = makeState();
      expect(b.importBackup('\uFEFF${a.exportBackup()}'), isTrue);
      expect(b.glassIntensity, 0.42);
    });

    test('playlists as a JSON list (not double-encoded) import', () {
      final s = makeState();
      final ok = s.importBackup(
        jsonEncode({
          'app': 'Orbital',
          'playlists': [
            {
              'name': 'Hand edited',
              'songIds': [1, '2', 3.0, null, ''],
            },
          ],
          'smartPlaylists': [
            {
              'name': 'Smart',
              'matchAll': 'false',
              'rules': [
                {'field': 'futureField', 'text': 'x'},
              ],
            },
          ],
          'savedQueues': [
            {
              'name': 'Q',
              'songIds': [7, '8'],
              'index': 99,
            },
          ],
          'favorites': [1, '2'],
          'history': [3, '4'],
        }),
      );
      expect(ok, isTrue);
      expect(s.playlists.single.name, 'Hand edited');
      // Numeric MediaStore ids coerce like Song.fromMap does.
      expect(s.playlists.single.songIds, ['1', '2', '3']);
      expect(s.savedQueues.single.songIds, ['7', '8']);
      expect(s.savedQueues.single.index, 1);
      expect(s.player.favorites, {'1', '2'});
      expect(s.player.history, ['3', '4']);
      // Unknown future smart field must not become match-all,
      // and a string "false" is not a bool.
      final smart = s.smartPlaylists.single;
      expect(smart.matchAll, isTrue);
      final songs = [mk('1'), mk('2')];
      expect(
        smart.evaluate(songs, playCounts: {}, favorites: {}),
        isEmpty,
        reason: 'unknown rule matches nothing, not everything',
      );
    });

    test('transparent fixed accent is forced opaque', () {
      final s = makeState();
      expect(
        s.importBackup(
          jsonEncode({'app': 'Orbital', 'fixedAccent': 0x00112233}),
        ),
        isTrue,
      );
      expect(s.fixedAccent, const Color(0xFF112233));
    });

    test('huge / empty edited lyrics are bounded on import', () {
      final s = makeState();
      expect(
        s.importBackup(
          jsonEncode({
            'app': 'Orbital',
            'editedLyrics': {
              '1': 'x' * (2 * 1024 * 1024),
              '2': '  ',
              '3': '[00:01]hi',
            },
          }),
        ),
        isTrue,
      );
      expect(s.editedLyrics['1']!.length, lessThanOrEqualTo(512 * 1024));
      expect(s.editedLyrics.containsKey('2'), isFalse);
      expect(s.editedLyrics['3'], '[00:01]hi');
    });
  });

  group('settings persistence fuzz', () {
    test(
      'corrupt lyricsOffsets does not wipe editedLyrics (or reverse)',
      () async {
        SharedPreferences.setMockInitialValues({
          'lyricsOffsets': 'not json{{{',
          'editedLyrics': '{"1":"[00:01.00]hi"}',
        });
        var s = makeState();
        await s.init(demoSongs: const []);
        expect(s.editedLyrics['1'], '[00:01.00]hi');

        SharedPreferences.setMockInitialValues({
          'lyricsOffsets': '{"1":250}',
          'editedLyrics': 'not json{{{',
        });
        s = makeState();
        await s.init(demoSongs: const []);
        expect(s.lyricsOffsets['1'], 250);
      },
    );

    test('transparent saved accent loads opaque; pill stays sane', () async {
      SharedPreferences.setMockInitialValues({
        'fixedAccent': 0x00112233,
        'pill': ['home', 'home', 'bogus'],
      });
      final s = makeState();
      await s.init(demoSongs: const []);
      expect(s.fixedAccent, const Color(0xFF112233));
      expectSane(s);
    });

    test('setPill rejects empty/duplicate/oversize rails', () {
      final s = makeState();
      final before = List.of(s.pill);
      s.setPill([]);
      expect(s.pill, before);
      s.setPill([Section.home]);
      expect(s.pill, before);
      s.setPill([
        Section.home,
        Section.home,
        Section.music,
        Section.albums,
        Section.artists,
        Section.genres,
        Section.folders,
      ]);
      expect(s.pill.length, inInclusiveRange(2, 5));
      expect(s.pill.toSet().length, s.pill.length);
    });

    test('saveEditedLyrics bounds stored size', () {
      final s = makeState();
      s.saveEditedLyrics(mk('1'), 'y' * (2 * 1024 * 1024));
      expect(s.editedLyrics['1']!.length, lessThanOrEqualTo(512 * 1024));
    });

    test('name truncation never splits a surrogate pair', () {
      final name = '${'a' * 499}😀${'b' * 10}';
      final decoded = Playlist.decodeAll(
        jsonEncode([
          {
            'name': name,
            'songIds': ['1'],
          },
        ]),
      );
      final units = decoded.single.name.codeUnits;
      expect(
        units.last,
        isNot(inInclusiveRange(0xD800, 0xDBFF)),
        reason: 'no lone high surrogate at the cut',
      );
      final smart = SmartPlaylist.decodeAll(
        jsonEncode([
          {
            'name': name,
            'rules': [
              {'field': 'artist', 'text': '${'a' * 199}😀x'},
            ],
          },
        ]),
      );
      expect(
        smart.single.rules.single.text.codeUnits.last,
        isNot(inInclusiveRange(0xD800, 0xDBFF)),
      );
    });
  });

  group('M3U import/export fuzz', () {
    final library = [
      mk('a', path: '/music/AlbumA/song.mp3', title: 'Song', artist: 'A'),
      mk('b', path: '/music/AlbumB/song.mp3', title: 'Song', artist: 'B'),
      mk('c', path: '/music/My Song.mp3', title: 'Mine', artist: 'C'),
      mk('d', title: 'Pathless', artist: 'D'),
    ];

    test('CR-only line endings parse', () {
      final out = parseM3u(
        '#EXTM3U\r/music/AlbumA/song.mp3\r/music/My Song.mp3\r',
        library,
      );
      expect(out.map((s) => s.id), ['a', 'c']);
    });

    test('same filename disambiguated by folder suffix', () {
      expect(parseM3u('AlbumB/song.mp3\n', library).map((s) => s.id), ['b']);
      expect(
        parseM3u('C:\\Music\\AlbumB\\song.mp3\n', library).map((s) => s.id),
        ['b'],
      );
      expect(parseM3u('../AlbumA/song.mp3\n', library).map((s) => s.id), ['a']);
    });

    test('percent-encoded full path matches', () {
      expect(parseM3u('/music/My%20Song.mp3\n', library).map((s) => s.id), [
        'c',
      ]);
    });

    test('EXTINF attributes with quoted commas keep the label', () {
      final out = parseM3u(
        '#EXTM3U\n'
        '#EXTINF:-1 tvg-id="x,y" group-title="a,b",C - Mine\n'
        'https://example.com/stream\n',
        library,
      );
      expect(out.map((s) => s.id), ['c']);
    });

    test('label-only entries match; pathless export round-trips', () {
      final out = parseM3u(
        '#EXTM3U\n#EXTINF:180,D - Pathless\n#EXTINF:180,C - Mine\n',
        library,
      );
      expect(out.map((s) => s.id), ['d', 'c']);
      final back = parseM3u(exportM3u([library[3], library[2]]), library);
      expect(back.map((s) => s.id), ['d', 'c']);
    });

    test('#PLAYLIST name is readable for import', () {
      expect(
        parseM3uName('#EXTM3U\n#PLAYLIST:Night Drive\n/x.mp3\n'),
        'Night Drive',
      );
      expect(parseM3uName('#EXTM3U\n/x.mp3\n'), isNull);
      expect(parseM3uName('#PLAYLIST:  \n'), isNull);
    });

    test('mutations of an exported M3U never throw', () {
      final exported = exportM3u(library, name: 'Mix 🎵');
      for (var n = 0; n < 300; n++) {
        final lines = exported.split('\n')..shuffle(rng);
        final text = lines.join(['\n', '\r\n', '\r'][rng.nextInt(3)]);
        final out = parseM3u(text, library);
        expect(out.every(library.contains), isTrue);
      }
    });
  });

  group('lyrics import fuzz', () {
    test('offset tag also shifts enhanced word tags', () {
      final l = parseLrc(
        '[offset:+1000]\n[00:05.00]<00:05.00>hello <00:06.00>world',
      );
      expect(l.lines.single.start, const Duration(seconds: 4));
      expect(l.lines.single.words.first.start, const Duration(seconds: 4));
      expect(l.lines.single.words.last.start, const Duration(seconds: 5));
    });

    test('text before first word tag is kept', () {
      final l = parseLrc('[00:01.00]Hello <00:02.00>world');
      expect(l.lines.single.text, 'Hello world');
    });

    test('h:mm:ss timestamps (long mixes) parse', () {
      final l = parseLrc(
        '[1:02:03.50]late line\n[1:02:07.00]<1:02:07.00>word',
        trackDuration: const Duration(hours: 2),
      );
      expect(l.synced, isTrue);
      expect(
        l.lines.first.start,
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 500),
      );
      expect(
        l.lines.last.words.single.start,
        const Duration(hours: 1, minutes: 2, seconds: 7),
      );
    });

    test('CR-only line endings parse', () {
      final l = parseLrc('[00:01.00]one\r[00:02.00]two\r');
      expect(l.lines.map((e) => e.text), ['one', 'two']);
    });

    test('timestamp x word blowup is bounded', () {
      // 1000 repeat timestamps on one 1000-word line would
      // expand to 1M word objects without a global budget.
      final tags = List.generate(
        1000,
        (i) => '[${i ~/ 60}:${(i % 60).toString().padLeft(2, '0')}.00]',
      ).join();
      final text = '$tags${List.filled(1000, 'word').join(' ')}';
      final l = parseLrc(text);
      final totalWords = l.lines.fold<int>(
        0,
        (a, line) => a + line.words.length,
      );
      expect(totalWords, lessThanOrEqualTo(300000));
    });

    test('plain-text and single-line word floods are bounded', () {
      final plain = parseLrc(List.filled(200000, 'la').join('\n'));
      expect(plain.lines.length, lessThanOrEqualTo(50000));
      final oneLine = parseLrc(
        '[00:01.00]${List.filled(100000, 'w').join(' ')}',
      );
      expect(oneLine.lines.single.words.length, lessThanOrEqualTo(5000));
      final enhanced = parseLrc(
        '[00:01.00]${List.filled(50000, '<00:01.00>w').join(' ')}',
      );
      expect(enhanced.lines.single.words.length, lessThanOrEqualTo(5000));
    });

    test('random LRC mutations keep timing invariants', () {
      const fragments = [
        '[00:01.00]hello world',
        '[offset:+500]',
        '[1:02:03.00]late',
        '[00:02.00]<00:02.00>a <00:01.00>b',
        '[ti:Title]',
        'plain line 🎵',
        '[99:99.99]overflow',
        '[]<>[::]junk',
        '[00:03.00]',
        '',
      ];
      for (var n = 0; n < 300; n++) {
        final text = List.generate(
          rng.nextInt(30),
          (_) => fragments[rng.nextInt(fragments.length)],
        ).join(['\n', '\r\n', '\r'][rng.nextInt(3)]);
        final l = parseLrc(text, trackDuration: const Duration(minutes: 5));
        var prev = Duration.zero;
        for (final line in l.lines) {
          if (l.synced) {
            expect(line.start, greaterThanOrEqualTo(prev));
            prev = line.start;
          }
          expect(line.end, greaterThanOrEqualTo(line.start));
          for (final w in line.words) {
            expect(w.end, greaterThanOrEqualTo(w.start));
            if (l.synced) {
              expect(w.start, greaterThanOrEqualTo(line.start));
              expect(w.end, lessThanOrEqualTo(line.end));
            }
          }
        }
      }
    });
  });
}
