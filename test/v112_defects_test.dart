// v1.1.2: Maximoff's seven defects from the v1.1.1 screenshot.
import 'dart:math' as math;

import 'package:echoglass/controller.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/library_screen.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

AppController _c() {
  final c = AppController();
  c.loadingLibrary = false;
  c.permissionGranted = true;
  c.songs = [demoSong];
  return c;
}

Widget _app(AppController c, Widget home) => GlassScope(
  settings: c.glass,
  child: MaterialApp(home: Scaffold(body: home)),
);

void main() {
  test('liquid is clearer than frosted; frosted is matte at any percent', () {
    final g = GlassSettings()..setPercent(5);
    expect(g.blurSigma, lessThan(10)); // liquid: displacement-first
    expect(g.frostedBlurSigma, greaterThan(14)); // frosted: matte
    g.setPercent(100);
    expect(g.blurSigma, greaterThan(24)); // percent end = frosted
  });

  testWidgets('badge fully inside the circular ring (not just the box)', (
    tester,
  ) async {
    final c = _c();
    await tester.pumpWidget(_app(c, Center(child: NowPlayingCircle(c))));
    final glass = tester.getRect(find.byType(Glass));
    final badge = tester.getRect(find.byKey(const Key('now-playing-badge')));
    final centre = glass.center;
    final radius = glass.width / 2;
    // Farthest badge point from centre must stay inside the ring with
    // margin — the old right/bottom-3 badge reached 40.7px vs a 35px
    // radius and the circular clip cut it (flagged twice).
    final d = (badge.center - centre).distance + badge.width / 2;
    expect(d, lessThan(radius - 2));
    expect(math.sqrt(2), greaterThan(1)); // geometry sanity
  });

  testWidgets('sort button absent on Home, present in Songs', (tester) async {
    final c = _c();
    await tester.pumpWidget(_app(c, LibraryScreen(c)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.sort_rounded), findsNothing);
    expect(find.text('Try letter-synced lyrics'), findsNothing);
    expect(find.text('Smart playlists'), findsNothing);
    expect(find.text('Your Wrapped'), findsWidgets);

    final c2 = _c();
    await tester.pumpWidget(
      _app(c2, LibraryScreen(c2, key: UniqueKey(), initialSection: 'songs')),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.sort_rounded), findsOneWidget);
  });

  testWidgets('lyrics intro shows once on fresh setup, never again', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final c = _c()..lyricsIntroSeen = false;
    await tester.pumpWidget(_app(c, LibraryScreen(c)));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('Letter-synced lyrics'), findsOneWidget);
    await tester.ensureVisible(find.text('Got it'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(OutlinedButton, 'Got it'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(seconds: 3));
    expect(c.lyricsIntroSeen, isTrue);
    expect(find.text('Letter-synced lyrics'), findsNothing);

    // Seen users never get it again (fresh app/navigator).
    final c2 = _c();
    await tester.pumpWidget(
      GlassScope(
        key: UniqueKey(),
        settings: c2.glass,
        child: MaterialApp(home: Scaffold(body: LibraryScreen(c2))),
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('Letter-synced lyrics'), findsNothing);
  });

  testWidgets('playing row is frosted, other rows liquid', (tester) async {
    final c = _c();
    c.queue = [demoSong];
    c.queueIndex = 0;
    final other = Song(
      id: 'x1',
      uri: '',
      path: '',
      title: 'Other',
      artist: 'A',
      album: 'B',
      folder: '',
      durationMs: 1000,
      dateAdded: 1,
      genre: '',
      year: 2026,
    );
    await tester.pumpWidget(
      _app(
        c,
        ListView(
          children: [
            SongTile(c, demoSong, onTap: () {}),
            SongTile(c, other, onTap: () {}),
          ],
        ),
      ),
    );
    final styles = tester
        .widgetList<Glass>(find.byType(Glass))
        .map((g) => g.style)
        .toList();
    expect(styles, [GlassStyle.frosted, GlassStyle.liquid]);
    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
  });
}
