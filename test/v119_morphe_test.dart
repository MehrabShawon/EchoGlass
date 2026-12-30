import 'dart:io';

import 'package:echoglass/glass.dart';
import 'package:flutter_test/flutter_test.dart';

// Build 10 (v1.1.9): Morphe liquid-glass research. MorpheApp/
// morphe-patches (GPL-3.0, inspiration only): DEFAULT_BLUR_DP = 0,
// refraction/dispersion 90%, gloss 92%, vibrance 124%, tint opacity
// default 20% dark tint with contrast rise, selected bubble = white
// translucent zoom lens (no frost/darken/desaturate), gloss in
// shader, no painted streak/fill over the backdrop.
void main() {
  test('v1.1.9 Morphe: zero blur/frost at clear end, frosted at 100', () {
    final g = GlassSettings();
    expect(g.shaderFrostRadius, 0.0); // default 15%: sharp interior
    expect(g.lensInnerBlurSigma, 0.0);
    g.setPercent(5);
    expect(g.shaderFrostRadius, 0.0);
    g.setPercent(35);
    expect(g.shaderFrostRadius, 0.0);
    g.setPercent(100);
    expect(g.shaderFrostRadius, greaterThan(18.0));
  });

  test('v1.1.9 Morphe: shader has tint/zoom/white bubble, no sel frost', () {
    final src = File('assets/shaders/liquid_glass.frag').readAsStringSync();
    expect(src, contains('adaptiveTint'));
    expect(src, contains('0.928')); // selected bubble zoom
    expect(src, contains('selMask * 0.07')); // white translucent fill
    expect(src, isNot(contains('selMask * 2.5'))); // no oval extra frost
    expect(src, isNot(contains('selBody'))); // no darken/desaturate body
    final dart = File('lib/glass.dart').readAsStringSync();
    expect(dart, contains('1.189')); // vibrance 1.24 matrix
    expect(dart, contains('!lens')); // no Dart streak over lens surfaces
  });
}
