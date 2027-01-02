import 'dart:ui' as ui;

import 'package:echoglass/app.dart';
import 'package:echoglass/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<List<int>> snap(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('root')),
  );
  final image = boundary.toImageSync(pixelRatio: 1);
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  return bytes!.buffer.asUint8List();
}

int diffPixels(List<int> a, List<int> b) {
  var diff = 0;
  for (var i = 0; i < a.length; i += 4) {
    if ((a[i] - b[i]).abs() > 12 ||
        (a[i + 1] - b[i + 1]).abs() > 12 ||
        (a[i + 2] - b[i + 2]).abs() > 12) {
      diff++;
    }
  }
  return diff;
}

Widget scene(Section? section, {bool playing = false, BackgroundVisual visual = BackgroundVisual.aurora}) {
  return MaterialApp(
    home: RepaintBoundary(
      key: const ValueKey('root'),
      child: SizedBox(
        width: 412,
        height: 915,
        child: OrbitalBackdrop(
          seed: const Color(0xFF14B8A6),
          visual: visual,
          word: 'Orbital',
          section: section,
          playing: playing,
        ),
      ),
    ),
  );
}

void main() {
  test('butter springs overshoot (not timed eases)', () {
    expect(springOvershoot(Butter.glide), greaterThan(0.01));
    expect(springOvershoot(Butter.press), greaterThan(0.005));
    expect(springOvershoot(Butter.pop), greaterThan(0.01));
    // And settle at target.
    expect(springSamples(Butter.glide).last, closeTo(1, 0.01));
  });

  testWidgets('living backdrop moves over time', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(scene(Section.home, playing: true));
    await tester.pump(const Duration(milliseconds: 100));
    final a = await snap(tester);
    await tester.pump(const Duration(seconds: 3));
    final b = await snap(tester);
    // Thousands of pixels changed: shapes drifted, moons
    // orbited, sweep crossed. Static wallpaper would be 0.
    expect(diffPixels(a, b), greaterThan(2000));
  });

  testWidgets('section compositions differ', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(scene(Section.home));
    await tester.pump(const Duration(milliseconds: 100));
    final home = await snap(tester);
    await tester.pumpWidget(scene(Section.music));
    // Let composition springs settle into the new layout.
    await tester.pump(const Duration(seconds: 2));
    final music = await snap(tester);
    await tester.pumpWidget(scene(Section.albums));
    await tester.pump(const Duration(seconds: 2));
    final albums = await snap(tester);
    expect(diffPixels(home, music), greaterThan(2000));
    expect(diffPixels(music, albums), greaterThan(2000));
  });

  testWidgets('solid AMOLED backdrop stays still', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      scene(Section.home, visual: BackgroundVisual.amoled),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final a = await snap(tester);
    await tester.pump(const Duration(seconds: 3));
    final b = await snap(tester);
    expect(diffPixels(a, b), 0);
  });

  testWidgets('ButterSpring retargets with overshoot', (tester) async {
    var value = 0.0;
    Widget w(double target) => MaterialApp(
      home: ButterSpring(
        target: target,
        spring: Butter.glide,
        builder: (_, v, _) {
          value = v;
          return const SizedBox(width: 10, height: 10);
        },
      ),
    );
    await tester.pumpWidget(w(0));
    await tester.pumpWidget(w(3));
    var peak = 0.0;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 33));
      if (value > peak) peak = value;
    }
    expect(peak, greaterThan(3.02)); // overshot the target
    expect(value, closeTo(3, 0.05)); // then settled
  });
}
