import 'dart:ui';

import 'package:material_ui/material_ui.dart';

/// Liquid-glass settings: on/off + intensity percentage.
/// Percentage maps to backdrop blur sigma, tint opacity and border strength,
/// so 5% is a whisper of frost and 100% is full liquid glass.
class GlassSettings extends ChangeNotifier {
  bool enabled = true;
  double percent = 90;

  static const presets = <double>[5, 10, 13, 14, 15, 16, 18, 90, 100];

  double get t => enabled ? (percent / 100).clamp(0.0, 1.0) : 0.0;
  double get blurSigma => 24 * t;
  double get tintAlpha => 0.10 + 0.38 * t;
  double get borderAlpha => 0.10 + 0.35 * t;
  double get highlightAlpha => 0.05 + 0.30 * t;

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

/// Liquid glass surface.
///
/// What makes it read as glass rather than a translucent rectangle:
///  * a real [BackdropFilter] blur + saturation lift of whatever is behind,
///  * a translucent fill tinted from the Material 3 scheme
///    (surfaceContainerHigh, or [tint] when a surface wants an accent wash),
///  * a specular edge: a 1px gradient border, bright at the top-left where
///    light catches, fading to a faint outline at the bottom-right,
///  * an inner top highlight sheen and a soft drop shadow for lift.
///
/// List rows pass [blur] false: same tint/edge/sheen, no per-row backdrop
/// blur (GPU cost in long lists). Hero cards, bars, sheets and the
/// mini-player keep the blur.
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final bool blur;
  final Color? tint;
  final VoidCallback? onTap;

  const Glass({
    super.key,
    required this.child,
    this.radius = 24,
    this.padding,
    this.blur = true,
    this.tint,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final g = GlassScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final fill = tint ?? scheme.surfaceContainerHigh;
    final borderRadius = BorderRadius.circular(radius);

    final Widget content = Stack(
      children: [
        // Translucent scheme-tinted fill with a light falloff.
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: borderRadius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    Colors.white.withValues(alpha: g.highlightAlpha * 0.55),
                    fill.withValues(alpha: g.tintAlpha + 0.22),
                  ),
                  fill.withValues(alpha: g.tintAlpha),
                ],
              ),
            ),
          ),
        ),
        // Specular sheen hugging the top edge.
        Positioned(
          top: 0,
          left: radius * 0.6,
          right: radius * 0.6,
          height: 1.2,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.white.withValues(alpha: 0),
                  Colors.white.withValues(alpha: g.highlightAlpha + 0.25),
                  Colors.white.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        Padding(padding: padding ?? EdgeInsets.zero, child: child),
      ],
    );

    Widget inner = Container(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        // Gradient border: bright specular rim top-left, quiet bottom-right.
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: g.borderAlpha + 0.28),
            scheme.outlineVariant.withValues(alpha: g.borderAlpha),
            Colors.white.withValues(alpha: g.borderAlpha * 0.35),
          ],
          stops: const [0.0, 0.45, 1.0],
        ),
        boxShadow: g.enabled
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
                BoxShadow(
                  color: scheme.primary.withValues(alpha: 0.07),
                  blurRadius: 32,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      padding: const EdgeInsets.all(1),
      child: ClipRRect(borderRadius: borderRadius, child: content),
    );

    if (onTap != null) {
      inner = Material(
        color: Colors.transparent,
        child: InkWell(onTap: onTap, borderRadius: borderRadius, child: inner),
      );
    }

    final clipped = ClipRRect(
      borderRadius: borderRadius,
      child: (blur && g.enabled && g.blurSigma > 0.5)
          ? BackdropFilter(
              filter: ImageFilter.compose(
                outer: ImageFilter.blur(
                  sigmaX: g.blurSigma,
                  sigmaY: g.blurSigma,
                ),
                inner: const ColorFilter.matrix(<double>[
                  1.25, 0, 0, 0, 0, //
                  0, 1.25, 0, 0, 0,
                  0, 0, 1.25, 0, 0,
                  0, 0, 0, 1, 0,
                ]),
              ),
              child: inner,
            )
          : inner,
    );
    return RepaintBoundary(child: clipped);
  }
}
