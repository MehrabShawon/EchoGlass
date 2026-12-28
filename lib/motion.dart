import 'dart:math' as math;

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
    duration: const Duration(milliseconds: 420),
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
      Future<void>.delayed(
        Duration(milliseconds: (40 * widget.index).clamp(0, 240)),
        () {
          if (mounted) _c.forward();
        },
      );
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

/// Liquid-lens reveal (v1.1.1, Eclipse 2 tab-switch recording): the
/// incoming page grows out of the tapped nav-pill tab (or the
/// now-playing circle) as an expanding circular lens. The arc edge is
/// warped — radius modulated around the circle, strongest mid-flight —
/// so the boundary bends like a liquid surface, then settles flat as
/// the lens covers the screen. A single uniform-colour rim stroke
/// rides the arc (no white-to-ash gradient outline, per the outline
/// rule) and fades as the lens lands. Content scales down a touch
/// from the origin while expanding, so it feels pulled out of the tab.
class LiquidLensClipper extends CustomClipper<Path> {
  /// Lens centre; may sit outside the child (the pill is below the
  /// section body), so alignment values beyond ±1 are expected.
  final Alignment origin;

  /// Eased progress 0..1.
  final double progress;
  const LiquidLensClipper({required this.origin, required this.progress});

  /// Centre of the lens in child coordinates.
  Offset centerFor(Size size) =>
      Offset((origin.x + 1) / 2 * size.width, (origin.y + 1) / 2 * size.height);

  /// Radius that just covers the farthest corner at progress 1.
  double maxRadiusFor(Size size) {
    final c = centerFor(size);
    var m = 0.0;
    for (final corner in [
      Offset.zero,
      Offset(size.width, 0),
      Offset(0, size.height),
      Offset(size.width, size.height),
    ]) {
      m = math.max(m, (corner - c).distance);
    }
    return m;
  }

  /// Warped-arc lens path at the current progress. At progress >= 1
  /// this is the full rect (settled flat, no clip cost artefacts).
  Path lensPath(Size size) {
    final t = progress.clamp(0.0, 1.0);
    if (t >= 0.999) return Path()..addRect(Offset.zero & size);
    final center = centerFor(size);
    // Start as a small disc the size of a nav tab, grow to cover.
    final radius = 26 + (maxRadiusFor(size) - 26) * t;
    // Warp peaks mid-flight and dies out as the lens settles flat.
    final warp = 0.085 * math.sin(math.pi * t);
    final phase = t * 2.4;
    const steps = 72;
    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final theta = i / steps * math.pi * 2;
      final r =
          radius *
          (1 +
              warp * math.sin(3 * theta + phase) +
              warp * 0.55 * math.sin(5 * theta - phase * 1.3));
      final p = center + Offset(math.cos(theta) * r, math.sin(theta) * r);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    return path..close();
  }

  @override
  Path getClip(Size size) => lensPath(size);

  @override
  bool shouldReclip(LiquidLensClipper old) =>
      old.progress != progress || old.origin != origin;
}

class _LensRimPainter extends CustomPainter {
  final LiquidLensClipper clipper;
  _LensRimPainter(this.clipper);

  @override
  void paint(Canvas canvas, Size size) {
    final t = clipper.progress.clamp(0.0, 1.0);
    if (t <= 0.01 || t >= 0.999) return;
    // One uniform rim colour all the way around the arc.
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.white.withValues(alpha: 0.5 * (1 - t));
    canvas.drawPath(clipper.lensPath(size), rim);
  }

  @override
  bool shouldRepaint(_LensRimPainter old) =>
      old.clipper.progress != clipper.progress ||
      old.clipper.origin != clipper.origin;
}

/// Wraps [child] in the liquid-lens reveal driven by [animation]
/// (0 = disc at [origin], 1 = settled full page).
class LiquidLensReveal extends StatelessWidget {
  final Animation<double> animation;
  final Alignment origin;
  final Widget child;
  const LiquidLensReveal({
    super.key,
    required this.animation,
    required this.origin,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (_reduced(context)) return child;
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(
          animation.value.clamp(0.0, 1.0),
        );
        if (t >= 0.999) return child!;
        final clipper = LiquidLensClipper(origin: origin, progress: t);
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipPath(
              clipper: clipper,
              clipBehavior: Clip.antiAlias,
              child: Transform.scale(
                // Content starts a touch magnified inside the lens
                // and settles flat — the Eclipse 2 warp feel.
                scale: 1.045 - 0.045 * t,
                alignment: origin,
                child: child,
              ),
            ),
            IgnorePointer(
              child: CustomPaint(painter: _LensRimPainter(clipper)),
            ),
          ],
        );
      },
      child: child,
    );
  }
}

/// Hero-like expand route (now-playing circle -> player): the player
/// pops out of the circle as the same liquid lens used for section
/// switches, and shrinks back into it on pop.
Route<T> expandRoute<T>(
  Widget page, {
  Alignment alignment = Alignment.bottomCenter,
}) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 540),
    reverseTransitionDuration: const Duration(milliseconds: 400),
    pageBuilder: (context, animation, secondary) => page,
    transitionsBuilder: (context, animation, secondary, child) {
      if (_reduced(context)) return child;
      return LiquidLensReveal(
        animation: animation,
        origin: alignment,
        child: child,
      );
    },
  );
}
