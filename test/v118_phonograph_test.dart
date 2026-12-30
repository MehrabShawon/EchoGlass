// v1.1.8 Phonograph Plus build: colour-header detail pages.
// Pure-logic tests for band colour derivation / contrast / subtitles,
// plus widget tests that the header composes as designed (solid band,
// centred artwork, floating glass actions overlapping the band edge,
// band-tinted Songs chip) and playlist pages keep their mosaic header.
import 'package:echoglass/controller.dart';
import 'package:echoglass/detail_header.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/library_screen.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/playlist_identity.dart';
import 'package:echoglass/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Song _song(
  int i, {
  String artist = 'The Colourists',
  String album = 'Solid State',
  String folder = 'Music/Solid State',
  int year = 2024,
  int durationMs = 210000,
}) => Song(
  id: 'v118-$i',
  uri: 'preview://v118-$i',
  path: '',
  title: 'Track $i',
  artist: artist,
  album: album,
  folder: folder,
  durationMs: durationMs,
  year: year,
  dateAdded: 2000 + i,
);

void main() {
  group('detail band colour', () {
    test('white text clears AA on bands from light artwork colours', () {
      // Pale / bright artwork seeds are the failure mode: a naive
      // "use the artwork colour" band leaves white text unreadable.
      const lightSeeds = [
        Color(0xFFFFE082), // pale yellow
        Color(0xFFFFF59D), // light yellow
        Color(0xFFFFFFFF), // white art
        Color(0xFFF8BBD0), // pastel pink
        Color(0xFFB2EBF2), // pale cyan
        Color(0xFFCCFF90), // light green
        Color(0xFFFFCC80), // light orange
      ];
      for (final seed in lightSeeds) {
        final band = detailBandColor(seed, title: 'Solid State');
        expect(
          contrastRatio(band, Colors.white),
          greaterThanOrEqualTo(4.5),
          reason: 'seed $seed -> band $band must keep white text AA',
        );
      }
    });

    test('band is solid saturated colour, never ash/grey', () {
      const seeds = [
        Color(0xFF6C3CE9),
        Color(0xFFE93C8A),
        Color(0xFF808080), // grey art: hue must come from the title
        Color(0xFF101010), // near-black art
        Color(0xFF1FB6A6),
      ];
      for (final seed in seeds) {
        final band = detailBandColor(seed, title: 'Solid State');
        final hsl = HSLColor.fromColor(band);
        expect(hsl.saturation, greaterThanOrEqualTo(0.55), reason: '$seed');
        expect(hsl.lightness, inInclusiveRange(0.14, 0.46), reason: '$seed');
        expect(band.a, 1.0);
      }
    });

    test('grey artwork still gets a unique colour per title', () {
      final a = detailBandColor(const Color(0xFF9E9E9E), title: 'Alpha');
      final b = detailBandColor(const Color(0xFF9E9E9E), title: 'Beta');
      expect(a, isNot(b));
      // Same title, same colour every time (stable identity).
      expect(detailBandColor(const Color(0xFF9E9E9E), title: 'Alpha'), a);
    });

    test('hue of a colourful seed is preserved', () {
      final band = detailBandColor(const Color(0xFFE93C8A), title: 'X');
      final hue = HSLColor.fromColor(band).hue;
      expect((hue - 335).abs(), lessThan(12));
    });

    test('chip colour is darker than band and AA for white text', () {
      for (final seed in const [
        Color(0xFFFFE082),
        Color(0xFF6C3CE9),
        Color(0xFF1FB6A6),
      ]) {
        final band = detailBandColor(seed, title: 'Solid State');
        final chip = detailChipColor(band);
        expect(
          HSLColor.fromColor(chip).lightness,
          lessThan(HSLColor.fromColor(band).lightness),
        );
        expect(contrastRatio(chip, Colors.white), greaterThanOrEqualTo(4.5));
      }
    });

    test('fallback seed differs per title and stays saturated', () {
      const primary = Color(0xFF8A7CFF);
      final a = fallbackDetailSeed(primary, 'Alpha');
      final b = fallbackDetailSeed(primary, 'Beta');
      expect(a, isNot(b));
      expect(HSLColor.fromColor(a).saturation, greaterThan(0.6));
    });
  });

  group('detail header text', () {
    test('album subtitle is artist + agreed year', () {
      final songs = [_song(1), _song(2), _song(3)];
      expect(
        detailSubtitle(GroupKind.album, 'Solid State', songs),
        'The Colourists • 2024',
      );
    });

    test('album subtitle drops year when tracks have none', () {
      final songs = [_song(1, year: 0), _song(2, year: 0)];
      expect(
        detailSubtitle(GroupKind.album, 'Solid State', songs),
        'The Colourists',
      );
    });

    test('artist subtitle counts albums', () {
      final songs = [_song(1), _song(2), _song(3, album: 'Second Record')];
      expect(
        detailSubtitle(GroupKind.artist, 'The Colourists', songs),
        '2 albums',
      );
      expect(
        detailSubtitle(GroupKind.artist, 'The Colourists', [_song(1)]),
        '1 album',
      );
    });

    test('folder subtitle shows path only when it adds information', () {
      expect(
        detailSubtitle(GroupKind.folder, 'Solid State', [_song(1)]),
        'Music/Solid State',
      );
      expect(
        detailSubtitle(GroupKind.folder, 'Music/Solid State', [_song(1)]),
        isNull,
      );
    });

    test('count and duration labels', () {
      expect(detailCountLabel([_song(1)]), '1 song');
      expect(detailCountLabel([_song(1), _song(2)]), '2 songs');
      expect(detailDurationLabel([_song(1)]), '3 min');
      expect(
        detailDurationLabel([for (var i = 0; i < 20; i++) _song(i)]),
        '1 h 10 min',
      );
      expect(detailDurationLabel(const []), 'under a minute');
    });

    test('empty group has no subtitle', () {
      expect(detailSubtitle(GroupKind.album, 'X', const []), isNull);
    });
  });

  group('colour header composition', () {
    Future<AppController> pumpGroup(
      WidgetTester tester, {
      required GroupKind kind,
      required String title,
      required List<Song> songs,
      PlaylistCoverPreset? coverPreset,
    }) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final c = AppController();
      c.glass.percent = 5;
      c.loadingLibrary = false;
      c.permissionGranted = true;
      c.songs = songs;
      final scheme = schemeFromSeed(paletteSeeds.first.color);
      await tester.pumpWidget(
        GlassScope(
          settings: c.glass,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: scheme,
              scaffoldBackgroundColor: Colors.black,
            ),
            home: GroupScreen(
              c,
              title: title,
              songs: songs,
              kind: kind,
              coverPreset: coverPreset,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      return c;
    }

    testWidgets('album page: band, centred art, glass actions on edge', (
      tester,
    ) async {
      final songs = [for (var i = 1; i <= 6; i++) _song(i)];
      await pumpGroup(
        tester,
        kind: GroupKind.album,
        title: 'Solid State',
        songs: songs,
      );
      expect(find.byKey(const Key('detail-header-band')), findsOneWidget);
      expect(find.text('ALBUM'), findsOneWidget);
      expect(find.text('Solid State'), findsOneWidget);
      expect(find.text('The Colourists • 2024'), findsOneWidget);
      expect(find.text('6 songs'), findsOneWidget);
      expect(find.text('Songs'), findsOneWidget);

      // Floating actions straddle the band's bottom edge: their
      // vertical centre sits on (within a few px of) the band edge,
      // so saturated colour is behind the top half of the glass.
      final bandRect = tester.getRect(
        find.byKey(const Key('detail-header-band')),
      );
      for (final label in ['Play all', 'Shuffle']) {
        final rect = tester.getRect(find.byKey(Key('detail-action-$label')));
        expect(rect.center.dy, closeTo(bandRect.bottom, 4), reason: label);
        expect(rect.width, closeTo(148, 2), reason: '$label equal width');
      }
      // Pair is centred on screen (symmetrical).
      final play = tester.getRect(
        find.byKey(const Key('detail-action-Play all')),
      );
      final shuffle = tester.getRect(
        find.byKey(const Key('detail-action-Shuffle')),
      );
      expect((play.left + shuffle.right) / 2, closeTo(412 / 2, 2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('artist page: circular art + album count subtitle', (
      tester,
    ) async {
      final songs = [_song(1), _song(2), _song(3, album: 'Second Record')];
      await pumpGroup(
        tester,
        kind: GroupKind.artist,
        title: 'The Colourists',
        songs: songs,
      );
      expect(find.text('ARTIST'), findsOneWidget);
      expect(find.text('2 albums'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('playlist page keeps mosaic header, no colour band', (
      tester,
    ) async {
      final songs = [for (var i = 1; i <= 4; i++) _song(i)];
      await pumpGroup(
        tester,
        kind: GroupKind.generic,
        title: 'Night Drive',
        songs: songs,
        coverPreset: playlistCoverPresets.first,
      );
      expect(find.byKey(const Key('detail-header-band')), findsNothing);
      expect(find.byKey(const Key('playlist-cover')), findsOneWidget);
      expect(find.textContaining('Play all'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('empty album page still renders header without actions', (
      tester,
    ) async {
      await pumpGroup(
        tester,
        kind: GroupKind.album,
        title: 'Empty Album',
        songs: const [],
      );
      expect(find.byKey(const Key('detail-header-band')), findsOneWidget);
      expect(find.byKey(const Key('detail-action-Play all')), findsNothing);
      expect(find.text('Nothing here yet.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
