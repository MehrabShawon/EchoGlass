import 'dart:io';

import 'package:echoglass/controller.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/nav_pill.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('glass optics: chrome veil + displacement-first blur', () {
    final g = GlassSettings()..setPercent(5);
    expect(g.blurSigma, inInclusiveRange(5, 8));
    expect(g.tintAlpha, inInclusiveRange(0.02, 0.12)); // veil cut v1.1.5 clarity
    g.setPercent(100);
    expect(g.blurSigma, greaterThan(24)); // frosted end
  });

  test('home sections default on, toggle persists in state', () {
    final c = AppController();
    expect(c.homeSections, containsAll(['stats', 'recent', 'albums']));
    c.setHomeSection('recent', false);
    expect(c.homeSections, isNot(contains('recent')));
    c.setHomeSection('recent', true);
    expect(c.homeSections, contains('recent'));
  });

  test('player has no Set A/Set B/bookmark UI', () {
    final src = File('lib/player_screen.dart').readAsStringSync();
    expect(src, isNot(contains("'Set A'")));
    expect(src, isNot(contains("'Set B'")));
    expect(src, isNot(contains('bookmark_add_rounded')));
    expect(src, contains('Add to playlist'));
    expect(src, contains('Song details'));
  });

  test('icon: 5 symmetrical bars in safe zone, no white ground', () {
    final xml = File(
      'android/app/src/main/res/drawable/ic_launcher_foreground.xml',
    ).readAsStringSync();
    expect('5.5,0v'.allMatches(xml).length, 5);
    expect(xml, contains('#070812'));
    expect(xml.toLowerCase(), isNot(contains('#ffffff')));
  });

  testWidgets('compact pill: labels fade out, icons stay tappable', (
    tester,
  ) async {
    var selected = '';
    Widget pill(bool compact) => MaterialApp(
      home: Scaffold(
        body: Material(
          type: MaterialType.transparency,
          child: GlassScope(
            settings: GlassSettings()..setPercent(5),
            child: Center(
              child: GlassNavPill(
                elements: const ['home', 'songs', 'albums', 'settings'],
                selectedId: 'home',
                compact: compact,
                onSelect: (id) => selected = id,
                onLongPress: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(pill(false));
    expect(find.text('Home'), findsOneWidget);
    await tester.pumpWidget(pill(true));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('Home'), findsNothing);
    await tester.tap(find.byIcon(Icons.settings_rounded));
    expect(selected, 'settings');
  });
}
