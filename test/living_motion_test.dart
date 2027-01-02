import 'dart:ui' as ui;

import 'package:echoglass/app.dart';
import 'package:echoglass/glass.dart';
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
    expect(diffPixels(a, b), greaterThan(600));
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
    expect(diffPixels(home, music), greaterThan(600));
    expect(diffPixels(music, albums), greaterThan(600));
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


  test('1.0.15 capture budget is light', () {
    expect(GlassBackdrop.livingCaptureInterval.inMilliseconds,
        greaterThanOrEqualTo(200));
    expect(GlassBackdrop.livingCapturePixelRatio, lessThanOrEqualTo(1.0));
  });

  test('1.0.15 dark orbital palette is calm, no neon slabs', () {
    for (final seed in [0xFFEC4899, 0xFF14B8A6, 0xFFF59E0B, 0xFF7C3AED]) {
      for (final c in OrbitalBackdrop.darkOrbitalShapes(Color(seed)).skip(1)) {
        expect(c.computeLuminance(), lessThan(0.09));
        expect(HSLColor.fromColor(c).saturation, lessThan(0.62));
      }
    }
    // Aurora violet is deep/muted, not neon magenta-purple.
    for (final c in OrbitalBackdrop.shapeColors(BackgroundVisual.aurora)) {
      expect(c.computeLuminance(), lessThan(0.10));
    }
  });

  testWidgets('1.0.15 backdrop fills corners, no black borders',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final section in [Section.music, Section.home, Section.albums]) {
      await tester.pumpWidget(scene(section, playing: true));
      await tester.pump(const Duration(seconds: 2));
      final px = await snap(tester);
      bool nearBlack(int x, int y) {
        final i = (y * 412 + x) * 4;
        return px[i] < 10 && px[i + 1] < 10 && px[i + 2] < 10;
      }
      // Aurora base is deep teal, never pure black at any corner.
      expect(nearBlack(2, 2), isFalse, reason: '$section top-left');
      expect(nearBlack(409, 2), isFalse, reason: '$section top-right');
      expect(nearBlack(2, 912), isFalse, reason: '$section bottom-left');
      expect(nearBlack(409, 912), isFalse, reason: '$section bottom-right');
    }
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

// 1.0.15: Maximoff — laggy, black corner borders, scenery too loud.
void calmTests() {}
