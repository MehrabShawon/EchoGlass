import 'dart:convert';

import 'package:echoglass/app.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

AppState makeState() =>
    AppState(PlayerController(EchoAudioHandler(AudioPlayer())));

Song song(String id, int durationMs) => Song(
  id: id,
  uri: 'content://$id',
  path: '/music/$id.mp3',
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  albumId: 0,
  durationMs: durationMs,
  folder: '/music',
  dateAdded: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('backup', () {
    test('round-trips settings, playlists, favorites, lyrics', () {
      final a = makeState();
      a.glassIntensity = 0.42;
      a.appearanceMode = AppearanceMode.light;
      a.lightBackground = BackgroundVisual.sunsetVinyl;
      a.hideShortTracks = true;
      a.fixedAccent = const Color(0xFFEA580C);
      a.playlists = [
        Playlist(name: 'Night', songIds: ['1', '2']),
      ];
      a.player.favorites.addAll(['1', '3']);
      a.lyricsOffsets = {'1': 250};
      a.editedLyrics = {'1': '[00:01.00]hello'};
      a.player.playCounts['1'] = 7;
      a.player.crossfadeSecs = 4;
      final backup = a.exportBackup();

      final b = makeState();
      expect(b.importBackup(backup), isTrue);
      expect(b.glassIntensity, 0.42);
      expect(b.appearanceMode, AppearanceMode.light);
      expect(b.lightBackground, BackgroundVisual.sunsetVinyl);
      expect(b.hideShortTracks, isTrue);
      expect(b.fixedAccent, const Color(0xFFEA580C));
      expect(b.playlists.single.name, 'Night');
      expect(b.playlists.single.songIds, ['1', '2']);
      expect(b.player.favorites, {'1', '3'});
      expect(b.lyricsOffsets['1'], 250);
      expect(b.editedLyrics['1'], '[00:01.00]hello');
      expect(b.player.playCounts['1'], 7);
      expect(b.player.crossfadeSecs, 4);
    });

    test('rejects non-Orbital and corrupt text, changing nothing', () {
      final s = makeState();
      s.glassIntensity = 0.3;
      expect(s.importBackup('not json'), isFalse);
      expect(s.importBackup('{"app":"Other"}'), isFalse);
      expect(s.importBackup('[1,2]'), isFalse);
      expect(s.glassIntensity, 0.3);
    });

    test('hostile backup values are clamped, never crash', () {
      final s = makeState();
      final hostile = jsonEncode({
        'app': 'Orbital',
        'glass': 999,
        'appearanceMode': 'bogus',
        'pill': ['home'],
        'favorites': [1, 'x', null],
        'lyricsOffsets': {'1': 999999, '2': 'no'},
        'playCounts': {'1': -5, '2': 3},
        'crossfadeSecs': -10,
        'eqGains': [999, 'x', null],
        'loudnessDb': 999,
      });
      expect(s.importBackup(hostile), isTrue);
      expect(s.glassIntensity, 1.0);
      // Numeric ids coerce (like Song.fromMap), they are not dropped.
      expect(s.player.favorites, {'1', 'x'});
      expect(s.lyricsOffsets, {'1': 10000});
      expect(s.player.playCounts, {'2': 3});
      expect(s.player.crossfadeSecs, 0);
      expect(s.player.eqGains, [15.0, 0.0, 0.0]);
      expect(s.player.loudnessDb, 10);
      expect(s.pill.length, greaterThanOrEqualTo(2));
    });
  });

  group('hide short tracks', () {
    test('filters under 30s everywhere, count reported', () {
      final s = makeState();
      s.songs = [song('1', 9000), song('2', 180000), song('3', 29999)];
      expect(s.songs.length, 3);
      s.setHideShortTracks(true);
      expect(s.songs.map((e) => e.id), ['2']);
      expect(s.hiddenShortCount, 2);
      expect(s.filtered.map((e) => e.id), ['2']);
      s.setHideShortTracks(false);
      expect(s.songs.length, 3);
      expect(s.hiddenShortCount, 0);
    });

    test('exactly 30s stays visible', () {
      final s = makeState();
      s.songs = [song('1', 30000)];
      s.setHideShortTracks(true);
      expect(s.songs.length, 1);
    });
  });
  playCountTests();
}

void playCountTests() {
  group('honest play counting', () {
    test('threshold is min(30s, half track)', () {
      expect(
        PlayerController.playCountThreshold(const Duration(minutes: 4)),
        const Duration(seconds: 30),
      );
      expect(
        PlayerController.playCountThreshold(const Duration(seconds: 40)),
        const Duration(seconds: 20),
      );
      expect(PlayerController.playCountThreshold(Duration.zero), Duration.zero);
    });
  });
}
