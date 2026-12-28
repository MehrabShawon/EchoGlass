// v1.1.1 (build 2/10, Namida + Eclipse 2 lens): waveform seekbar
// shape/gestures and liquid-lens transition geometry.
import 'package:echoglass/motion.dart';
import 'package:echoglass/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('waveformBarsFor', () {
    test('deterministic per track, in range, right count', () {
      final a = waveformBarsFor('song-1:180000', 56);
      final b = waveformBarsFor('song-1:180000', 56);
      expect(a, b);
      expect(a.length, 56);
      for (final v in a) {
        expect(v, inInclusiveRange(0.16, 1.0));
      }
      // A real waveform shape, not a flat line.
      expect(a.reduce((x, y) => x > y ? x : y), greaterThan(0.9));
      expect(a.reduce((x, y) => x < y ? x : y), lessThan(0.6));
    });

    test('different tracks get visibly different shapes', () {
      final a = waveformBarsFor('song-1:180000', 48);
      final b = waveformBarsFor('song-2:240000', 48);
      var differing = 0;
      for (var i = 0; i < a.length; i++) {
        if ((a[i] - b[i]).abs() > 0.08) differing++;
      }
      expect(differing, greaterThan(12));
    });

    test('edge counts', () {
      expect(waveformBarsFor('x', 0), isEmpty);
      expect(waveformBarsFor('x', 1).length, 1);
    });
  });

  group('LiquidLensClipper', () {
    const size = Size(400, 800);
    // Origin at a bottom nav tab, below the section body.
    const origin = Alignment(0.4, 1.18);

    test('starts as a small disc at the tab, settles to full rect', () {
      final start = const LiquidLensClipper(
        origin: origin,
        progress: 0,
      ).lensPath(size);
      expect(start.getBounds().width, lessThan(90));
      final end = const LiquidLensClipper(
        origin: origin,
        progress: 1,
      ).lensPath(size);
      expect(end.getBounds(), Offset.zero & size);
      expect(end.contains(const Offset(2, 2)), isTrue);
    });

    test('mid-flight lens covers origin area, not the far corner', () {
      const clipper = LiquidLensClipper(origin: origin, progress: 0.35);
      final path = clipper.lensPath(size);
      final center = clipper.centerFor(size);
      // Just above the tab (inside the body) is revealed...
      expect(path.contains(Offset(center.dx, size.height - 30)), isTrue);
      // ...the far top-left corner is not yet.
      expect(path.contains(const Offset(4, 4)), isFalse);
    });

    test('radius grows monotonically with progress', () {
      double widthAt(double t) => LiquidLensClipper(
        origin: origin,
        progress: t,
      ).lensPath(size).getBounds().width;
      expect(widthAt(0.2), lessThan(widthAt(0.5)));
      expect(widthAt(0.5), lessThan(widthAt(0.8)));
    });
  });

  group('WaveformSeekBar', () {
    Widget harness(ValueChanged<Duration> onSeek) => MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: SizedBox(
            width: 400,
            child: WaveformSeekBar(
              position: const Duration(seconds: 30),
              duration: const Duration(seconds: 100),
              accent: Colors.tealAccent,
              seedKey: 'song-1:100000',
              onSeek: onSeek,
            ),
          ),
        ),
      ),
    );

    testWidgets('tap seeks instantly to that fraction', (tester) async {
      Duration? sought;
      await tester.pumpWidget(harness((d) => sought = d));
      final bar = find.byType(WaveformSeekBar);
      final rect = tester.getRect(bar);
      // Tap at 75% across, on the bars (above the time labels).
      await tester.tapAt(Offset(rect.left + rect.width * 0.75, rect.top + 20));
      await tester.pump();
      expect(sought, isNotNull);
      expect(sought!.inSeconds, closeTo(75, 2));
      expect(find.text('1:15'), findsOneWidget);
      expect(find.text('1:40'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('drag scrubs and seeks on release', (tester) async {
      final seeks = <Duration>[];
      await tester.pumpWidget(harness(seeks.add));
      final rect = tester.getRect(find.byType(WaveformSeekBar));
      final start = Offset(rect.left + rect.width * 0.3, rect.top + 20);
      await tester.dragFrom(start, Offset(rect.width * 0.4, 0));
      await tester.pump();
      expect(seeks, isNotEmpty);
      expect(seeks.last.inSeconds, closeTo(70, 3));
    });
  });

  testWidgets('LiquidLensReveal settles to the plain child', (tester) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 560),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: LiquidLensReveal(
          animation: controller,
          origin: const Alignment(0, 1.18),
          child: const ColoredBox(key: Key('lens-child'), color: Colors.teal),
        ),
      ),
    );
    expect(find.byType(ClipPath), findsOneWidget);
    controller.forward();
    await tester.pumpAndSettle();
    // Settled flat: no clip wrapper left in the tree.
    expect(find.byType(ClipPath), findsNothing);
    expect(find.byKey(const Key('lens-child')), findsOneWidget);
  });
}
