import 'package:echoglass/glass.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('glass intensity frost mapping', () {
    test('approved anchors do not move', () {
      expect(const GlassStyle(intensity: 0.05).frostRadius, 0);
      expect(const GlassStyle().frostRadius, 0, reason: 'default clear');
      // Sheet floor keeps its exact pre-fix radius.
      expect(
        const GlassStyle(intensity: 0.72).frostRadius,
        closeTo(5.832, 0.001),
      );
      expect(const GlassStyle(intensity: 1.0).frostRadius, closeTo(18, 0.001));
    });

    test('no dead zone: strictly monotonic across the slider', () {
      var prev = -1.0;
      for (var i = 5; i <= 100; i++) {
        final r = GlassStyle(intensity: i / 100).frostRadius;
        expect(r, greaterThan(prev), reason: 'intensity $i%');
        prev = r;
      }
    });

    test('light frost ramps through the old 5-35% dead zone', () {
      expect(
        const GlassStyle(intensity: 0.20).frostRadius,
        closeTo(1.20, 0.001),
      );
      expect(
        const GlassStyle(intensity: 0.35).frostRadius,
        closeTo(2.40, 0.001),
      );
      expect(
        const GlassStyle(intensity: 0.50).frostRadius,
        closeTo(3.79, 0.01),
      );
    });

    test('continuous at segment joins and clamped out of range', () {
      for (final join in [0.35, 0.72]) {
        final below = GlassStyle(intensity: join - 0.000001).frostRadius;
        final above = GlassStyle(intensity: join + 0.000001).frostRadius;
        expect((above - below).abs(), lessThan(0.001), reason: '$join');
      }
      expect(const GlassStyle(intensity: 0).frostRadius, 0);
      expect(const GlassStyle(intensity: 1.5).frostRadius, closeTo(18, 0.001));
      expect(const GlassStyle(intensity: double.nan).frostRadius, 0);
    });
  });
}
