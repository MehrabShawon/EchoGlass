import 'package:echoglass/glass.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('glass intensity frost mapping (1.0.6 restored)', () {
    test('Morphe clear to 35%, then quadratic frost to 18', () {
      expect(const GlassStyle(intensity: 0.05).frostRadius, 0);
      expect(const GlassStyle().frostRadius, 0, reason: 'default clear');
      expect(const GlassStyle(intensity: 0.35).frostRadius, 0);
      expect(
        const GlassStyle(intensity: 0.72).frostRadius,
        closeTo(18 * 0.37 * 0.37 / (0.65 * 0.65), 0.001),
      );
      expect(const GlassStyle(intensity: 1.0).frostRadius, closeTo(18, 0.001));
    });
  });
}
