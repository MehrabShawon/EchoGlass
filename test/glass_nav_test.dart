// v1.0.9: reflective single-layer glass + customizable navigation pill.
import 'package:echoglass/controller.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/library_screen.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/widgets.dart';
import 'package:echoglass/nav_config.dart';
import 'package:echoglass/nav_pill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('reflective glass', () {
    test('reflection streak has a real base alpha at 5% (not scaled to 0)', () {
      // v1.0.8 multiplied by t: ~0.002 at 5%, invisible. v1.0.9 base-led.
      expect(glassReflectionAlpha(0.05, 1.2), greaterThan(0.14));
      expect(glassReflectionAlpha(1.0, 1.2), greaterThan(0.15));
      expect(glassReflectionAlpha(0.05, 0.7), greaterThan(0.08));
      // Narrow band peak stays below wash territory.
      expect(glassReflectionAlpha(1.0, 1.5), lessThanOrEqualTo(0.30));
    });

    test('single outline is bright at 5% and 100%', () {
      // Uniform subtle outline (no white-to-ash gradient stroke).
      expect(glassOutlineAlpha(0.05), inInclusiveRange(0.3, 0.4));
      expect(glassOutlineAlpha(1.0), inInclusiveRange(0.4, 0.5));
      // One colour value for the whole outline, theme-harmonised.
      const painter = GlassOutlinePainter(radius: 36, color: Colors.white);
      expect(painter.color, Colors.white);
    });

    test('lens fill stays near-zero at both ends (no ash)', () {
      final g = GlassSettings();
      g.setPercent(5);
      expect(g.lensFillAlpha, inInclusiveRange(0.02, 0.16)); // clear veil
      // Frosted interior even at 5%: sigma melts background text.
      expect(g.blurSigma, greaterThan(6));
      g.setPercent(100);
      expect(g.lensFillAlpha, inInclusiveRange(0.02, 0.16));
      expect(g.blurSigma, greaterThan(24)); // frost = blur, not fill
    });

    testWidgets('Glass paints exactly one outline', (tester) async {
      final settings = GlassSettings()..setPercent(5);
      await tester.pumpWidget(
        GlassScope(
          settings: settings,
          child: const MaterialApp(
            home: Scaffold(
              body: Center(
                child: Glass(
                  radius: 36,
                  lens: true,
                  padding: EdgeInsets.all(16),
                  child: Text('pill'),
                ),
              ),
            ),
          ),
        ),
      );
      final outlines = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is GlassOutlinePainter,
      );
      expect(outlines, findsOneWidget);
    });
  });

  group('customizable navigation pill', () {
    test('default is Home / Music / Albums / Settings', () {
      expect(navDefaultElements, ['home', 'songs', 'albums', 'settings']);
      expect(navLabel('songs'), 'Music');
    });

    test('sanitize enforces 2-5, dedupes, drops deleted playlists', () {
      expect(sanitizeNavElements(['home', 'settings'], playlistNames: {}), [
        'home',
        'settings',
      ]);
      expect(
        sanitizeNavElements([
          'home',
          'songs',
          'albums',
          'artists',
          'folders',
          'playlists',
        ], playlistNames: {}).length,
        navMaxItems,
      );
      expect(sanitizeNavElements(['home', 'home'], playlistNames: {}), [
        'home',
        'settings',
      ]);
      // Deleted custom playlist disappears gracefully.
      expect(
        sanitizeNavElements(
          ['home', 'playlist:Gone', 'settings'],
          playlistNames: {'Kept'},
        ),
        ['home', 'settings'],
      );
      expect(
        sanitizeNavElements(
          ['home', 'playlist:Kept', 'settings'],
          playlistNames: {'Kept'},
        ),
        ['home', 'playlist:Kept', 'settings'],
      );
      // Settings may be removed (long-press reopens the editor).
      expect(sanitizeNavElements(['home', 'songs'], playlistNames: {}), [
        'home',
        'songs',
      ]);
    });

    testWidgets('2-item pill renders, taps and long-presses', (tester) async {
      String? tapped;
      var longPressed = false;
      final settings = GlassSettings()..setPercent(5);
      await tester.pumpWidget(
        GlassScope(
          settings: settings,
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: GlassNavPill(
                  elements: const ['home', 'settings'],
                  selectedId: 'home',
                  onSelect: (id) => tapped = id,
                  onLongPress: () => longPressed = true,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      await tester.tap(find.text('Settings'));
      expect(tapped, 'settings');
      await tester.longPress(find.text('Home'));
      expect(longPressed, isTrue);
    });
  });

  group('v1.1.0 fixes', () {
    testWidgets('now-playing disc + badge inset inside the glass circle', (
      tester,
    ) async {
      final c = AppController();
      c.loadingLibrary = false;
      await tester.pumpWidget(
        GlassScope(
          settings: c.glass,
          child: MaterialApp(
            home: Scaffold(body: Center(child: NowPlayingCircle(c))),
          ),
        ),
      );
      final disc = tester.getRect(find.byKey(const Key('now-playing-disc')));
      final badge = tester.getRect(find.byKey(const Key('now-playing-badge')));
      final glass = tester.getRect(find.byType(Glass));
      // Disc inset with breathing room on every side (no edge crop).
      expect(disc.left - glass.left, greaterThanOrEqualTo(8));
      expect(glass.right - disc.right, greaterThanOrEqualTo(8));
      expect(disc.top - glass.top, greaterThanOrEqualTo(8));
      expect(glass.bottom - disc.bottom, greaterThanOrEqualTo(8));
      expect(disc.width, NowPlayingCircle.discSize);
      // Badge fully inside bounds.
      expect(badge.right, lessThanOrEqualTo(glass.right));
      expect(badge.bottom, lessThanOrEqualTo(glass.bottom));
      expect(badge.left, greaterThanOrEqualTo(glass.left));
    });

    testWidgets('artwork tile has no white top-flash overlay', (tester) async {
      final c = AppController();
      await tester.pumpWidget(
        GlassScope(
          settings: c.glass,
          child: MaterialApp(
            home: Scaffold(body: Center(child: Artwork(c, demoSong))),
          ),
        ),
      );
      // No gradient decoration anywhere inside the tile (the old
      // specular top line was a white LinearGradient).
      final gradients = find.descendant(
        of: find.byType(Artwork),
        matching: find.byWidgetPredicate((w) {
          if (w is DecoratedBox) {
            final d = w.decoration;
            return d is BoxDecoration && d.gradient != null;
          }
          if (w is Container) {
            final d = w.decoration;
            return d is BoxDecoration && d.gradient != null;
          }
          return false;
        }),
      );
      expect(gradients, findsNothing);
    });

    testWidgets('compact pill hides labels, keeps icons tappable', (
      tester,
    ) async {
      String? tapped;
      final settings = GlassSettings()..setPercent(5);
      await tester.pumpWidget(
        GlassScope(
          settings: settings,
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: GlassNavPill(
                  elements: const ['home', 'songs', 'settings'],
                  selectedId: 'home',
                  compact: true,
                  onSelect: (id) => tapped = id,
                  onLongPress: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Home'), findsNothing);
      await tester.tap(find.byIcon(Icons.settings_rounded));
      expect(tapped, 'settings');
    });
  });

  testWidgets('compact pill stays screen-centred, 2-5 items + mid-spring', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const all = ['home', 'songs', 'albums', 'artists', 'settings'];
    Widget app(List<String> els, bool compact) => GlassScope(
      settings: GlassSettings()..setPercent(5),
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: GlassNavPill(
              elements: els,
              selectedId: els.first,
              compact: compact,
              onSelect: (_) {},
              onLongPress: () {},
            ),
          ),
        ),
      ),
    );
    for (var n = 2; n <= 5; n++) {
      final els = all.sublist(0, n);
      await tester.pumpWidget(app(els, true));
      await tester.pump(const Duration(milliseconds: 600));
      final r = tester.getRect(find.byKey(const ValueKey('nav-pill-surface')));
      expect(
        r.center.dx,
        closeTo(400, 0.6),
        reason: '$n items: compact centre != screen centre',
      );
      expect(
        r.left,
        closeTo(800 - r.right, 1.2),
        reason: '$n items: unequal left/right margins',
      );
      // Mid-animation: expand -> compact, centre must not drift.
      await tester.pumpWidget(app(els, false));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpWidget(app(els, true));
      await tester.pump(const Duration(milliseconds: 90));
      final mid = tester.getRect(
        find.byKey(const ValueKey('nav-pill-surface')),
      );
      expect(
        mid.center.dx,
        closeTo(400, 0.6),
        reason: '$n items: centre drifted mid-spring',
      );
      await tester.pump(const Duration(milliseconds: 800));
    }
  });
}
