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

  /// LIQUID blur (v1.1.3, after reading Eclipse 2's actual glass code,
  /// BackdropBlurLayout: 28dp blur radius + saturation 1.6 + a dark
  /// chrome tint at alpha ~90-210/255 + two rim-refraction bands that
  /// redraw the backdrop minified at the edge). Their interior is NOT
  /// clear — it is heavily blurred, saturated and dark-tinted, and it
  /// reads LIQUID because of the rim bending, specular rim and vivid
  /// colour, not because you can see through it. Ours was sigma 6.5
  /// with a 0.14 veil: background shapes stayed recognisable as a
  /// blurred copy — exactly Maximoff's "still blurred glass" verdict.
  /// Apple/Eclipse synthesis (research note in SERIES-PLAN): blur is
  /// SECOND, displacement FIRST — sigma ~8 at 5% (harness-iterated vs Eclipse frames) keeps the interior
  /// clear saturated colour while the shader's Snell bevel bends the
  /// rim; chrome veil + adaptive luminance tint keep text readable.
  /// 28 at 100% = frosted end.
  double get blurSigma => enabled ? 6.0 + 22.0 * t * t : 0.0;

  /// Blur applied BEFORE the lens shader samples the backdrop.
  /// v1.1.5 diagnosis: this used to be the full sigma 8, so the bevel
  /// displaced an already-blurred image and the bending was invisible
  /// — Maximoff's "still reads as blur". Now a whisper at low % (the
  /// shader samples sharp content and frosts the interior itself),
  /// ramping up only toward the frosted 100% end.
  double get lensInnerBlurSigma {
    if (!enabled) return 0.0;
    final u = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
    return 18.0 * u * u; // zero at low %: truly sharp backdrop
  }

  /// Interior frost radius (logical px) the shader applies with its
  /// 13-tap sampler: full in the flat interior, tapering to near-sharp
  /// at the rim. 1.6px at 5% (Maximoff 2026-12-29, Instagram glass
  /// recording: photos/text recognisable through the pill, only slight
  /// softening; bending lives at the rim); frost returns toward 100%.
  double get shaderFrostRadius {
    if (!enabled) return 0.0;
    // Morphe (build 10 research): DEFAULT_BLUR_DP = 0 — the interior
    // is SHARP, clarity comes from zero blur + tint, not frost.
    // Frost only returns toward the 100% frosted end.
    final u = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
    return 22.0 * u * u;
  }

  /// Frosted style: soft matte diffusion regardless of percentage.
  double get frostedBlurSigma => enabled ? 18.0 + 10.0 * t : 0.0;

  /// Chrome veil alpha (Eclipse 2: alpha 90 at clear clarity to 210
  /// tinted, 150 default = 0.59 of dark chrome over the saturated
  /// blurred backdrop). Ours sits at the clearer end — 0.38 at 5% —
  /// dark glass body over saturated colour; the shader additionally
  /// tone-maps by backdrop luminance (darken bright, lift dark).
  /// When glass is off surfaces go near-solid.
  // v1.1.5: veil cut 0.42 -> 0.20 -> 0.08 (clarity verdict). The old veil painted OVER the
  // shader output and flattened rim contrast; chrome darkening now
  // lives inside the shader, before the highlights.
  double get tintAlpha => enabled ? 0.04 - 0.01 * t : 0.95;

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
    ((0.13 + 0.08 * t) * strength).clamp(0.0, 0.26);

/// Alpha of the single outline at its brightest (top-left, where the
/// light catches). Also base-led: visible at 5%, a touch stronger at
/// 100% where the frosted edge diffuses it.
/// Uniform outline alpha: ONE consistent colour all the way around
/// every element (v1.1.0 — Maximoff rejected the white-to-ash
/// gradient stroke). Subtle, theme-harmonised; reflection lives in
/// the shader rim + streak, not in a two-tone painted outline.
double glassOutlineAlpha(double t) => 0.34 + 0.10 * t;

/// The single uniform outline colour for glass surfaces.
Color glassOutlineColor(Color tint, double t) => Color.lerp(
  tint,
  Colors.white,
  0.55,
)!.withValues(alpha: glassOutlineAlpha(t));

/// Eclipse 2 glass styles, as Maximoff separated them (v1.1.2):
/// [liquid] = curved edges, light bending + shine, clearer neutral
/// interior, saturated colour from behind (nav pill, cards, song rows).
/// [frosted] = soft matte diffusion (currently-playing song row, so it
/// reads different from every liquid row around it).
enum GlassStyle { liquid, frosted }

class GlassScope extends InheritedNotifier<GlassSettings> {
  const GlassScope({
    super.key,
    required GlassSettings settings,
    required super.child,
  }) : super(notifier: settings);
  static GlassSettings of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassScope>()!.notifier!;
}

/// Saturation matrix s = 1.24 (Morphe vibrance, build 10),
/// applied before blur so colour behind the glass stays vivid through
/// the chrome veil instead of washing out.
// Morphe vibrance 124% (build 10 research), not Eclipse 2's 1.6:
// colours stay vivid without neon push fighting text clarity.
const _saturationMatrix = <double>[
  1.189, -0.172, -0.017, 0, 0, //
  -0.051, 1.068, -0.017, 0, 0,
  -0.051, -0.172, 1.223, 0, 0,
  0, 0, 0, 1, 0,
];

/// Lazily-loaded liquid-glass fragment shader (assets/shaders/
/// liquid_glass.frag): SDF edge refraction + chromatic split + Fresnel
/// specular rim, sampled from the backdrop. Null until loaded / if
/// unsupported — callers fall back to plain blur, so glass never breaks.
FragmentProgram? _lensProgram;
bool _lensLoadStarted = false;

/// Bumped when the lens shader finishes loading so every Glass lens
/// rebuilds with the real shader (the old markNeedsBuild on the
/// LayoutBuilder element could miss, leaving the blur fallback up).
final ValueNotifier<int> lensProgramRevision = ValueNotifier(0);

/// Human-readable shader state for Settings diagnostics, so a silent
/// fallback can never hide again: Maximoff's next screenshot of the
/// glass settings will say whether the shader is actually running.
String lensShaderStatus = 'loading';

/// Preload the lens shader (called from main before runApp, and
/// lazily by Glass). Failure is recorded, not swallowed, and a later
/// call retries instead of staying on fallback forever.
Future<void> preloadLensProgram() async {
  if (_lensProgram != null || _lensLoadStarted) return;
  _lensLoadStarted = true;
  try {
    _lensProgram = await FragmentProgram.fromAsset(
      'assets/shaders/liquid_glass.frag',
    );
    lensShaderStatus = ImageFilter.isShaderFilterSupported
        ? 'active (refraction shader running)'
        : 'loaded, but shader filters unsupported on this renderer';
  } catch (e) {
    _lensLoadStarted = false; // allow retry
    lensShaderStatus = 'failed to load ($e) — clear fallback in use';
    debugPrint('EchoGlass lens shader failed to load: $e');
  }
  lensProgramRevision.value++;
}

/// The one and only outline of a glass surface: a uniform stroke on
/// the same rect as the clip, one consistent theme-harmonised colour
/// all the way around. Reflection/bending lives in the shader rim
/// and the streak — never in a two-tone painted outline.
class GlassOutlinePainter extends CustomPainter {
  final double radius;

  /// One uniform colour, same on every side — no gradient stroke,
  /// no white side, no ash side (v1.1.0).
  final Color color;
  const GlassOutlinePainter({required this.radius, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 1.2;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(stroke / 2),
      Radius.circular((radius - stroke / 2).clamp(0.0, double.infinity)),
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = color;
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(GlassOutlinePainter old) =>
      old.radius != radius || old.color != color;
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

  /// Solid unique colour card (home feature cards): the tint hue at a
  /// real lightness, fully solid — colour blocking, not a dark veil.
  final bool solidTint;

  /// Liquid (default) or frosted-matte surface. See [GlassStyle].
  final GlassStyle style;
  final VoidCallback? onTap;

  /// Diagonal specular reflection strength. Hero surfaces pass >1 for a
  /// pronounced light streak; list rows keep the default.
  final double reflectionStrength;

  /// Selected-tab oval inside a lens surface (nav pill): centre/size in
  /// local px. The shader renders it as FROSTED liquid glass — extra
  /// frost, its own refractive/dispersive edge, background visible
  /// through it — never a solid black block. Null = no oval.
  final Offset? selectedOvalCenter;
  final Size? selectedOvalSize;

  const Glass({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding,
    this.blur = true,
    this.lens = false,
    this.tint,
    this.solidTint = false,
    this.style = GlassStyle.liquid,
    this.onTap,
    this.reflectionStrength = 0.7,
    this.selectedOvalCenter,
    this.selectedOvalSize,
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
    final frosted = style == GlassStyle.frosted;
    // NEUTRAL liquid interior (v1.1.2): saturation pulled right down so
    // the pill/cards never wash blue — the colour you see is the
    // saturated backdrop coming through, not a tint painted on top.
    // Tinted cards keep their hue but as translucent liquid, not solid
    // slabs: backdrop shapes show through the colour.
    final fillBase = frosted
        ? seedHsl.withSaturation(0.30).withLightness(0.34).toColor()
        : lens
        ? seedHsl
              .withSaturation(0.16)
              .withLightness(0.035 + 0.020 * g.t)
              .toColor()
        : solidTint
        ? seedHsl.withSaturation(0.62).withLightness(0.20).toColor()
        : seedHsl.withSaturation(0.22).withLightness(0.045).toColor();
    final fillAlpha = !g.enabled
        ? 0.95
        : frosted
        ? 0.52
        : lens
        ? 0.0 // Morphe: tint lives in shader; no fill painted over text
        : solidTint
        ? 0.62
        : 0.46;

    final streak = glassReflectionAlpha(
      g.t,
      reflectionStrength * (frosted ? 0.35 : 1.0),
    );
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
        if (g.enabled && !small && !lens) ...[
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
        ],
        Padding(padding: padding ?? EdgeInsets.zero, child: child),
        // THE outline. One, on the clip rect, above everything.
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: GlassOutlinePainter(
                radius: radius,
                color: g.enabled
                    ? glassOutlineColor(scheme.primary, g.t)
                    : scheme.outlineVariant.withValues(alpha: 0.5),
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
    final sigma = frosted ? g.frostedBlurSigma : g.blurSigma;
    final blurFilter = ImageFilter.compose(
      outer: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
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
      child: ValueListenableBuilder<int>(
        valueListenable: lensProgramRevision,
        builder: (context, _, _) => LayoutBuilder(
          builder: (context, box) {
            preloadLensProgram();
            // CLEAR fallback (v1.1.6): if the shader is unavailable
            // the lens must still be Instagram-clear — saturation +
            // the whisper inner blur only, NEVER the full blurSigma.
            // The old fallback (sigma ~6.5 at 15%) is a blurred band
            // with invisible text: exactly Maximoff's verdict.
            ImageFilter filter = ImageFilter.compose(
              outer: ImageFilter.blur(
                sigmaX: g.lensInnerBlurSigma,
                sigmaY: g.lensInnerBlurSigma,
              ),
              inner: const ColorFilter.matrix(_saturationMatrix),
            );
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
              shader.setFloat(5, 1.05 - g.t * 0.35);
              // Fresnel reflection: strong at 5% AND 100% (base-led).
              shader.setFloat(6, 1.20 + 0.20 * g.t);
              // Interior frost radius for the shader's own sampler.
              shader.setFloat(7, g.shaderFrostRadius);
              // Selected oval (nav pill): frosted-glass indicator.
              final selC = selectedOvalCenter;
              final selS = selectedOvalSize;
              shader.setFloat(8, selC?.dx ?? 0);
              shader.setFloat(9, selC?.dy ?? 0);
              shader.setFloat(10, selS?.width ?? 1);
              shader.setFloat(11, selS?.height ?? 1);
              shader.setFloat(12, selC != null && selS != null ? 1 : 0);
              filter = ImageFilter.compose(
                outer: ImageFilter.shader(
                  shader,
                  filterQuality: FilterQuality.high,
                ),
                // SHARP saturated backdrop into the shader (v1.1.5):
                // only a whisper of blur at low % — see
                // lensInnerBlurSigma. Blurring here first is what made
                // v1.1.3 read as plain blur on device.
                inner: ImageFilter.compose(
                  outer: ImageFilter.blur(
                    sigmaX: g.lensInnerBlurSigma,
                    sigmaY: g.lensInnerBlurSigma,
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
      ),
    );
  }
}
