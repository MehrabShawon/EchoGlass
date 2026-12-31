import 'dart:convert';
import 'dart:math';

import 'package:echoglass/app.dart';
import 'package:echoglass/cue.dart';
import 'package:echoglass/lrc.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:echoglass/replay_gain.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song mkSong(
  int i, {
  String? title,
  String? artist,
  String? album,
  int durationMs = 180000,
}) => Song(
  id: '$i',
  uri: 'content://media/$i',
  path: '/music/folder${i % 97}/track $i.mp3',
  title: title ?? 'Track $i',
  artist: artist ?? 'Artist ${i % 613}',
  album: album ?? 'Album ${i % 1201}',
  albumId: i % 1201,
  durationMs: durationMs,
  folder: '/music/folder${i % 97}',
  dateAdded: 1700000000 + i,
  genre: ['Rock', 'Jazz', 'Beyoncé', ''][i % 4],
  year: 1950 + i % 76,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // just_audio main channel no-op: queue mutations now activate
  // a pending restore (player.load), whose internal platform
  // init must not throw MissingPluginException in tests.
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('com.ryanheise.just_audio.methods'),
    (call) async {
      if (call.method == 'init') {
        final id = (call.arguments as Map)['id'] as String;
        MockStreamHandlerEventSink? events;
        var index = 0;
        messenger.setMockStreamHandler(
          EventChannel('com.ryanheise.just_audio.events.$id'),
          MockStreamHandler.inline(
            onListen: (args, sink) => events = sink,
            onCancel: (args) {},
          ),
        );
        messenger.setMockStreamHandler(
          EventChannel('com.ryanheise.just_audio.data.$id'),
          MockStreamHandler.inline(
            onListen: (args, sink) {},
            onCancel: (args) {},
          ),
        );
        messenger.setMockMethodCallHandler(
          MethodChannel('com.ryanheise.just_audio.methods.$id'),
          (call) async {
            final args = (call.arguments as Map?) ?? const {};
            if (call.method == 'load' || call.method == 'seek') {
              index =
                  (args['initialIndex'] as int?) ??
                  (args['index'] as int?) ??
                  index;
              events?.success({
                'processingState': 3,
                'updateTime': DateTime.now().millisecondsSinceEpoch,
                'updatePosition': 0,
                'bufferedPosition': 0,
                'duration': 180000000,
                'icyMetadata': null,
                'currentIndex': index,
                'androidAudioSessionId': null,
                'errorCode': null,
                'errorMessage': null,
              });
              return {'duration': 180000000};
            }
            return <String, dynamic>{};
          },
        );
        return null;
      }
      return call.method.startsWith('dispose') ? <String, dynamic>{} : null;
    },
  );
  final rng = Random(20261231);

  group('synthetic large library', () {
    test('20k songs: search, group, M3U and JSON stay correct and fast', () {
      final sw = Stopwatch()..start();
      final songs = List.generate(20000, mkSong);
      // A needle with accents buried at the end.
      songs[19999] = mkSong(
        19999,
        title: 'Café del Mar',
        artist: 'Beyoncé',
        album: 'Résumé',
      );
      expect(searchSongs(songs, 'beyonce cafe resume').single.id, '19999');
      expect(searchSongs(songs, 'artist 42').length, greaterThan(20));
      expect(searchSongs(songs, 'no-such-token-zzz'), isEmpty);

      final state = AppState(PlayerController(EchoAudioHandler(AudioPlayer())));
      state.songs = songs;
      expect(state.byId.length, 20000);
      expect(state.groupBy((s) => s.album, cacheKey: 'album').length, 1202);
      state.query = 'track 19998';
      expect(state.filtered.single.id, '19998');

      final m3u = exportM3u(songs, name: 'Huge\nPlaylist');
      final back = parseM3u(m3u, songs);
      expect(back.length, 20000);
      expect(back.first.id, '0');
      expect(back.last.id, '19999');

      final playlists = [
        Playlist(name: 'All', songIds: songs.map((s) => s.id).toList()),
      ];
      expect(
        Playlist.decodeAll(Playlist.encodeAll(playlists)).single.songIds.length,
        20000,
      );
      sw.stop();
      // Generous ceiling: catches accidental O(n^2) blowups, not CI noise.
      expect(sw.elapsed, lessThan(const Duration(seconds: 20)));
    });
  });

  group('malformed tags / Song.fromMap fuzz', () {
    test('random-typed maps never throw and yield sane fields', () {
      final junk = <Object?>[
        null,
        true,
        0,
        -1,
        3.7,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        1e100,
        -1e100,
        '',
        '  ',
        '<unknown>',
        '42',
        'x' * 5000,
        [],
        {},
        ['a'],
        {'a': 1},
      ];
      const keys = [
        'id',
        'uri',
        'path',
        'title',
        'artist',
        'album',
        'albumId',
        'durationMs',
        'folder',
        'dateAdded',
        'genre',
        'year',
      ];
      for (var n = 0; n < 3000; n++) {
        final m = <dynamic, dynamic>{
          for (final k in keys) k: junk[rng.nextInt(junk.length)],
        };
        final s = Song.fromMap(m);
        expect(s.title, isNotEmpty);
        expect(s.artist, isNotEmpty);
        expect(s.album, isNotEmpty);
        expect(s.durationMs, inInclusiveRange(0, 86400000 * 7));
        expect(s.albumId, greaterThanOrEqualTo(0));
        expect(s.dateAdded, greaterThanOrEqualTo(0));
        expect(s.year, inInclusiveRange(0, 9999));
        expect(fmtDuration(s.duration), isNot(contains('-')));
      }
      // Numeric MediaStore ids must survive as ids (dedupe/artwork).
      expect(Song.fromMap({'id': 42, 'uri': 'content://x'}).id, '42');
    });

    test('fmtDuration handles negative and huge durations', () {
      expect(fmtDuration(const Duration(seconds: -61)), '0:00');
      expect(fmtDuration(const Duration(hours: 100000)), '100000:00:00');
    });
  });

  group('playlist / saved-queue JSON fuzz', () {
    test('random JSON structures never throw, fields bounded', () {
      Object? junkJson(int depth) {
        final r = rng.nextInt(depth > 2 ? 6 : 9);
        return switch (r) {
          0 => null,
          1 => rng.nextBool(),
          2 => rng.nextInt(2000000) - 1000000,
          3 => (rng.nextDouble() - 0.5) * 1e12,
          4 => ['', 'x', 'Song', '1', '🎵' * 50][rng.nextInt(5)],
          5 => List.generate(rng.nextInt(6), (_) => junkJson(depth + 1)),
          _ => {
            for (final k in [
              'name',
              'songIds',
              'index',
              'positionMs',
              'savedAtMs',
            ])
              if (rng.nextBool()) k: junkJson(depth + 1),
          },
        };
      }

      for (var n = 0; n < 2000; n++) {
        final raw = jsonEncode(junkJson(0));
        for (final p in Playlist.decodeAll(raw)) {
          expect(p.name, isNotEmpty);
          expect(p.songIds.every((e) => e.isNotEmpty), isTrue);
        }
        for (final q in SavedQueue.decodeAll(raw)) {
          expect(q.name, isNotEmpty);
          expect(q.songIds, isNotEmpty);
          expect(q.index, inInclusiveRange(0, q.songIds.length - 1));
          expect(q.positionMs, inInclusiveRange(0, 1 << 31));
          expect(q.savedAtMs, greaterThanOrEqualTo(0));
        }
      }
      expect(Playlist.decodeAll('[{"name":"A","songIds":["1"]},'), isEmpty);
      expect(SavedQueue.decodeAll('{"name":"A"}'), isEmpty);
    });
  });

  group('M3U fuzz', () {
    test('random malformed M3U never throws, only library songs', () {
      final library = List.generate(200, mkSong);
      final fragments = [
        '#EXTM3U',
        '#EXTINF:123,Artist - Title',
        '#EXTINF:,',
        '#EXTINF:abc,Track 7',
        '/music/folder7/track 7.mp3',
        'C:\\Music\\track 8.mp3',
        'content://media/9',
        '../relative/track%2010.mp3',
        'https://example.com/track 11.mp3?x=1#frag',
        '',
        '   ',
        '#PLAYLIST:🎵',
        'x' * 10000,
        '\u0000\u0001binary',
        '/nope/missing.mp3',
        'Track 12',
      ];
      for (var n = 0; n < 500; n++) {
        final text = List.generate(
          rng.nextInt(60),
          (_) => fragments[rng.nextInt(fragments.length)],
        ).join(rng.nextBool() ? '\n' : '\r\n');
        final out = parseM3u(text, library);
        expect(out.every(library.contains), isTrue);
      }
    });

    test('export/import round-trips hostile titles', () {
      final songs = [
        mkSong(1, title: 'A\nB\rC', artist: 'X, Y'),
        mkSong(2, title: '#EXTINF:0,fake', artist: ''),
      ];
      final back = parseM3u(exportM3u(songs), songs);
      expect(back.map((s) => s.id), ['1', '2']);
    });
  });

  group('CUE fuzz', () {
    test('mutations and huge numbers never throw; slices valid', () {
      const base = '''
PERFORMER "A"
TITLE "Album"
FILE "album.flac" WAVE
  TRACK 01 AUDIO
    TITLE "One"
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    TITLE "Two"
    INDEX 01 02:00:00
  TRACK 03 AUDIO
    TITLE "Three"
    INDEX 01 04:00:00
''';
      final song = Song(
        id: '9',
        uri: 'content://media/9',
        path: '/music/album.flac',
        title: 'Album',
        artist: 'A',
        album: 'Album',
        albumId: 1,
        durationMs: 360000,
        folder: '/music',
        dateAdded: 0,
      );
      final mutations = <String>[
        base.replaceAll('02:00:00', '99999999999999999999:00:00'),
        base.replaceAll('TRACK 02', 'TRACK 01'), // duplicate number
        base.replaceAll('TRACK 02', 'TRACK 99999999999999999999'),
        base.replaceAll('INDEX 01 02:00:00', 'INDEX 01 02:99:99'),
        base.replaceAll('INDEX 01 02:00:00', 'INDEX\t01\t02:00:00'),
        '$base\nFILE "other.flac" WAVE\n TRACK 04 AUDIO\n INDEX 01 05:00:00\n',
        base.replaceAll('"album.flac"', 'album.flac'),
        base.replaceAll('04:00:00', '05:59:74'),
        '\uFEFF$base',
        base.toLowerCase(),
        'FILE "album.flac" WAVE\n${List.generate(500, (i) => 'TRACK ${i + 1} AUDIO\nINDEX 01 ${i ~/ 60}:${(i % 60).toString().padLeft(2, '0')}:00').join('\n')}',
      ];
      for (final text in mutations) {
        final sheet = parseCue(text);
        if (sheet == null) continue;
        final expanded = expandCue(song, sheet);
        if (expanded == null) continue;
        expect(expanded.map((s) => s.id).toSet().length, expanded.length);
        for (final t in expanded) {
          expect(t.cueStartMs, greaterThanOrEqualTo(0));
          expect(t.cueEndMs, lessThanOrEqualTo(song.durationMs));
          expect(t.durationMs, greaterThan(1000));
        }
      }
      // Random line soup.
      final lines = base.split('\n');
      for (var n = 0; n < 500; n++) {
        final shuffled = [...lines]..shuffle(rng);
        final sheet = parseCue(shuffled.join('\n'));
        if (sheet != null) expandCue(song, sheet);
      }
    });
  });

  group('lyrics fuzz', () {
    test('malformed LRC never throws; timing invariants hold', () {
      final cases = <String>[
        '[99999999999999999999:00.00]Huge',
        '[00:99.999]Seconds overflow',
        '[offset:99999999999999999999]\n[00:01.00]A',
        '[offset:-999999]\n[00:01.00]A',
        '[00:05.00]<00:01.00>early <00:09.00>late <00:03.00>backwards',
        '[00:05.00][00:05.00][00:05.00]Same instant',
        '[00:00.00]${'word ' * 5000}',
        List.generate(
          5000,
          (i) =>
              '[${i ~/ 60}:${(i % 60).toString().padLeft(2, '0')}.00]Line $i',
        ).join('\n'),
        '[00:01.00]<00:02.00>',
        '🎵\u0000[ti:X]\nplain 🎵 line',
        '[00:01.00]A\n[00:01.50]B\n[00:01.50]C',
      ];
      for (final text in cases) {
        final l = parseLrc(text, trackDuration: const Duration(minutes: 10));
        var prev = Duration.zero;
        for (final line in l.lines) {
          expect(line.start, greaterThanOrEqualTo(prev));
          expect(line.end, greaterThanOrEqualTo(line.start));
          prev = line.start;
          for (final w in line.words) {
            expect(w.end, greaterThanOrEqualTo(w.start));
            expect(
              letterActivation(w.start, w.start, w.end),
              inInclusiveRange(0, 1),
            );
          }
        }
        // lineIndexAt agrees with a linear scan at sampled positions.
        for (var s = 0; s <= 600; s += 37) {
          final pos = Duration(seconds: s);
          var expected = -1;
          for (var i = 0; i < l.lines.length; i++) {
            if (pos >= l.lines[i].start) expected = i;
          }
          expect(l.lineIndexAt(pos), expected);
        }
      }
    });
  });

  group('ReplayGain / EQ fuzz', () {
    test('random bytes and extreme values stay finite and bounded', () {
      for (var n = 0; n < 500; n++) {
        final bytes = Uint8List.fromList(
          List.generate(rng.nextInt(4096), (_) => rng.nextInt(256)),
        );
        final rg = parseReplayGain(bytes);
        for (final mode in ReplayGainMode.values) {
          final v = rg.volumeFactor(mode, (rng.nextDouble() - 0.5) * 1e6);
          expect(v.isFinite, isTrue);
          expect(v, inInclusiveRange(0.05, 1.0));
        }
      }
      const extremes = ReplayGain(
        trackGainDb: 999999,
        albumGainDb: -999999,
        trackPeak: 0.0000001,
      );
      expect(
        extremes.volumeFactor(ReplayGainMode.track, double.nan),
        inInclusiveRange(0.05, 1.0),
      );
      expect(
        extremes.volumeFactor(ReplayGainMode.album, double.infinity),
        inInclusiveRange(0.05, 1.0),
      );
      expect(eqPresetGains('Bass', -3), isEmpty);
      expect(eqPresetGains('Nope', 5), [0, 0, 0, 0, 0]);
      expect(fmtFrequency(double.nan), isNot(contains('NaN')));
      expect(fmtFrequency(-440), isNot(contains('-')));
    });
  });

  group('queue operations fuzz', () {
    test('random playNext/add/remove/clear keep queue consistent', () async {
      final controller = PlayerController(EchoAudioHandler(AudioPlayer()));
      final songs = List.generate(30, mkSong);
      await controller.player.setAudioSources(
        songs.take(5).map(sourceFor).toList(),
        initialIndex: 2,
        preload: false,
      );
      controller.queueSongs = songs.take(5).toList();
      controller.current = controller.queueSongs[2];

      for (var n = 0; n < 400; n++) {
        final op = rng.nextInt(4);
        final song = songs[rng.nextInt(songs.length)];
        switch (op) {
          case 0:
            await controller.playNext(song);
          case 1:
            await controller.addToQueue(song);
          case 2:
            await controller.removeFromQueue(
              rng.nextInt(controller.queueSongs.length + 4) - 2,
            );
          case 3:
            if (rng.nextInt(8) == 0) await controller.clearUpNext();
        }
        // Controller queue and just_audio playlist must never desync.
        expect(
          controller.queueSongs.length,
          controller.player.audioSources.length,
          reason: 'desync after op $op at step $n',
        );
        expect(controller.queueSongs, isNotEmpty);
        final idx = controller.player.currentIndex ?? 0;
        expect(idx, inInclusiveRange(0, controller.queueSongs.length - 1));
      }
    });

    test('restoreQueue with empty/out-of-range input is safe', () async {
      final controller = PlayerController(EchoAudioHandler(AudioPlayer()));
      await controller.restoreQueue([], 0, Duration.zero);
      expect(controller.queueSongs, isEmpty);
      final songs = List.generate(3, mkSong);
      await controller.restoreQueue(songs, 99, const Duration(hours: 9));
      expect(controller.queueSongs.length, 3);
      expect(controller.player.currentIndex ?? 0, inInclusiveRange(0, 2));
      await controller.restoreQueue(songs, -5, const Duration(seconds: -9));
      expect(controller.player.currentIndex ?? 0, inInclusiveRange(0, 2));
    });

    test(
      'paused restore index wins over stale platform currentIndex',
      () async {
        final controller = PlayerController(EchoAudioHandler(AudioPlayer()));
        final songs = List.generate(5, mkSong);
        // Regression (quality log 2026-12-31): restoreQueue with
        // preload:false can leave player.currentIndex at 0 while
        // controller.current is the restored song. Queue mutations
        // must follow the restored song, not the stale platform
        // index.
        await controller.restoreQueue(songs, 2, Duration.zero);
        expect(controller.current?.id, '2');
        expect(controller.currentIndex, 2);

        await controller.playNext(mkSong(99));
        expect(controller.queueSongs.map((s) => s.id).toList(), [
          '0',
          '1',
          '2',
          '99',
          '3',
          '4',
        ], reason: 'Play Next inserts after the restored current song');
        expect(controller.currentIndex, 2);

        // Removing the current song is a no-op even when the
        // platform index disagrees.
        await controller.removeFromQueue(2);
        expect(controller.queueSongs.length, 6);
        expect(controller.current?.id, '2');

        // Removing an earlier song shifts the tracked index with
        // the current song.
        await controller.removeFromQueue(0);
        expect(controller.current?.id, '2');
        expect(controller.currentIndex, 1);
        expect(controller.queueSongs[controller.currentIndex].id, '2');

        // Clear-up-next keeps everything through the current song.
        await controller.clearUpNext();
        expect(controller.queueSongs.map((s) => s.id).toList(), ['1', '2']);
        expect(controller.currentIndex, 1);
        expect(
          controller.queueSongs.length,
          controller.player.audioSources.length,
        );
      },
    );

    test('sourceFor survives malformed URIs', () {
      final bad = Song(
        id: 'x',
        uri: 'ht tp://[bad uri',
        path: '',
        title: 'T',
        artist: 'A',
        album: 'B',
        albumId: 0,
        durationMs: -5,
        folder: '',
        dateAdded: 0,
      );
      expect(() => sourceFor(bad), returnsNormally);
      expect(mediaItemFor(bad).duration, Duration.zero);
    });
  });

  group('settings migration fuzz', () {
    test('wrong-typed / extreme prefs never crash init, values sane', () async {
      final junk = <Object>[
        true,
        0,
        -999,
        3.7,
        double.nan,
        double.infinity,
        '',
        'dark',
        'nonsense',
        '🎵',
        <String>[],
        <String>['home', 'bogus', 'home', 'settings'],
        <String>['NaN', 'Infinity', '-999', 'abc'],
        '{"a":1}',
        '[{"name":"A","songIds":["1"]}]',
        'not json',
        '{"1":999999999999,"2":-5,"3":"x"}',
        '{"1":"[00:01.00]hi"}',
      ];
      const keys = [
        'glass',
        'appearanceMode',
        'lightBackground',
        'darkBackground',
        'perSongTheming',
        'fixedAccent',
        'pill',
        'playlists',
        'savedQueues',
        'favorites',
        'lyricsOffsets',
        'editedLyrics',
        'playCounts',
        'crossfadeSecs',
        'history',
        'eqEnabled',
        'eqPreset',
        'eqGains',
        'loudnessDb',
        'replayGainMode',
        'replayGainPreampDb',
        'fadeOnToggle',
        'resumeQueue',
        'resumeIndex',
        'resumePosMs',
      ];
      for (var n = 0; n < 120; n++) {
        SharedPreferences.setMockInitialValues({
          for (final k in keys)
            if (rng.nextBool()) k: junk[rng.nextInt(junk.length)],
        });
        final state = AppState(
          PlayerController(EchoAudioHandler(AudioPlayer())),
        );
        await state.init(demoSongs: List.generate(5, mkSong));
        expect(state.glassIntensity, inInclusiveRange(0.05, 1.0));
        expect(state.pill.length, inInclusiveRange(2, 5));
        expect(state.pill.toSet().length, state.pill.length);
        expect(state.player.crossfadeSecs, inInclusiveRange(0, 12));
        expect(state.player.loudnessDb, inInclusiveRange(0, 10));
        expect(state.player.replayGainPreampDb, inInclusiveRange(-6, 6));
        expect(state.player.eqGains.every((g) => g.isFinite), isTrue);
        expect(
          state.lyricsOffsets.values.every((v) => v.abs() <= 10000),
          isTrue,
        );
        expect(state.player.playCounts.values.every((v) => v >= 0), isTrue);
        expect(state.player.history.length, lessThanOrEqualTo(100));
      }
    });
  });
}
