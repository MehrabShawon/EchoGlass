import 'dart:io';

import 'package:echoglass/glass.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('v1.1.5: shader samples sharp backdrop, frosts interior itself', () {
    final g = GlassSettings()..setPercent(5);
    // The v1.1.3 bug: full blur BEFORE the shader displaced it.
    expect(g.lensInnerBlurSigma, lessThan(2.0));
    // Interior frost is the shader's job now, and it must melt text.
    expect(g.shaderFrostRadius, 0.0); // Morphe v1.1.9: zero blur, sharp
    // Veil no longer flattens rim contrast.
    expect(g.tintAlpha, lessThanOrEqualTo(0.10));
    g.setPercent(100);
    // Frosted end: real diffusion returns.
    expect(g.lensInnerBlurSigma, greaterThan(14.0));
    expect(g.shaderFrostRadius, greaterThan(18.0));
  });

  test('v1.1.5 shader: strong displacement + minification + frost taps', () {
    final src = File('assets/shaders/liquid_glass.frag').readAsStringSync();
    expect(src, contains('u_frost'));
    expect(src, contains('bevel * 1.45')); // displacement gain
    expect(src, contains('0.20 * band')); // Eclipse-style minification
    expect(src, contains('pow(e, 0.8)')); // frost tapers to sharp rim
  });

  test('v1.1.5 dispersion: per-channel Snell IOR, bend-tied, Schlick', () {
    final src = File('assets/shaders/liquid_glass.frag').readAsStringSync();
    // White splits because each channel refracts with its own IOR,
    // blue highest — not a painted fringe with a constant mix.
    expect(src, contains('snellBend(sinT, cosT, 1.475)')); // red
    expect(src, contains('snellBend(sinT, cosT, 1.515)')); // green ref
    expect(src, contains('snellBend(sinT, cosT, 1.555)')); // blue
    expect(src, contains('smoothstep(0.02, 0.35, bend)')); // bend-tied
    expect(src, isNot(contains('0.16 * clamp(bend'))); // old fringe gone
    // True Fresnel: Schlick with F0 = 0.04 for n = 1.5.
    expect(src, contains('0.04 + 0.96 * pow(1.0 - cosT, 5.0)'));
  });

  test('v1.1.5 selected oval: frosted glass in shader, never solid black', () {
    final frag = File('assets/shaders/liquid_glass.frag').readAsStringSync();
    expect(frag, contains('u_sel_center'));
    expect(frag, contains('selMask * 0.07')); // Morphe white bubble (v1.1.9)
    expect(frag, contains('selDisp')); // oval refracts/disperses at edge
    final nav = File('lib/nav_pill.dart').readAsStringSync();
    expect(nav, contains('selectedOvalCenter'));
    expect(nav, isNot(contains('alpha: 0.52'))); // old solid-black oval
    expect(nav, contains('alpha: 0.16')); // translucent fallback only
  });
}
