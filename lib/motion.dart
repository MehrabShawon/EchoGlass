import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Butter springs (1.0.14). Maximoff: Orbital lacked the smooth
/// spring animation LiquidDroid's gallery has. Their dynamics
/// (dynamics.rs, Apache-2.0) drive controls with under-damped
/// springs — press squishes, release overshoots and settles.
/// This is that idea in Flutter physics: every value below is a
/// real SpringSimulation with velocity carry, never a timed
/// curve, so interrupting/retargeting mid-flight stays smooth.

/// Spring recipes: (stiffness, damping ratio-ish via damping).
/// damping = 2*sqrt(stiffness)*ratio; ratio <1 overshoots.
class Butter {
  /// Rail lens / dock selection glide: quick, gentle overshoot.
  static const glide = SpringDescription(mass: 1, stiffness: 260, damping: 24);
  /// Press squish: fast in, bouncy out.
  static const press = SpringDescription(mass: 1, stiffness: 520, damping: 26);
  /// Panels/disc entrance: soft settle.
  static const settle = SpringDescription(mass: 1, stiffness: 170, damping: 19);
  /// Chip selection pop.
  static const pop = SpringDescription(mass: 1, stiffness: 380, damping: 22);
}

/// Animates [target] with a spring whenever it changes,
/// carrying velocity across retargets (scrubbing the rail,
/// rapid chip taps). Reduced motion: jumps instantly.
class ButterSpring extends StatefulWidget {
  const ButterSpring({
    super.key,
    required this.target,
    required this.builder,
    this.spring = Butter.glide,
    this.child,
  });
  final double target;
  final SpringDescription spring;
  final Widget Function(BuildContext, double, Widget?) builder;
  final Widget? child;

  @override
  State<ButterSpring> createState() => _ButterSpringState();
}

class _ButterSpringState extends State<ButterSpring>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: widget.target,
  );

  @override
  void didUpdateWidget(ButterSpring old) {
    super.didUpdateWidget(old);
    if (old.target == widget.target) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = widget.target;
      return;
    }
    _c.animateWith(
      SpringSimulation(widget.spring, _c.value, widget.target, _c.velocity),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (context, child) => widget.builder(context, _c.value, child),
    child: widget.child,
  );
}

/// Press squish: scale dips while a finger is down and springs
/// back with overshoot on release. Passive Listener, never
/// competes with child gestures. [squish] is the pressed scale.
class PressSquish extends StatefulWidget {
  const PressSquish({super.key, required this.child, this.squish = 0.94});
  final Widget child;
  final double squish;

  @override
  State<PressSquish> createState() => _PressSquishState();
}

class _PressSquishState extends State<PressSquish>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );

  void _to(double target) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _c.animateWith(
      SpringSimulation(Butter.press, _c.value, target, _c.velocity),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _to(widget.squish),
      onPointerUp: (_) => _to(1),
      onPointerCancel: (_) => _to(1),
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) =>
            Transform.scale(scale: _c.value.clamp(0.85, 1.12), child: child),
        child: widget.child,
      ),
    );
  }
}

/// Entrance: rises + scales in on a settle spring, once.
/// Used for capsule, sheets' content, player panels.
class SpringIn extends StatefulWidget {
  const SpringIn({super.key, required this.child, this.delay = Duration.zero});
  final Widget child;
  final Duration delay;

  @override
  State<SpringIn> createState() => _SpringInState();
}

class _SpringInState extends State<SpringIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (widget.delay > Duration.zero) {
        await Future<void>.delayed(widget.delay);
      }
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _c.value = 1;
        return;
      }
      _c.animateWith(SpringSimulation(Butter.settle, 0, 1, 0));
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (_, child) {
      final t = _c.value;
      return Opacity(
        opacity: t.clamp(0.0, 1.0),
        // Translate+fade only: scaling entrance shrank tap
        // targets below 48dp mid-animation.
        child: Transform.translate(
          offset: Offset(0, 26 * (1 - t)),
          child: child,
        ),
      );
    },
    child: widget.child,
  );
}

/// Test/diagnostic: sample a spring's trajectory. Overshoot
/// above 1 proves under-damped butter, not a timed ease.
List<double> springSamples(
  SpringDescription spring, {
  double seconds = 1.2,
  int steps = 72,
}) {
  final sim = SpringSimulation(spring, 0, 1, 0);
  return [
    for (var i = 0; i <= steps; i++) sim.x(seconds * i / steps),
  ];
}

double springOvershoot(SpringDescription spring) =>
    springSamples(spring).reduce(math.max) - 1;
