// v1.0.9: reflective single-layer glass + customizable navigation pill.
import 'package:echoglass/glass.dart';
import 'package:echoglass/nav_config.dart';
import 'package:echoglass/nav_pill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('reflective glass', () {
    test('reflection streak has a real base alpha at 5% (not scaled to 0)', () {
      // v1.0.8 multiplied by t: ~0.002 at 5%, invisible. v1.0.9 base-led.
      expect(glassReflectionAlpha(0.05, 1.2), greaterThan(0.15));
      expect(glassReflectionAlpha(1.0, 1.2), greaterThan(0.15));
      expect(glassReflectionAlpha(0.05, 0.7), greaterThan(0.08));
      // Narrow band peak stays below wash territory.
      expect(glassReflectionAlpha(1.0, 1.5), lessThanOrEqualTo(0.30));
    });

    test('single outline is bright at 5% and 100%', () {
      expect(glassOutlineAlpha(0.05), greaterThan(0.7));
      expect(glassOutlineAlpha(1.0), greaterThan(0.9));
    });

    test('lens fill stays near-zero at both ends (no ash)', () {
      final g = GlassSettings();
      g.setPercent(5);
      expect(g.lensFillAlpha, lessThanOrEqualTo(0.21));
      g.setPercent(100);
      expect(g.lensFillAlpha, lessThanOrEqualTo(0.15));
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
}
