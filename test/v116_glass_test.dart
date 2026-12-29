import 'dart:io';
import 'dart:ui' as ui;

import 'package:echoglass/glass.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('v1.1.6: no reversed smoothstep (undefined GLSL on Android GPUs)', () {
    final src = File('assets/shaders/liquid_glass.frag').readAsStringSync();
    // Maximoff v1.1.5 verdict: text behind pill invisible on device
    // while the harness replica was clear. Reversed smoothstep edges
    // are undefined in GLSL; some Android drivers return a constant,
    // which would apply the selected oval's frost to the whole pill.
    final re = RegExp(r'smoothstep\(\s*([0-9.]+)\s*,\s*([0-9.]+)');
    final matches = re.allMatches(src).toList();
    expect(matches, isNotEmpty);
    for (final m in matches) {
      final lo = double.parse(m.group(1)!);
      final hi = double.parse(m.group(2)!);
      expect(lo, lessThan(hi), reason: 'reversed smoothstep: ${m.group(0)}');
    }
    expect(src, contains('1.0 - smoothstep(-1.0, 1.0, selD)'));
  });

  test('v1.1.6: clear at default percent, fallback can never blur-band', () {
    final g = GlassSettings(); // default 15%
    expect(g.lensInnerBlurSigma, 0.0); // sharp backdrop, no pre-blur
    expect(g.shaderFrostRadius, lessThan(1.2)); // text recognisable
    g.setPercent(5);
    expect(g.lensInnerBlurSigma, 0.0);
    expect(g.shaderFrostRadius, lessThan(1.0));
    g.setPercent(100);
    expect(g.shaderFrostRadius, greaterThan(18.0)); // frosted end stays
  });

  test(
    'v1.1.6: REAL shader render keeps interior stripes recognisable',
    () async {
      // Beyond the Python replica: compile and run the actual fragment
      // program over a high-contrast stripe backdrop (text-like detail)
      // and measure interior contrast in the rendered pixels.
      const w = 600.0, h = 140.0;
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec);
      c.drawRect(
        const ui.Rect.fromLTWH(0, 0, w, h),
        ui.Paint()..color = const ui.Color(0xFF101018),
      );
      final white = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
      for (var x = 0.0; x < w; x += 24) {
        c.drawRect(ui.Rect.fromLTWH(x, 20, 10, 100), white);
      }
      final backdrop = await rec.endRecording().toImage(w.toInt(), h.toInt());

      final program = await ui.FragmentProgram.fromAsset(
        'assets/shaders/liquid_glass.frag',
      );
      final shader = program.fragmentShader();
      shader.setFloat(0, w); // u_size
      shader.setFloat(1, h);
      shader.setFloat(2, w); // u_widget
      shader.setFloat(3, h);
      shader.setFloat(4, 70); // radius
      shader.setFloat(5, 1.0); // strength
      shader.setFloat(6, 1.23); // reflect
      shader.setFloat(7, GlassSettings().shaderFrostRadius); // frost @15%
      shader.setFloat(8, 110); // sel center x
      shader.setFloat(9, 70);
      shader.setFloat(10, 180); // sel size
      shader.setFloat(11, 116);
      shader.setFloat(12, 1); // sel strength
      shader.setImageSampler(0, backdrop);

      final rec2 = ui.PictureRecorder();
      ui.Canvas(rec2).drawRect(
        const ui.Rect.fromLTWH(0, 0, w, h),
        ui.Paint()..shader = shader,
      );
      final img = await rec2.endRecording().toImage(w.toInt(), h.toInt());
      final bytes = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(bytes, isNotNull);
      // Interior region away from rim and selected oval (x 320..560).
      var mn = 255, mx = 0;
      for (var x = 320; x < 560; x += 2) {
        final i = (70 * w.toInt() + x) * 4;
        final lum = bytes!.getUint8(i);
        if (lum < mn) mn = lum;
        if (lum > mx) mx = lum;
      }
      // White stripes must still read as bright against dark gaps:
      // a blurred band would collapse this contrast toward grey.
      expect(
        mx - mn,
        greaterThan(120),
        reason: 'interior contrast collapsed: min=$mn max=$mx',
      );
      // Save the render for eyeballing alongside the previews.
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      final dir = Directory('build/screenshots')..createSync(recursive: true);
      File('${dir.path}/glass-shader-real-render.png')
          .writeAsBytesSync(png!.buffer.asUint8List());
    },
  );
}
