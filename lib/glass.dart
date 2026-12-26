import 'dart:ui';
import 'package:material_ui/material_ui.dart';

/// Liquid-glass settings: on/off + intensity percentage.
/// Percentage maps to backdrop blur sigma, tint opacity and border strength,
/// so 5% is a whisper of frost and 100% is full liquid glass.
class GlassSettings extends ChangeNotifier {
  bool enabled = true;
  double percent = 90; // Shawon's list includes 90/100; start strong but readable

  static const presets = <double>[5, 10, 13, 14, 15, 16, 18, 90, 100];

  double get t => enabled ? (percent / 100).clamp(0.0, 1.0) : 0.0;
  double get blurSigma => 30 * t;
  double get tintAlpha => 0.03 + 0.30 * t;
  double get borderAlpha => 0.06 + 0.30 * t;
  double get highlightAlpha => 0.04 + 0.22 * t;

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
  const GlassScope({super.key, required GlassSettings settings, required super.child})
      : super(notifier: settings);
  static GlassSettings of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassScope>()!.notifier!;
}

/// Frosted liquid-glass surface. With [blur] true it uses a real backdrop
/// blur (app bars, bars, controls, panels); list rows pass blur:false and
/// get the same tint/border/highlight treatment without the GPU cost.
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
    final baseTint = tint ?? Colors.white;
    Widget inner = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            baseTint.withValues(alpha: g.tintAlpha + g.highlightAlpha * 0.6),
            baseTint.withValues(alpha: g.tintAlpha * 0.55),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: g.borderAlpha),
          width: 1,
        ),
        boxShadow: g.enabled
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: child,
    );
    if (onTap != null) {
      inner = Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(radius),
          child: inner,
        ),
      );
    }
    final clipped = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: (blur && g.enabled && g.blurSigma > 0.5)
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: g.blurSigma, sigmaY: g.blurSigma),
              child: inner,
            )
          : inner,
    );
    return RepaintBoundary(child: clipped);
  }
}

/// Vibrant accent palette — colors pop against AMOLED black.
class Pop {
  static const cyan = Color(0xFF22D3EE);
  static const violet = Color(0xFFA78BFA);
  static const pink = Color(0xFFF472B6);
  static const lime = Color(0xFFA3E635);
  static const amber = Color(0xFFFBBF24);
  static const coral = Color(0xFFFB7185);
  static const blue = Color(0xFF60A5FA);
  static const mint = Color(0xFF34D399);
  static const all = [cyan, violet, pink, lime, amber, coral, blue, mint];

  static Color forKey(String key) {
    var h = 0;
    for (final c in key.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return all[h % all.length];
  }

  static LinearGradient gradientFor(String key) {
    final a = forKey(key);
    final b = forKey('$key#2');
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [a, b == a ? pink : b],
    );
  }
}
