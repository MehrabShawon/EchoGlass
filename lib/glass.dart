import 'dart:ui';

import 'package:material_ui/material_ui.dart';

/// Liquid-glass settings: on/off + intensity percentage.
/// Percentage maps to backdrop blur sigma, fill opacity and rim strength.
///
/// The fill is deliberately *barely there* (alpha ~0.05–0.16): liquid glass
/// reads as glass because you see the saturated backdrop through it, blurred
/// and brightened, with a bright specular rim — not because the card itself
/// is painted. Earlier versions used alpha ~0.44–0.66 of a grey container
/// color over a near-black backdrop, which rendered as opaque grey slabs.
class GlassSettings extends ChangeNotifier {
  bool enabled = true;
  double percent = 90;

  static const presets = <double>[5, 10, 13, 14, 15, 16, 18, 90, 100];

  double get t => enabled ? (percent / 100).clamp(0.0, 1.0) : 0.0;

  /// Backdrop blur: 6 at the lowest preset, ~22 at the 90% default, 24 max.
  double get blurSigma => enabled ? 2 + 5 * t : 0.0;

  /// Lens veil alpha: ~0.10 at the 90% default (near-clear), higher
  /// percent = clearer. When glass is off surfaces go near-solid.
  double get tintAlpha => enabled ? 0.20 - 0.11 * t : 0.95;

  /// Specular rim strength (top-left corner reaches ~0.75 at default).
  double get borderAlpha => enabled ? 0.35 + 0.60 * t : 0.0;

  /// Inner top sheen strength.
  double get highlightAlpha => enabled ? 0.08 + 0.20 * t : 0.0;

  void setEnabled(bool v) {
    enabled = v;
    notifyListeners();
  }

  void setPercent(double v) {
    percent = v.clamp(0, 100);
    notifyListeners();
  }
}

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

/// Liquid glass surface (Apple-style).
///
/// What makes it read as glass rather than a translucent rectangle:
///  * a real [BackdropFilter] blur + saturation lift of the colorful
///    backdrop behind it (see GlowBackdrop — glass needs color behind it),
///  * a very low-alpha white/scheme-tinted fill with a light falloff, so
///    the backdrop stays clearly visible through the surface,
///  * a bright specular rim: 1.2px gradient border, near-white at the
///    top-left where light catches, tinting to the scheme color at the
///    bottom-right (refracted light),
///  * an inner top sheen band, a faint bottom inner glow, and a soft
///    drop shadow for lift.
///
/// List rows pass [blur] false: same fill/rim/sheen, no per-row backdrop
/// blur (GPU cost in long lists) — the backdrop color still shows through
/// the low-alpha fill. Hero cards, bars, sheets and the mini-player keep
/// the blur.
/// Lazily-loaded liquid-glass fragment shader (assets/shaders/
/// liquid_glass.frag): SDF edge refraction + chromatic split + specular
/// rim, sampled from the backdrop. Null until loaded / if unsupported —
/// callers fall back to plain blur, so glass never breaks.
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

class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final bool blur;

  /// Floating lens (mini-player pill, search, header buttons): near-clear
  /// fill + shader refraction so the colourful backdrop/content visibly
  /// bends through it. Non-lens surfaces are cards: neutral dark,
  /// semi-solid, calm — glass is reserved for floating elements.
  final bool lens;
  final Color? tint;
  final VoidCallback? onTap;

  /// Diagonal specular reflection strength. Hero card / mini-player pass
  /// >1 for a pronounced light streak; list rows keep the default whisper.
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

    // Fill color: white kissed with the scheme primary by default; an
    // explicit [tint] becomes a colored wash at the same low alpha.
    // NEUTRAL dark fill only — a scheme-tinted veil painted the whole UI
    // teal in v1.0.4. [tint] nudges lightness; its hue is discarded.
    final fillBase = tint == null
        ? const Color(0xFF101114)
        : Color.lerp(
            const Color(0xFF0C0D0F),
            const Color(0xFF1B1C20),
            HSLColor.fromColor(tint!).lightness.clamp(0.0, 1.0),
          )!;
    // Small surfaces (icon buttons): quieter rim, no white corner bleed.
    final rimScale = radius < 24 ? 0.5 : 1.0;
    // Small squircles (icon buttons): rim only. Diagonal streak + sheen
    // band + specular line pooled white inside them (v1.0.4 bleed).
    final small = radius < 28;
    final a = !g.enabled
        ? g.tintAlpha
        : lens
        ? g.tintAlpha // ~0.10 at default: near-clear lens
        : 0.80; // cards: neutral dark semi-solid
    final topAlpha = g.enabled ? (a + 0.05).clamp(0.0, 0.88) : a;
    final midAlpha = a;
    final bottomAlpha = g.enabled ? a * 0.82 : a;

    final Widget content = Stack(
      children: [
        // Barely-there fill with a light falloff: brightest top-left,
        // clearing toward the bottom so backdrop color dominates.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  fillBase.withValues(alpha: topAlpha),
                  fillBase.withValues(alpha: midAlpha),
                  fillBase.withValues(alpha: bottomAlpha),
                ],
                stops: const [0.0, 0.45, 1.0],
              ),
            ),
          ),
        ),
        if (g.enabled && !small) ...[
          // Diagonal specular reflection: a soft band of light raking
          // across the surface, plus a narrower companion streak — the
          // reflection that sells polished glass.
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: borderRadius,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(
                      alpha: (0.14 * g.t * reflectionStrength).clamp(0.0, 0.22),
                    ),
                    Colors.white.withValues(
                      alpha: 0.08 * g.t * reflectionStrength,
                    ),
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(
                      alpha: (0.12 * g.t * reflectionStrength).clamp(0.0, 0.18),
                    ),
                    Colors.white.withValues(alpha: 0),
                  ],
                  stops: const [0.0, 0.30, 0.46, 0.62, 0.78, 1.0],
                ),
              ),
            ),
          ),
          // Inner top sheen band: light pooling under the top edge.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: radius * 2.2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: g.highlightAlpha * 0.85),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          // Specular line hugging the very top edge.
          Positioned(
            top: 0,
            left: radius * 0.5,
            right: radius * 0.5,
            height: 1.2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(
                      alpha: (g.highlightAlpha + 0.40).clamp(0.0, 0.95),
                    ),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          // Faint bottom inner glow: light refracting out of the lower edge.
          Positioned(
            bottom: 0,
            left: radius * 0.7,
            right: radius * 0.7,
            height: 1.2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.white.withValues(alpha: 0),
                    Colors.white.withValues(alpha: 0.30 * g.t + 0.08),
                    Colors.white.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
          // Inner bottom shadow: depth where the glass meets its edge.
          Positioned(
            bottom: 1.5,
            left: radius * 0.5,
            right: radius * 0.5,
            height: 10,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.22 * g.t),
                    Colors.black.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ],
        Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ],
    );

    Widget inner = Container(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        // Specular rim: bright near-white top-left, quiet mid-edge,
        // scheme-tinted refraction bottom-right.
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: g.enabled
              ? [
                  Colors.white.withValues(
                    alpha: (g.borderAlpha * rimScale).clamp(0.0, 0.95),
                  ),
                  Colors.white.withValues(
                    alpha: (0.22 + 0.20 * g.t) * rimScale,
                  ),
                  Colors.white.withValues(
                    alpha: (0.38 + 0.30 * g.t) * rimScale,
                  ),
                ]
              : [
                  scheme.outlineVariant.withValues(alpha: 0.5),
                  scheme.outlineVariant.withValues(alpha: 0.5),
                  scheme.outlineVariant.withValues(alpha: 0.5),
                ],
          stops: const [0.0, 0.5, 1.0],
        ),
        boxShadow: g.enabled
            ? [
                // One soft shadow only: no colored glow, no hard backing
                // shape peeking behind floating surfaces.
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      padding: const EdgeInsets.all(1.5),
      child: ClipRRect(
        // Inner radius shrinks by the rim inset, else corners bleed.
        borderRadius: BorderRadius.circular(
          (radius - 1.5).clamp(0.0, double.infinity),
        ),
        clipBehavior: Clip.antiAlias,
        child: content,
      ),
    );

    if (onTap != null) {
      inner = Material(
        color: Colors.transparent,
        child: InkWell(onTap: onTap, borderRadius: borderRadius, child: inner),
      );
    }

    if (!(blur && g.enabled)) {
      return RepaintBoundary(
        child: ClipRRect(borderRadius: borderRadius, child: inner),
      );
    }
    final blurFilter = ImageFilter.compose(
      outer: ImageFilter.blur(sigmaX: g.blurSigma, sigmaY: g.blurSigma),
      inner: const ColorFilter.matrix(_saturationMatrix),
    );
    if (!lens) {
      return RepaintBoundary(
        child: ClipRRect(
          borderRadius: borderRadius,
          child: BackdropFilter(filter: blurFilter, child: inner),
        ),
      );
    }
    // Floating lens: shader refraction over a light blur when Impeller
    // supports it; plain blur otherwise. LayoutBuilder gives the shader
    // the surface size for its SDF.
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
            shader.setFloat(5, g.t); // u_strength
            filter = ImageFilter.compose(
              outer: ImageFilter.shader(
                shader,
                filterQuality: FilterQuality.medium,
              ),
              inner: ImageFilter.blur(sigmaX: 2.5, sigmaY: 2.5),
            );
          }
          return ClipRRect(
            borderRadius: borderRadius,
            child: BackdropFilter(filter: filter, child: inner),
          );
        },
      ),
    );
  }
}
