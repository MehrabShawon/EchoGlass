// v1.1.7 build 8 (Booming Music inspiration): playlist identity —
// descriptions, mosaic cover colour presets, meta labels, and the
// unified glass song-info sheet. Inspiration only; no Booming code
// or assets (GPL-3.0).
import 'package:echoglass/controller.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/playlist_identity.dart';
import 'package:echoglass/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Song _song(String id, int minutes) => Song(
  id: id,
  uri: 'test://$id',
  path: '',
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  folder: 'Music',
  durationMs: minutes * 60000,
);

void main() {
  group('playlist identity model', () {
    test('old saved playlists load with empty description, auto cover', () {
      final p = Playlist.fromJson({
        'name': 'Legacy',
        'songIds': ['a', 'b'],
      });
      expect(p.description, '');
      expect(p.coverIndex, -1);
      expect(p.songIds, ['a', 'b']);
    });

    test('description and cover survive a JSON round trip', () {
      final p = Playlist(
        'Night Drive',
        ['a'],
        description: 'Late roads.',
        coverIndex: 2,
      );
      final back = Playlist.fromJson(p.toJson());
      expect(back.description, 'Late roads.');
      expect(back.coverIndex, 2);
    });
  });

  group('cover presets', () {
    test('every preset is four solid saturated quadrants', () {
      expect(playlistCoverPresets.length, 8);
      for (final preset in playlistCoverPresets) {
        expect(preset.quadrants.length, 4, reason: preset.name);
        for (final color in preset.quadrants) {
          final hsl = HSLColor.fromColor(color);
          expect(hsl.saturation, greaterThan(0.35), reason: preset.name);
          // No ash/grey quadrant and no near-black wash.
          expect(hsl.lightness, inInclusiveRange(0.25, 0.75));
        }
      }
    });

    test('auto cover is stable per name; explicit index wins', () {
      expect(
        effectiveCoverIndex('Night Drive', -1),
        effectiveCoverIndex('Night Drive', -1),
      );
      expect(effectiveCoverIndex('Night Drive', 5), 5);
      // Out-of-range stored values fall back to auto, never crash.
      expect(
        effectiveCoverIndex('Night Drive', 99),
        effectiveCoverIndex('Night Drive', -1),
      );
    });
  });

  group('description + meta labels', () {
    test('description is trimmed, collapsed and capped', () {
      expect(normalizePlaylistDescription('  late   roads\n'), 'late roads');
      expect(normalizePlaylistDescription('x' * 200).length, 120);
      expect(normalizePlaylistDescription('   '), '');
    });

    test('meta label counts songs and total time', () {
      expect(playlistMetaLabel(const []), 'No songs yet');
      expect(playlistMetaLabel([_song('a', 3)]), '1 song • 3 min');
      expect(
        playlistMetaLabel([_song('a', 40), _song('b', 25)]),
        '2 songs • 1 h 5 min',
      );
      expect(playlistMetaLabel([_song('a', 120)]), '1 song • 2 h');
    });
  });

  group('controller', () {
    test('updatePlaylistIdentity normalizes and clamps', () {
      final c = AppController();
      final p = Playlist('Mix', []);
      c.playlists = [p];
      c.updatePlaylistIdentity(p, description: '  hi   there ', coverIndex: 3);
      expect(p.description, 'hi there');
      expect(p.coverIndex, 3);
      c.updatePlaylistIdentity(p, description: '', coverIndex: 42);
      expect(p.coverIndex, -1);
    });
  });

  testWidgets('PlaylistCover renders mosaic + glass badge symmetrically', (
    tester,
  ) async {
    final c = AppController();
    await tester.pumpWidget(
      GlassScope(
        settings: c.glass,
        child: MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: PlaylistCover(
                c,
                songs: [_song('a', 3), _song('b', 4)],
                preset: playlistCoverPresets.first,
                size: 80,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final cover = find.byKey(const Key('playlist-cover'));
    expect(cover, findsOneWidget);
    expect(tester.getSize(cover), const Size(80, 80));
    // Badge icon centred on the mosaic.
    final icon = find.byIcon(Icons.queue_music_rounded);
    expect(icon, findsOneWidget);
    expect(tester.getCenter(icon), tester.getCenter(cover));
  });

  testWidgets('song info sheet shows genre and year when tagged', (
    tester,
  ) async {
    final c = AppController();
    const song = Song(
      id: 'tagged',
      uri: 'test://tagged',
      path: '/music/tagged.mp3',
      title: 'Tagged Song',
      artist: 'Artist',
      album: 'Album',
      folder: 'Music',
      durationMs: 180000,
      genre: 'Synthwave',
      year: 2024,
    );
    await tester.pumpWidget(
      GlassScope(
        settings: c.glass,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showSongDetails(context, c, song),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Synthwave'), findsOneWidget);
    expect(find.text('2024'), findsOneWidget);
    expect(find.text('Genre'), findsOneWidget);
  });
}
