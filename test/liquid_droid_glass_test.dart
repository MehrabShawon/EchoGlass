import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1.0.13 clarity path (LiquidDroid Clear Large mechanisms):
/// a broad pane must bend the backdrop hard at the lip, keep the
/// interior calm and clear, and brighten under a press contact.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ui.Image> backdrop() async {
    const w = 560.0, h = 320.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    const cols = [
      Color(0xFF0F766E),
      Color(0xFF7C3AED),
      Color(0xFFEC4899),
      Color(0xFFF59E0B),
    ];
    for (var x = 0.0, i = 0; x < w; x += 70, i++) {
      c.drawRect(Rect.fromLTWH(x, 0, 70, h), Paint()..color = cols[i % 4]);
    }
    for (final bx in [76.0, 280.0, 484.0]) {
      c.drawRect(
          Rect.fromLTWH(bx - 3, 0, 6, h), Paint()..color = Colors.white);
    }
    return rec.endRecording().toImage(w.toInt(), h.toInt());
  }

  Future<ui.Image> render(ui.Image bg, {required double contact}) async {
    const bgW = 560.0, bgH = 320.0;
    const paneW = 420.0, paneH = 110.0;
    const offX = (bgW - paneW) / 2, offY = (bgH - paneH) / 2;
    final program =
        await ui.FragmentProgram.fromAsset('assets/shaders/liquid_glass.frag');
    final shader = program.fragmentShader();
    var i = 0;
    void f(double v) => shader.setFloat(i++, v);
    f(paneW);
    f(paneH); // u_size
    f(bgW);
    f(bgH); // u_img_size
    f(offX);
    f(offY); // u_offset
    f(48); // u_radius
    f(0); // u_frost
    f(0);
    f(0);
    f(1);
    f(1);
    f(0); // selected lens off
    f(0.15); // u_tint
    f(0.1);
    f(0.11);
    f(0.13); // u_tint_rgb
    f(0); // u_tint_strength
    f(1); // u_clarity
    f(paneW / 2);
    f(paneH / 2);
    f(contact); // u_contact
    shader.setImageSampler(0, bg);

    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawImage(bg, Offset.zero, Paint());
    c.save();
    c.clipRRect(RRect.fromRectAndRadius(
        const Rect.fromLTWH(offX, offY, paneW, paneH),
        const Radius.circular(48)));
    c.translate(offX, offY);
    c.drawRect(
        const Rect.fromLTWH(0, 0, paneW, paneH), Paint()..shader = shader);
    c.restore();
    return rec.endRecording().toImage(bgW.toInt(), bgH.toInt());
  }

  test('clarity pane bends at lip, interior calm, contact brightens',
      () async {
    final bg = await backdrop();
    final plain = await render(bg, contact: 0);
    final pressed = await render(bg, contact: 1);

    final dir = Directory(
        '${Platform.environment['HOME']}/workspace/your_files/echoglass-v2-previews')
      ..createSync(recursive: true);
    for (final (name, img) in [
      ('clarity-proof', plain),
      ('clarity-contact-proof', pressed)
    ]) {
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      File('${dir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
    }

    Future<List<int>> raw(ui.Image img) async =>
        (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!
            .buffer
            .asUint8List();
    final px = await raw(plain);
    final pxPressed = await raw(pressed);
    int lum(List<int> p, int x, int y) {
      final o = (y * 560 + x) * 4;
      return p[o] + p[o + 1] + p[o + 2];
    }

    double centroid(double cx) {
      var sum = 0.0, wsum = 0.0;
      // Measure inside the pane only (70..490): outside it the
      // marker is unbent backdrop and would dilute the reading.
      for (var x = (cx - 30).toInt().clamp(72, 488);
          x < (cx + 30).clamp(72, 488);
          x++) {
        final w = (lum(px, x, 160) - 430).clamp(0, 335).toDouble();
        sum += x * w;
        wsum += w;
      }
      return sum / wsum;
    }

    final leftDisp = (centroid(76) - 76).abs();
    final midDisp = (centroid(280) - 280).abs();
    final rightDisp = (centroid(484) - 484).abs();
    // ignore: avoid_print
    print('clarity marker displacement px: '
        'left=$leftDisp mid=$midDisp right=$rightDisp');
    expect(leftDisp, greaterThanOrEqualTo(3),
        reason: 'clarity lip must bend backdrop');
    expect(rightDisp, greaterThanOrEqualTo(3),
        reason: 'clarity lip must bend backdrop');
    expect(midDisp, lessThan(3),
        reason: 'clarity interior must stay calm and true');

    // Contact spot brightens the pane centre measurably.
    var plainSum = 0, pressedSum = 0;
    for (var y = 140; y < 180; y++) {
      for (var x = 250; x < 310; x++) {
        plainSum += lum(px, x, y);
        pressedSum += lum(pxPressed, x, y);
      }
    }
    // ignore: avoid_print
    print('contact luminance plain=$plainSum pressed=$pressedSum');
    expect(pressedSum, greaterThan(plainSum),
        reason: 'press contact must brighten the glass');
  });
}
