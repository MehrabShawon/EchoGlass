import 'dart:ui';

import 'package:material_ui/material_ui.dart';

/// Liquid-glass settings: on/off + intensity percentage.
///
/// v1.0.9 glass model (after Maximoff's v1.0.8 verdict: real glass, but
/// not reflective enough, and two asymmetrical layers instead of one):
///  * ONE surface, ONE outline. The outline is painted on the exact rect
///    of the clip — no inset second border, no inner pill-shaped line.
///  * Reflection is a property of the surface, not of the percentage:
///    the diagonal streak and the Fresnel rim have a real base strength
///    at 5% (clear liquid) and stay visible at 100% (frosted). In
///    v1.0.8 the streak alpha was multiplied by t, so at 5% it was
///    ~0.002 — invisible.
///  * Frost comes from backdrop blur only. Fill stays near-zero and deep
///    scheme-tinted at both ends; any white/grey wash in the fill is
///    ash (the v1.0.2–v1.0.7 failure), never frost.
class GlassSettings extends ChangeNotifier {
  bool enabled = true;
  double percent = 15; // default: clear liquid glass

  static const presets = <double>[5, 10, 13, 14, 15, 16, 18, 90, 100];

  double get t => enabled ? (percent / 100).clamp(0.0, 1.0) : 0.0;

  /// Backdrop blur carries the frost: ~2.8 at 5% (clear liquid, content
  /// recognisable behind the lens), 28 at 100% (frosted diffusion).
  double get blurSigma => enabled ? 1.5 + 26.5 * t * t : 0.0;

  /// Lens veil alpha: a thin dark veil that thins further as frost
  /// (blur) rises, so backdrop colour stays vivid through the lens at
  /// both ends. When glass is off surfaces go near-solid.
  double get tintAlpha => enabled ? 0.20 - 0.08 * t : 0.95;

  /// Frost diffusion whisper, capped so it can never wash grey.
  double get frostAlpha => enabled ? 0.02 * t * t : 0.0;

  /// Total lens fill alpha (veil + frost). Ceiling asserted in tests so
  /// the ash wash cannot creep back.
  double get lensFillAlpha => tintAlpha + frostAlpha;

  void setEnabled(bool v) {
    enabled = v;
    notifyListeners();
  }

  void setPercent(double v) {
    percent = v.clamp(0, 100);
    notifyListeners();
  }
}

/// Peak alpha of the narrow diagonal reflection streak. Has a real base
/// (0.15 at t=0) so the surface reflects at 5% exactly as a polished
/// lens does; the percentage only adds a little. The band is narrow
/// (see stops in [Glass]) so this never becomes a white wash.
double glassReflectionAlpha(double t, double strength) =>
    ((0.15 + 0.09 * t) * strength).clamp(0.0, 0.30);

/// Alpha of the single outline at its brightest (top-left, where the
/// light catches). Also base-led: visible at 5%, a touch stronger at
/// 100% where the frosted edge diffuses it.
double glassOutlineAlpha(double t) => 0.72 + 0.23 * t;

class GlassScope extends InheritedNotifier<GlassSettings> {
  const GlassScope({
    super.key,
    required GlassSettings settings,
    required super.child,
  }) : super(notifier: settings);
  static GlassSettings of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassScope>()!.notifier!;
}

/// Saturation-boost matrix (s = 1.45) applied to the backdrop before blur,
/// so colors behind the glass look richer through it, like real refraction.
const _saturationMatrix = <double>[
  1.081, -0.056, -0.018, 0, 0, //
  -0.026, 1.104, -0.018, 0, 0,
  -0.026, -0.056, 1.116, 0, 0,
  0, 0, 0, 1, 0,
];

/// Lazily-loaded liquid-glass fragment shader (assets/shaders/
/// liquid_glass.frag): SDF edge refraction + chromatic split + Fresnel
/// specular rim, sampled from the backdrop. Null until loaded / if
/// unsupported — callers fall back to plain blur, so glass never breaks.
FragmentProgram? _lensProgram;
bool _lensLoadStarted = false;

void _ensureLensProgram(void Function() onReady) {
  if (_lensProgram != null || _lensLoadStarted) return;
  _lensLoadStarted = true;
  FragmentProgram.fromAsset('assets/shaders/liquid_glass.frag')
      .then((program) {
        _lensProgram = program;
        onReady();
      })
      .catchError((_) {
        // Shader unavailable: blur fallback stays. Never crash for glass.
      });
}

/// The one and only outline of a glass surface: a gradient stroke drawn
/// on the same rect as the clip, brightest at the top-left where light
/// catches the edge, dimming toward the bottom-right with a hint of
/// scheme colour (refracted light). Still a single outline — the
/// gradient only modulates it, it never forms a second layer.
class GlassOutlinePainter extends CustomPainter {
  final double radius;
  final double alpha; // brightest-point alpha
  final Color tint; // scheme colour for the dim end
  const GlassOutlinePainter({
    required this.radius,
    required this.alpha,
    required this.tint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 1.4;
    final rect = Offset.zero & size;
    // Inset by half the stroke so the outline hugs the clip edge exactly
    // — the corner surface all around the pill, nothing inside it.
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(stroke / 2),
      Radius.circular((radius - stroke / 2).clamp(0.0, double.infinity)),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: alpha),
          Colors.white.withValues(alpha: alpha * 0.45),
          tint.withValues(alpha: alpha * 0.55),
          Colors.white.withValues(alpha: alpha * 0.30),
        ],
        stops: const [0.0, 0.38, 0.78, 1.0],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(GlassOutlinePainter old) =>
      old.radius != radius || old.alpha != alpha || old.tint != tint;
}

/// Liquid glass surface (Apple / ColorOS / Eclipse-2 style).
///
/// Structure is deliberately single-layer:
///  * backdrop blur (+ shader refraction/Fresnel for floating lenses),
///  * near-zero deep-tinted fill — backdrop colour dominates,
///  * one narrow diagonal reflection streak + a short top specular arc
///    segment (a segment, never a second pill outline),
///  * child content,
///  * exactly one gradient outline on the clip rect ([GlassOutlinePainter]).
///
/// Floating lenses ([lens] true: navigation pill, now-playing circle,
/// search, header/player buttons) get the shader. Cards are solid MD3
/// colour with the same single outline and reflection streak. Small
/// buttons (radius < 28) get rim reflection only — a streak pools white
/// inside squircles (v1.0.4 bleed).
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final bool blur;
  final bool lens;
  final Color? tint;
  final VoidCallback? onTap;

  /// Diagonal specular reflection strength. Hero surfaces pass >1 for a
  /// pronounced light streak; list rows keep the default.
  final double reflectionStrength;

  const Glass({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding,
    this.blur = true,
    this.lens = false,
    this.tint,
    this.onTap,
    this.reflectionStrength = 0.7,
  });

  @override
  Widget build(BuildContext context) {
    final g = GlassScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final borderRadius = BorderRadius.circular(radius);
    final small = radius < 28;

    // Fill: deep scheme tint at both ends, lightness barely lifts with
    // frost while blur does the frosting — frosted coloured glass,
    // never ash grey. Cards: solid MD3 colour, no in-between.
    final seedHsl = HSLColor.fromColor(tint ?? scheme.primary);
    final fillBase = lens
        ? seedHsl
              .withSaturation(0.50)
              .withLightness(0.030 + 0.020 * g.t)
              .toColor()
        : seedHsl.withSaturation(0.38).withLightness(0.055).toColor();
    final fillAlpha = !g.enabled
        ? g.tintAlpha
        : lens
        ? g.lensFillAlpha
        : 1.0;

    final streak = glassReflectionAlpha(g.t, reflectionStrength);
    final Widget content = Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              color: fillBase.withValues(alpha: fillAlpha),
            ),
          ),
        ),
        if (g.enabled && !small) ...[
          // Narrow diagonal reflection: one bright band raking across
          // the surface plus a fainter companion — the polished-glass
          // streak. Narrow stops only; the rest of the surface stays
          // clear so this can never read as a white wash.
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: borderRadius,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(alpha: streak),
                    Colors.white.withValues(alpha: streak * 0.35),
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(alpha: streak * 0.45),
                    Colors.white.withValues(alpha: 0),
                  ],
                  stops: const [0.0, 0.40, 0.47, 0.56, 0.68, 1.0],
                ),
              ),
            ),
          ),
          // Short top specular arc segment where the rim catches light.
          // A segment only — it must never trace a second pill shape.
          Positioned(
            top: 0.7,
            left: radius * 0.9,
            right: radius * 1.6,
            height: 1.4,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(
                      alpha: (0.55 + 0.25 * g.t).clamp(0.0, 0.85),
                    ),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ],
        Padding(padding: padding ?? EdgeInsets.zero, child: child),
        // THE outline. One, on the clip rect, above everything.
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: GlassOutlinePainter(
                radius: radius,
                alpha: g.enabled
                    ? glassOutlineAlpha(g.t) * (small ? 0.8 : 1.0)
                    : 0.35,
                tint: scheme.primary,
              ),
            ),
          ),
        ),
      ],
    );

    Widget inner = content;
    if (onTap != null) {
      inner = Material(
        color: Colors.transparent,
        child: InkWell(onTap: onTap, borderRadius: borderRadius, child: inner),
      );
    }

    // Soft lift shadow outside the clip (no colour fill of its own, so
    // it cannot grey the glass body).
    Widget surface(Widget child) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: g.enabled
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.20),
                  blurRadius: 16,
                  offset: const Offset(0, 5),
                ),
              ]
            : null,
      ),
      child: child,
    );

    if (!(blur && g.enabled)) {
      return RepaintBoundary(
        child: surface(ClipRRect(borderRadius: borderRadius, child: inner)),
      );
    }
    final blurFilter = ImageFilter.compose(
      outer: ImageFilter.blur(sigmaX: g.blurSigma, sigmaY: g.blurSigma),
      inner: const ColorFilter.matrix(_saturationMatrix),
    );
    if (!lens) {
      return RepaintBoundary(
        child: surface(
          ClipRRect(
            borderRadius: borderRadius,
            child: BackdropFilter(filter: blurFilter, child: inner),
          ),
        ),
      );
    }
    // Floating lens: shader refraction + Fresnel rim over the frost
    // blur when Impeller supports it; plain blur otherwise.
    // LayoutBuilder gives the shader the surface size for its SDF.
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, box) {
          _ensureLensProgram(() {
            if (context.mounted) {
              (context as Element).markNeedsBuild();
            }
          });
          ImageFilter filter = blurFilter;
          final program = _lensProgram;
          if (program != null &&
              ImageFilter.isShaderFilterSupported &&
              box.hasBoundedWidth &&
              box.hasBoundedHeight) {
            final shader = program.fragmentShader();
            shader.setFloat(0, box.maxWidth); // engine overwrites: tex size
            shader.setFloat(1, box.maxHeight);
            shader.setFloat(2, box.maxWidth); // u_widget
            shader.setFloat(3, box.maxHeight);
            shader.setFloat(4, radius > 200 ? box.maxHeight / 2 : radius);
            // Refraction strongest when clear, still present frosted.
            shader.setFloat(5, 1.0 - g.t * 0.45);
            // Fresnel reflection: strong at 5% AND 100% (base-led).
            shader.setFloat(6, 0.85 + 0.30 * g.t);
            filter = ImageFilter.compose(
              outer: ImageFilter.shader(
                shader,
                filterQuality: FilterQuality.medium,
              ),
              inner: ImageFilter.compose(
                outer: ImageFilter.blur(
                  sigmaX: g.blurSigma,
                  sigmaY: g.blurSigma,
                ),
                inner: const ColorFilter.matrix(_saturationMatrix),
              ),
            );
          }
          return surface(
            ClipRRect(
              borderRadius: borderRadius,
              child: BackdropFilter(filter: filter, child: inner),
            ),
          );
        },
      ),
    );
  }
}
