import 'package:material_ui/material_ui.dart';

/// Eclipse-2-style motion: springy fade-through + slight scale/slide on
/// page and tab switches, staggered card entrances, hero-like expand from
/// the mini-player pill. All transform/opacity only (60fps friendly) and
/// disabled when the platform asks for reduced motion.

bool _reduced(BuildContext context) =>
    MediaQuery.maybeOf(context)?.disableAnimations ?? false;

/// Staggered entrance: fade + rise + settle scale, delayed by [index].
class Entrance extends StatefulWidget {
  final int index;
  final Widget child;
  const Entrance({super.key, required this.index, required this.child});

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );
  late final Animation<double> _a = CurvedAnimation(
    parent: _c,
    curve: Curves.easeOutCubic,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced(context)) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      Future<void>.delayed(Duration(milliseconds: 70 * widget.index), () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _a,
      builder: (context, child) {
        final t = _a.value;
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, 26 * (1 - t)),
            child: Transform.scale(scale: 0.97 + 0.03 * t, child: child),
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Shared-axis tab page: as the tab controller animates (tap or swipe),
/// the incoming page slides/scales/fades in, the outgoing recedes.
class TabPage extends StatelessWidget {
  final TabController controller;
  final int index;
  final Widget child;
  const TabPage({
    super.key,
    required this.controller,
    required this.index,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (_reduced(context) || controller.animation == null) return child;
    return AnimatedBuilder(
      animation: controller.animation!,
      builder: (context, child) {
        final d = (controller.animation!.value - index).clamp(-1.0, 1.0);
        final ad = d.abs();
        return Opacity(
          opacity: (1 - ad * 0.55).clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(d * 42, 0),
            child: Transform.scale(scale: 1 - ad * 0.035, child: child),
          ),
        );
      },
      child: child,
    );
  }
}

/// Hero-like expand route (now-playing circle -> player): fade-through
/// with rise + scale from [alignment], springy ease, mirrored on pop.
Route<T> expandRoute<T>(
  Widget page, {
  Alignment alignment = Alignment.bottomCenter,
}) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 440),
    reverseTransitionDuration: const Duration(milliseconds: 340),
    pageBuilder: (context, animation, secondary) => page,
    transitionsBuilder: (context, animation, secondary, child) {
      if (_reduced(context)) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.07),
            end: Offset.zero,
          ).animate(curved),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
            alignment: alignment,
            child: child,
          ),
        ),
      );
    },
  );
}
