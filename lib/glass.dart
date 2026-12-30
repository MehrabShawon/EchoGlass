import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// EchoGlass v2 liquid glass: captured-backdrop refraction.
///
/// Why capture instead of BackdropFilter+ImageFilter.shader (v1.x)?
/// On Maximoff's phone the shader backdrop filter silently did not
/// run — the pill rendered as a transparent outline. A regular
/// fragment shader painting a captured image of the content behind
/// the glass runs on every renderer/GPU. Morphe (the reference) does
/// the same thing natively: AGSL over a recorded RenderNode backdrop.
/// We capture only the glass region + margin, on scroll/animation
/// frames, so cost stays small.

ui.FragmentProgram? _program;
Future<void>? _loading;
String glassStatus = 'loading';

Future<void> preloadGlass() {
  if (_program != null) return Future.value();
  return _loading ??= () async {
    try {
      _program = await ui.FragmentProgram.fromAsset(
        'assets/shaders/liquid_glass.frag',
      );
      glassStatus = 'active (captured-backdrop refraction)';
    } catch (e) {
      glassStatus = 'shader failed to load: $e';
    }
  }();
}

/// Marks the content that glass surfaces refract. Wrap the page body
/// (background + lists) in this; floating glass chrome sits outside
/// it in the same Stack.
class GlassBackdrop extends StatefulWidget {
  const GlassBackdrop({super.key, required this.child});
  final Widget child;

  static GlassBackdropState? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassScope>()?.state;

  @override
  State<GlassBackdrop> createState() => GlassBackdropState();
}

class GlassBackdropState extends State<GlassBackdrop> {
  final GlobalKey boundaryKey = GlobalKey();
  final ValueNotifier<int> generation = ValueNotifier(0);
  bool _frameQueued = false;

  void markDirty() {
    if (_frameQueued) return;
    _frameQueued = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _frameQueued = false;
      generation.value++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return _GlassScope(state: this, child: widget.child);
  }
}

class _GlassScope extends InheritedWidget {
  const _GlassScope({required this.state, required super.child});
  final GlassBackdropState state;
  @override
  bool updateShouldNotify(_GlassScope old) => old.state != state;
}

/// The captured region: colour backdrop + scrolling content.
/// Glass chrome must sit OUTSIDE this but INSIDE [GlassBackdrop].
class GlassCaptureArea extends StatelessWidget {
  const GlassCaptureArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final state = GlassBackdrop.of(context);
    return NotificationListener<ScrollNotification>(
      onNotification: (_) {
        state?.markDirty();
        return false;
      },
      child: RepaintBoundary(key: state?.boundaryKey, child: child),
    );
  }
}

class GlassStyle {
  const GlassStyle({
    this.intensity = 0.05, // 5% clear liquid .. 100% frosted
    this.tint = const Color(0xFF1A1C22),
    this.tintAmount = 0.0,
  });
  final double intensity;
  final Color tint;
  final double tintAmount;

  double get frostRadius {
    if (intensity <= 0.35) return 0; // Morphe: blur 0
    final t = (intensity - 0.35) / 0.65;
    return 18 * t * t;
  }
}

/// A liquid-glass surface. [child] is drawn sharp on top of the glass.
class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 32,
    this.style = const GlassStyle(),
    this.selectedCenter,
    this.selectedSize,
    this.shadow = true,
  });

  final Widget child;
  final double radius;
  final GlassStyle style;

  /// Selected-tab zoom lens geometry in local px (nav pill only).
  final Offset? selectedCenter;
  final Size? selectedSize;
  final bool shadow;

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

class _GlassSurfaceState extends State<GlassSurface> {
  ui.Image? _image;
  Offset _offset = Offset.zero; // widget origin inside captured image
  Size _imgSize = Size.zero;
  int _seenGeneration = -1;
  Rect? _lastRect;
  double _lastIntensity = -1;
  GlassBackdropState? _backdrop;

  static const double _margin = 28;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final backdrop = GlassBackdrop.of(context);
    if (backdrop != _backdrop) {
      _backdrop?.generation.removeListener(_onDirty);
      _backdrop = backdrop;
      _backdrop?.generation.addListener(_onDirty);
    }
    _scheduleCapture();
  }

  @override
  void didUpdateWidget(GlassSurface old) {
    super.didUpdateWidget(old);
    _scheduleCapture();
  }

  @override
  void dispose() {
    _backdrop?.generation.removeListener(_onDirty);
    _image?.dispose();
    super.dispose();
  }

  void _onDirty() => _scheduleCapture();

  void _scheduleCapture() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _capture();
    });
  }

  void _capture() {
    final backdrop = _backdrop;
    final boundary =
        backdrop?.boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    final box = context.findRenderObject() as RenderBox?;
    if (boundary == null || box == null || !box.hasSize) return;
    final gen = backdrop!.generation.value;
    // Global rect of this surface, in boundary-local coordinates.
    final globalTopLeft = box.localToGlobal(Offset.zero);
    final boundaryTopLeft = boundary.localToGlobal(Offset.zero);
    final local = globalTopLeft - boundaryTopLeft;
    final rect = Rect.fromLTWH(
      local.dx - _margin,
      local.dy - _margin,
      box.size.width + _margin * 2,
      box.size.height + _margin * 2,
    ).intersect(Offset.zero & boundary.size);
    if (rect.isEmpty) return;
    if (_image != null &&
        _lastRect == rect &&
        _seenGeneration == gen &&
        _lastIntensity == widget.style.intensity) {
      return;
    }
    _lastRect = rect;
    _lastIntensity = widget.style.intensity;
    try {
      final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
      // ignore: invalid_use_of_protected_member
      final layer = boundary.layer;
      if (layer is! OffsetLayer) return;
      final image = layer.toImageSync(rect, pixelRatio: dpr);
      final old = _image;
      setState(() {
        _image = image;
        _offset = Offset(local.dx - rect.left, local.dy - rect.top);
        _imgSize = rect.size;
        _seenGeneration = gen;
      });
      old?.dispose();
    } catch (_) {
      // Capture can fail mid-layout; next dirty frame retries.
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    return Container(
      decoration: widget.shadow
          ? BoxDecoration(
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            )
          : null,
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _GlassPainter(
                  image: _image,
                  offset: _offset,
                  imgSize: _imgSize,
                  radius: widget.radius,
                  style: widget.style,
                  selectedCenter: widget.selectedCenter,
                  selectedSize: widget.selectedSize,
                  generation: _seenGeneration,
                ),
              ),
            ),
            widget.child,
          ],
        ),
      ),
    );
  }
}

class _GlassPainter extends CustomPainter {
  _GlassPainter({
    required this.image,
    required this.offset,
    required this.imgSize,
    required this.radius,
    required this.style,
    required this.selectedCenter,
    required this.selectedSize,
    required this.generation,
  });

  final ui.Image? image;
  final Offset offset;
  final Size imgSize;
  final double radius;
  final GlassStyle style;
  final Offset? selectedCenter;
  final Size? selectedSize;
  final int generation;

  @override
  void paint(Canvas canvas, Size size) {
    final program = _program;
    if (program == null || image == null || imgSize.isEmpty) {
      // Pre-capture / shader-load fallback: dark translucent + rim.
      // Only ever visible for the first frame.
      final rect = Offset.zero & size;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(radius)),
        Paint()..color = const Color(0xCC1A1C22),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(radius)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: 0.35),
      );
      return;
    }
    final shader = program.fragmentShader();
    var i = 0;
    void f(double v) => shader.setFloat(i++, v);
    f(size.width);
    f(size.height); // u_size
    f(imgSize.width);
    f(imgSize.height); // u_img_size
    f(offset.dx);
    f(offset.dy); // u_offset
    f(radius); // u_radius
    f(style.frostRadius); // u_frost
    f(selectedCenter?.dx ?? 0);
    f(selectedCenter?.dy ?? 0); // u_sel_center
    f(selectedSize?.width ?? 1);
    f(selectedSize?.height ?? 1); // u_sel_size
    f(selectedCenter != null ? 1 : 0); // u_sel_on
    f(style.tintAmount); // u_tint
    f(style.tint.r);
    f(style.tint.g);
    f(style.tint.b); // u_tint_rgb
    shader.setImageSampler(0, image!);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.image != image ||
      old.offset != offset ||
      old.radius != radius ||
      old.style.intensity != style.intensity ||
      old.style.tint != style.tint ||
      old.style.tintAmount != style.tintAmount ||
      old.selectedCenter != selectedCenter ||
      old.selectedSize != selectedSize ||
      old.generation != generation;
}
