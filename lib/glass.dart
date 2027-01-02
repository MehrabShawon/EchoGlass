import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Orbital liquid glass: captured-backdrop refraction.
///
/// Why capture instead of BackdropFilter+ImageFilter.shader (v1.x)?
/// On Maximoff's phone the shader backdrop filter silently did not
/// run — the pill rendered as a transparent outline. A regular
/// fragment shader painting a captured image runs on every
/// renderer/GPU. Morphe (the reference) does the same natively:
/// AGSL over a recorded RenderNode backdrop.
///
/// 1.0.6 — what gets captured changed fundamentally. Until 1.0.5
/// the capture area held the backdrop PLUS all scrolling content
/// (text, artwork, rows, other glass paint-hidden), and every
/// surface kept its own region snapshot, refreshed on scroll /
/// rebuild / a 650ms timer. Anything that moved between captures —
/// scrolling lists, the rotating disc, section slide transitions,
/// the 900ms per-song colour morph — left glass showing a stale,
/// offset slice of somewhere else: hard colour wedges and smears
/// inside buttons and chips that matched nothing behind them
/// (Maximoff's 1.0.5 screenshots). No refresh schedule can fix
/// that; the captured thing itself moved.
///
/// Now the capture area holds ONLY the OrbitalBackdrop shapes layer
/// (discs, rings, squircles, giant word — no content, no text, no
/// other glass). That layer never scrolls and never moves; only
/// its colours morph over 900ms when the song changes. One shared
/// full-area texture per backdrop, captured on song/theme change
/// (and a few times through the morph), and every glass surface
/// samples it at its live on-screen position, computed at paint
/// time. Slices therefore always align with the shapes actually
/// behind the glass. Trade-off, accepted: glass refracts the
/// backdrop scenery, not the text/artwork passing behind it —
/// content drawn on glass stays sharp as its child either way.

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

/// Owns the shared backdrop texture for one screen. Wrap the whole
/// screen (backdrop + content + glass chrome) in this, mark ONLY
/// the backdrop shapes layer with [GlassCaptureArea], and pass a
/// [captureKey] that changes exactly when the backdrop's colours or
/// word change (song seed + artist) so captures stay deterministic:
/// no scroll captures, no per-rebuild captures.
class GlassBackdrop extends StatefulWidget {
  const GlassBackdrop({
    super.key,
    required this.child,
    this.captureKey,
    this.living = false,
  });
  final Widget child;
  final Object? captureKey;

  /// Living scenery: the backdrop shapes drift/pulse, so the
  /// captured texture refreshes on a throttled async schedule.
  /// 1.0.15 performance pass (Maximoff: background laggy):
  /// ~4fps at 1.0x resolution, paused while scrolling, when
  /// backgrounded, offscreen (TickerMode) or reduced-motion.
  /// Drift is slow, so 4fps refraction still reads alive while
  /// scroll/springs keep the frame budget. Solid themes calm.
  final bool living;

  static const livingCaptureInterval = Duration(milliseconds: 240);
  static const livingCapturePixelRatio = 1.0;

  static GlassBackdropState? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassScope>()?.state;

  @override
  State<GlassBackdrop> createState() => GlassBackdropState();
}

class GlassBackdropState extends State<GlassBackdrop> {
  final GlobalKey boundaryKey = GlobalKey();

  /// The one shared backdrop texture + its logical size. Every
  /// glass surface under this backdrop samples this image.
  final ValueNotifier<ui.Image?> image = ValueNotifier(null);
  Size imageSize = Size.zero;

  final Set<_RenderGlass> _surfaces = {};
  final List<Timer> _timers = [];
  bool _captureQueued = false;
  bool _scrollRepaintQueued = false;
  bool _livingFrameQueued = false;
  Duration _lastLivingCapture = Duration.zero;
  bool _livingInFlight = false;

  /// Scroll position of the nearest scrollable, for
  /// scroll-linked scenery shift (refraction changes while
  /// scrolling, 1.0.14).
  final ValueNotifier<double> scrollPixels = ValueNotifier(0);

  /// Last touch point in backdrop coordinates + strength,
  /// for the touch light the scenery paints (and glass
  /// refracts) near the finger.
  final ValueNotifier<(Offset, double)> touchLight =
      ValueNotifier((Offset.zero, 0.0));
  Timer? _touchFade;
  DateTime _lastScrollAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _queueCapture();
    // Route/section transitions move glass via transform layers
    // without repainting it; repaint once they settle so offsets
    // are recomputed at the resting position.
    _later(460, repaintSurfaces);
    _later(950, repaintSurfaces);
    // A failed first capture (route transition) must not leave
    // opaque fallback slabs forever (1.0.11 player): retry.
    _later(500, _captureIfMissing);
    _later(1100, _captureIfMissing);
    _later(2000, _captureIfMissing);
    _syncLiving();
  }

  void _syncLiving() {
    if (!widget.living || _livingFrameQueued) return;
    _livingFrameQueued = true;
    SchedulerBinding.instance.scheduleFrameCallback(_livingFrame);
  }

  // Frame-driven throttle (~9fps): scenery animates every
  // frame anyway, and no periodic timer keeps the app (or
  // tests) awake when nothing is moving.
  void _livingFrame(Duration stamp) {
    _livingFrameQueued = false;
    if (!mounted || !widget.living) return;
    if (stamp - _lastLivingCapture >= GlassBackdrop.livingCaptureInterval) {
      _lastLivingCapture = stamp;
      _livingCapture();
    }
    _syncLiving();
  }

  Future<void> _livingCapture() async {
    if (!mounted || _livingInFlight) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (!TickerMode.of(context)) return;
    // Never compete with an active scroll for the frame.
    if (DateTime.now().difference(_lastScrollAt) <
        const Duration(milliseconds: 200)) {
      return;
    }
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return;
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize || boundary.size.isEmpty) {
      return;
    }
    _livingInFlight = true;
    try {
      const dpr = GlassBackdrop.livingCapturePixelRatio;
      final captured = await boundary.toImage(pixelRatio: dpr);
      if (!mounted) {
        captured.dispose();
        return;
      }
      final old = image.value;
      imageSize = boundary.size;
      image.value = captured;
      if (old != null) _retireLater(old);
    } catch (_) {
      // Mid-layout capture failure: next tick retries.
    } finally {
      _livingInFlight = false;
    }
  }

  @override
  void didUpdateWidget(GlassBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.living != widget.living) _syncLiving();
    if (oldWidget.captureKey != widget.captureKey) {
      // Song/theme change: backdrop colours morph over 900ms.
      // Shapes never move, so recapturing through the morph only
      // tracks colour — edges can never misalign.
      _queueCapture();
      _later(300, _captureNow);
      _later(650, _captureNow);
      _later(1000, _captureNow);
    }
    _later(460, repaintSurfaces);
  }

  final Set<String> _pendingLater = {};
  void _later(int ms, void Function() fn) {
    // Coalesce: didUpdateWidget fires on every rebuild; without
    // this, timers pile up unbounded during playback/theme morphs.
    final key = '$ms/${fn.hashCode}';
    if (!_pendingLater.add(key)) return;
    _timers.add(
      Timer(Duration(milliseconds: ms), () {
        _pendingLater.remove(key);
        if (mounted) fn();
      }),
    );
    if (_timers.length > 32) {
      _timers.removeWhere((t) => !t.isActive);
    }
  }

  void _queueCapture() {
    if (_captureQueued) return;
    _captureQueued = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _captureQueued = false;
      if (mounted) _captureNow();
    });
  }

  void _captureNow() {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize || boundary.size.isEmpty) {
      return;
    }
    try {
      final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);
      // ignore: invalid_use_of_protected_member
      final layer = boundary.layer;
      if (layer is! OffsetLayer) return;
      final captured = layer.toImageSync(
        Offset.zero & boundary.size,
        pixelRatio: dpr,
      );
      final old = image.value;
      imageSize = boundary.size;
      image.value = captured;
      if (old != null) _retireLater(old);
    } catch (_) {
      // Capture can fail mid-layout; the next scheduled capture
      // (morph steps / resize) retries.
    }
  }

  void _retireLater(ui.Image old) {
    // Retire after two frames: already-recorded layer pictures
    // may still reference the old texture briefly.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
    });
  }

  /// Backdrop area resized (rotation, sheet height): recapture so
  /// the texture size matches the shapes on screen.
  void requestRecapture() => _queueCapture();
  void _captureIfMissing() { if (image.value == null) _captureNow(); }

  void repaintSurfaces() {
    final boundary =
        boundaryKey.currentContext?.findRenderObject() as RenderBox?;
    for (final s in List.of(_surfaces)) {
      if (!s.attached || !s.hasSize) continue;
      // Skip offscreen surfaces (long lists): repainting every
      // row's shader per scroll frame is wasted GPU work.
      if (boundary != null && boundary.hasSize) {
        final pos =
            s.localToGlobal(Offset.zero) - boundary.localToGlobal(Offset.zero);
        if (pos.dy + s.size.height < -80 ||
            pos.dy > boundary.size.height + 80 ||
            pos.dx + s.size.width < -80 ||
            pos.dx > boundary.size.width + 80) {
          continue;
        }
      }
      s.markNeedsPaint();
    }
  }

  @override
  void dispose() {
    _touchFade?.cancel();
    scrollPixels.dispose();
    touchLight.dispose();
    for (final t in _timers) {
      t.cancel();
    }
    image.value?.dispose();
    image.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Scrolling moves glass surfaces without repainting them
    // (layer offsets shift), which would freeze their sampled
    // backdrop offset. Repainting is shader-only — no capture —
    // so it is cheap enough per scroll frame.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onTouch,
      onPointerMove: _onTouch,
      onPointerUp: (_) => _fadeTouch(),
      onPointerCancel: (_) => _fadeTouch(),
      child: NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.axis == Axis.vertical) {
          scrollPixels.value = n.metrics.pixels;
          _lastScrollAt = DateTime.now();
        }
        // Coalesce to one repaint pass per frame: scroll
        // notifications can fire several times per frame and
        // each pass walks every glass surface (visual pass).
        if (!_scrollRepaintQueued) {
          _scrollRepaintQueued = true;
          SchedulerBinding.instance.addPostFrameCallback((_) {
            _scrollRepaintQueued = false;
            if (mounted) repaintSurfaces();
          });
        }
        return false;
      },
      child: _GlassScope(state: this, child: widget.child),
      ),
    );
  }

  void _onTouch(PointerEvent e) {
    if (!widget.living) return;
    if (MediaQuery.disableAnimationsOf(context)) return;
    final boundary =
        boundaryKey.currentContext?.findRenderObject() as RenderBox?;
    if (boundary == null || !boundary.hasSize) return;
    _touchFade?.cancel();
    touchLight.value = (
      e.position - boundary.localToGlobal(Offset.zero),
      1.0,
    );
  }

  void _fadeTouch() {
    _touchFade?.cancel();
    _touchFade = Timer(const Duration(milliseconds: 650), () {
      if (mounted) touchLight.value = (touchLight.value.$1, 0.0);
    });
  }
}

class _GlassScope extends InheritedWidget {
  const _GlassScope({required this.state, required super.child});
  final GlassBackdropState state;
  @override
  bool updateShouldNotify(_GlassScope old) => old.state != state;
}

/// Marks ONLY the backdrop shapes layer (OrbitalBackdrop, plus a
/// dim overlay in sheets) as the captured texture. Content and
/// glass chrome must sit OUTSIDE this but INSIDE [GlassBackdrop] —
/// capturing content is what caused the stale-slice glitches.
class GlassCaptureArea extends StatelessWidget {
  const GlassCaptureArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final state = GlassBackdrop.of(context);
    return RepaintBoundary(key: state?.boundaryKey, child: child);
  }
}

class GlassStyle {
  const GlassStyle({
    this.intensity = 0.05, // 5% clear liquid .. 100% frosted
    this.tint = const Color(0xFF1A1C22),
    this.tintAmount = 0.0,
    this.tintStrength = 0.0,
    this.clarity = 0.0,
    this.solidColor,
  });
  final double intensity;
  final Color tint;
  final double tintAmount;

  /// Floor for tint opacity (0 = Morphe recipe). Deep-navy
  /// surfaces set ~0.8 so they read navy over any backdrop.
  final double tintStrength;
  /// 1 = clear large-panel glass (player): veil nearly gone,
  /// wider bevel, stronger rim. 0 = 1.0.6 orb recipe.
  final double clarity;
  /// Non-null = solid surface, no shader (AMOLED / solid light).
  final Color? solidColor;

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

class _GlassSurfaceState extends State<GlassSurface>
    with SingleTickerProviderStateMixin {
  GlassBackdropState? _backdrop;

  /// Press-contact light (LiquidDroid mechanism, 1.0.13): while a
  /// finger is down on the glass, the shader brightens a soft spot
  /// at the contact and deepens rim refraction facing it. Passive
  /// Listener — never competes with the child's gestures. Resting
  /// glass is byte-for-byte the approved recipe.
  final ValueNotifier<(Offset, double)> _contact =
      ValueNotifier((Offset.zero, 0.0));
  late final AnimationController _contactAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 380),
  )..addListener(_pushContact);
  Offset _contactAt = Offset.zero;

  void _pushContact() {
    _contact.value = (_contactAt, Curves.easeOut.transform(_contactAnim.value));
  }

  void _onPointerDown(PointerDownEvent e) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _contactAt = e.localPosition;
    _contactAnim.forward();
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_contactAnim.value == 0) return;
    _contactAt = e.localPosition;
    _pushContact();
  }

  void _onPointerEnd(PointerEvent e) => _contactAnim.reverse();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final backdrop = GlassBackdrop.of(context);
    if (backdrop != _backdrop) {
      _backdrop?.image.removeListener(_onImage);
      _backdrop = backdrop;
      _backdrop?.image.addListener(_onImage);
    }
  }

  void _onImage() {
    // No setState: _RenderGlass listens to the image notifier
    // and repaints shader-only. Rebuilding every glass row on
    // each living capture was a major lag source (1.0.15).
  }

  @override
  void dispose() {
    _contactAnim.dispose();
    _contact.dispose();
    _backdrop?.image.removeListener(_onImage);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    final solid = widget.style.solidColor;
    if (solid != null) {
      final dark = solid.computeLuminance() < 0.5;
      return Material(
        color: solid,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: dark
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.black.withValues(alpha: 0.10),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: widget.child,
      );
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: Container(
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
              child: _GlassPaint(
                backdrop: _backdrop,
                image: _backdrop?.image.value,
                imageNotifier: _backdrop?.image,
                imageSize: _backdrop?.imageSize ?? Size.zero,
                radius: widget.radius,
                style: widget.style,
                selectedCenter: widget.selectedCenter,
                selectedSize: widget.selectedSize,
                contact: _contact,
              ),
            ),
            widget.child,
          ],
        ),
      ),
      ),
    );
  }
}

class _GlassPaint extends LeafRenderObjectWidget {
  const _GlassPaint({
    required this.backdrop,
    required this.image,
    required this.imageNotifier,
    required this.imageSize,
    required this.radius,
    required this.style,
    required this.selectedCenter,
    required this.selectedSize,
    required this.contact,
  });

  final GlassBackdropState? backdrop;
  final ui.Image? image;
  final ValueNotifier<ui.Image?>? imageNotifier;
  final Size imageSize;
  final double radius;
  final GlassStyle style;
  final Offset? selectedCenter;
  final Size? selectedSize;
  final ValueNotifier<(Offset, double)> contact;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlass(
    backdrop: backdrop,
    image: image,
    imageNotifier: imageNotifier,
    imageSize: imageSize,
    radius: radius,
    style: style,
    selectedCenter: selectedCenter,
    selectedSize: selectedSize,
    contact: contact,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderGlass renderObject) {
    renderObject
      ..backdrop = backdrop
      ..image = image
      ..imageNotifier = imageNotifier
      ..imageSize = imageSize
      ..radius = radius
      ..style = style
      ..selectedCenter = selectedCenter
      ..selectedSize = selectedSize
      ..contact = contact;
  }
}

class _RenderGlass extends RenderBox {
  _RenderGlass({
    required this._backdrop,
    required this._image,
    required this._imageNotifier,
    required this._imageSize,
    required this._radius,
    required this._style,
    required this._selectedCenter,
    required this._selectedSize,
    required this._contact,
  });

  ValueNotifier<(Offset, double)> _contact;
  set contact(ValueNotifier<(Offset, double)> v) {
    if (_contact == v) return;
    if (attached) _contact.removeListener(markNeedsPaint);
    _contact = v;
    if (attached) _contact.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  GlassBackdropState? _backdrop;
  set backdrop(GlassBackdropState? v) {
    if (_backdrop == v) return;
    _backdrop?._surfaces.remove(this);
    _backdrop = v;
    if (attached) _backdrop?._surfaces.add(this);
    markNeedsPaint();
  }

  ValueNotifier<ui.Image?>? _imageNotifier;
  set imageNotifier(ValueNotifier<ui.Image?>? v) {
    if (_imageNotifier == v) return;
    if (attached) _imageNotifier?.removeListener(markNeedsPaint);
    _imageNotifier = v;
    if (attached) _imageNotifier?.addListener(markNeedsPaint);
    if (v?.value != null) _image = v!.value;
    markNeedsPaint();
  }

  ui.Image? _image;
  set image(ui.Image? v) {
    if (_image == v) return;
    _image = v;
    markNeedsPaint();
  }

  Size _imageSize;
  set imageSize(Size v) {
    if (_imageSize == v) return;
    _imageSize = v;
    markNeedsPaint();
  }

  double _radius;
  set radius(double v) {
    if (_radius == v) return;
    _radius = v;
    markNeedsPaint();
  }

  GlassStyle _style;
  set style(GlassStyle v) {
    if (_style.intensity == v.intensity &&
        _style.tint == v.tint &&
        _style.tintAmount == v.tintAmount &&
        _style.tintStrength == v.tintStrength &&
        _style.clarity == v.clarity &&
        _style.solidColor == v.solidColor) {
      return;
    }
    _style = v;
    markNeedsPaint();
  }

  Offset? _selectedCenter;
  set selectedCenter(Offset? v) {
    if (_selectedCenter == v) return;
    _selectedCenter = v;
    markNeedsPaint();
  }

  Size? _selectedSize;
  set selectedSize(Size? v) {
    if (_selectedSize == v) return;
    _selectedSize = v;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _backdrop?._surfaces.add(this);
    _contact.addListener(markNeedsPaint);
    _imageNotifier?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _contact.removeListener(markNeedsPaint);
    _imageNotifier?.removeListener(markNeedsPaint);
    _backdrop?._surfaces.remove(this);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  void performResize() {
    size = constraints.biggest;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final program = _program;
    // Live position: where this surface actually is on screen
    // right now, relative to the captured backdrop. Computed at
    // paint time, never cached from an earlier layout/scroll.
    var sampleOffset = Offset.zero;
    final boundary =
        _backdrop?.boundaryKey.currentContext?.findRenderObject() as RenderBox?;
    if (boundary != null && boundary.hasSize) {
      sampleOffset =
          localToGlobal(Offset.zero) - boundary.localToGlobal(Offset.zero);
      if (_image != null && _imageSize != boundary.size) {
        _backdrop?.requestRecapture();
      }
    }
    _image = _imageNotifier?.value ?? _image;
    if (program == null || _image == null || _imageSize.isEmpty) {
      // Pre-capture / shader-load fallback: dark translucent + rim.
      // Only ever visible for the first frame.
      final rect = offset & size;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(_radius)),
        Paint()..color = _style.tint.withValues(alpha: 0.22),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(_radius)),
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
    f(_imageSize.width);
    f(_imageSize.height); // u_img_size
    f(sampleOffset.dx);
    f(sampleOffset.dy); // u_offset
    f(_radius); // u_radius
    f(_style.frostRadius); // u_frost
    f(_selectedCenter?.dx ?? 0);
    f(_selectedCenter?.dy ?? 0); // u_sel_center
    f(_selectedSize?.width ?? 1);
    f(_selectedSize?.height ?? 1); // u_sel_size
    f(_selectedCenter != null ? 1 : 0); // u_sel_on
    f(_style.tintAmount); // u_tint
    f(_style.tint.r);
    f(_style.tint.g);
    f(_style.tint.b); // u_tint_rgb
    f(_style.tintStrength); // u_tint_strength
    f(_style.clarity); // u_clarity
    final contact = _contact.value;
    f(contact.$1.dx);
    f(contact.$1.dy);
    f(contact.$2); // u_contact
    shader.setImageSampler(0, _image!);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    canvas.restore();
  }
}
