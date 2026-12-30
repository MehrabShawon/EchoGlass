import 'dart:ui' as ui;

import 'package:echoglass/glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1.0.6 proof: glass must sample the backdrop shape actually
/// behind it — before AND after scrolling. The 1.0.5 glitch was
/// stale/offset slices (hard colour wedges matching nothing
/// behind the surface) because the capture held moving content.
/// Now only the static backdrop shapes are captured, shared, and
/// sampled at the surface's live position.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('glass interior matches backdrop behind it after scroll',
      (tester) async {
    await preloadGlass();
    tester.view.physicalSize = const Size(412 * 2, 915 * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    // Backdrop: hard horizontal split — green above y=450,
    // purple below. A glass pill in a scrolling list starts in
    // the green zone; scrolling moves it into the purple zone.
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: const ValueKey('root'),
          child: GlassBackdrop(
            captureKey: 1,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GlassCaptureArea(
                    child: CustomPaint(painter: _SplitPainter()),
                  ),
                ),
                ListView(
                  children: [
                    const SizedBox(height: 570),
                    Center(
                      child: GlassSurface(
                        radius: 30,
                        style: const GlassStyle(intensity: 0.05),
                        child: const SizedBox(width: 200, height: 60),
                      ),
                    ),
                    const SizedBox(height: 1400),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    Future<(int, int, int)> sampleAt(double x, double y) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('root')),
      );
      final image = boundary.toImageSync(pixelRatio: 1.0);
      final bytes = await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      final px = bytes!.buffer.asUint8List();
      final o = (y.toInt() * image.width + x.toInt()) * 4;
      return (px[o], px[o + 1], px[o + 2]);
    }

    // Pill centre starts at y=600 (purple zone): interior purple.
    var (r, g, b) = await sampleAt(206, 600);
    expect(b, greaterThan(g + 30),
        reason: 'glass over purple backdrop must read purple, got ($r,$g,$b)');
    expect(r, greaterThan(g + 20));

    // Scroll up 260px: pill centre now y=340, in the green zone.
    // A stale capture would still show the purple slice here —
    // exactly Maximoff's 1.0.5 wedge glitch.
    await tester.drag(find.byType(ListView), const Offset(0, -260));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    (r, g, b) = await sampleAt(206, 340);
    expect(g, greaterThan(r + 30),
        reason:
            'after scroll, glass must still match backdrop behind it, got ($r,$g,$b)');
    expect(g, greaterThan(b + 30),
        reason: 'no stale purple slice inside scrolled glass');
  });
}

class _SplitPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, 450),
      Paint()..color = const Color(0xFF16A34A),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 450, size.width, size.height - 450),
      Paint()..color = const Color(0xFF9333EA),
    );
  }

  @override
  bool shouldRepaint(_SplitPainter old) => false;
}
