import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// PROOF stage: render the actual liquid-glass fragment shader over a
/// stripe + text backdrop (the captured-backdrop path the app uses)
/// and MEASURE rim displacement in pixels. Morphe-equivalent bending
/// means stripe edges near the pill rim land measurably displaced
/// from their true positions, while the interior stays sharp/true.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('liquid glass displaces backdrop at rim, interior stays true',
      () async {
    // Backdrop: vertical stripes every 36px + text rows, saturated.
    const bgW = 480.0, bgH = 260.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(const Rect.fromLTWH(0, 0, bgW, bgH),
        Paint()..color = const Color(0xFF2563EB));
    // Saturated colour blocks + black marker bars at known x.
    const cols = [Color(0xFF7C3AED), Color(0xFFEC4899), Color(0xFFF59E0B), Color(0xFF10B981)];
    for (var x = 0.0, i = 0; x < bgW; x += 60, i++) {
      c.drawRect(Rect.fromLTWH(x, 0, 60, bgH), Paint()..color = cols[i % 4]);
    }
    for (final bx in [78.0, 330.0, 402.0]) {
      c.drawRect(Rect.fromLTWH(bx - 3, 0, 6, bgH), Paint()..color = Colors.white);
    }
    final bg = await rec.endRecording().toImage(bgW.toInt(), bgH.toInt());

    final program = await ui.FragmentProgram.fromAsset(
        'assets/shaders/liquid_glass.frag');

    // Pill 360x68 centred in backdrop; capture offset = margin origin.
    const pillW = 360.0, pillH = 68.0;
    const offX = (bgW - pillW) / 2, offY = (bgH - pillH) / 2;
    final shader = program.fragmentShader();
    var i = 0;
    void f(double v) => shader.setFloat(i++, v);
    f(pillW); f(pillH);
    f(bgW); f(bgH);
    f(offX); f(offY);
    f(34); // radius
    f(0); // frost: Morphe clear
    f(pillW / 2); f(pillH / 2);
    f(96); f(52);
    f(1); // selected lens on
    f(0); f(0.1); f(0.11); f(0.13); f(0); // tint_strength
    shader.setImageSampler(0, bg);

    // Scene: backdrop, then pill clipped rounded with shader.
    final rec2 = ui.PictureRecorder();
    final c2 = Canvas(rec2);
    c2.drawImage(bg, Offset.zero, Paint());
    c2.save();
    c2.clipRRect(RRect.fromRectAndRadius(
        const Rect.fromLTWH(offX, offY, pillW, pillH),
        const Radius.circular(34)));
    c2.translate(offX, offY);
    c2.drawRect(const Rect.fromLTWH(0, 0, pillW, pillH),
        Paint()..shader = shader);
    c2.restore();
    final scene =
        await rec2.endRecording().toImage(bgW.toInt(), bgH.toInt());
    final bytes = await scene.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(
        '${Platform.environment['HOME']}/workspace/your_files/echoglass-v2-previews')
      ..createSync(recursive: true);
    File('${dir.path}/glass-proof.png').writeAsBytesSync(bytes!.buffer.asUint8List());

    final raw = await scene.toByteData(format: ui.ImageByteFormat.rawRgba);
    final px = raw!.buffer.asUint8List();
    int lum(int x, int y) {
      final o = (y * bgW.toInt() + x) * 4;
      return px[o] + px[o + 1] + px[o + 2];
    }

    // Measure black marker-bar centroids on pill centre row.
    final rowY = (offY + pillH / 2).toInt();
    double centroid(double cx) {
      var sum = 0.0, wsum = 0.0;
      for (var x = (cx - 26).toInt(); x < cx + 26; x++) {
        // 1.0.10 clearer interior: threshold above saturated backdrop
        // luminance so only the white marker contributes.
        final w = (lum(x, rowY) - 560).clamp(0, 205).toDouble();
        sum += x * w; wsum += w;
      }
      return sum / wsum;
    }
    final leftDisp = (centroid(78) - 78).abs();
    final midDisp = (centroid(330) - 330).abs();
    final rightDisp = (centroid(402) - 402).abs();
    // ignore: avoid_print
    print('marker displacement px: left=$leftDisp mid=$midDisp right=$rightDisp');
    expect(leftDisp, greaterThanOrEqualTo(4),
        reason: 'left rim must bend backdrop (Morphe shift 19dp peak)');
    expect(rightDisp, greaterThanOrEqualTo(1.2),
        reason: 'right rim must bend backdrop');
    expect(midDisp, lessThan(3),
        reason: 'interior must stay sharp and true (no zoom/blur)');
  });
}
