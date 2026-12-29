import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'glass.dart';
import 'models.dart';
import 'playlist_identity.dart';

/// Primary accent from the active Material 3 scheme (wallpaper / palette /
/// artwork seed). All surfaces should take colors from the scheme, never
/// from a hardcoded palette.
Color accentOf(AppController c) => c.scheme.primary;

/// Artwork-driven solid colour (v1.1.1, Namida-style player theming):
/// when the current song's artwork dominant colour is known, player
/// accents take that colour directly — saturated and lightness-clamped
/// so it stays readable on the deep backdrop — instead of the generic
/// scheme primary. Falls back to the scheme accent with no artwork.
Color artworkAccentOf(AppController c) {
  final hsl = HSLColor.fromColor(c.artworkSeed ?? c.scheme.primary);
  return hsl
      .withSaturation(hsl.saturation.clamp(0.55, 0.92))
      .withLightness(hsl.lightness.clamp(0.52, 0.68))
      .toColor();
}

/// Album artwork with a vibrant generated fallback (gradient + note glyph),
/// so every song looks designed even without embedded art.
class Artwork extends StatelessWidget {
  final AppController c;
  final Song song;
  final double size;
  final double radius;
  const Artwork(
    this.c,
    this.song, {
    super.key,
    this.size = 56,
    this.radius = 16,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: c.artwork(song),
      builder: (context, snap) {
        final bytes = snap.data;
        final scheme = Theme.of(context).colorScheme;
        // Deep scheme-tinted placeholder (not flat black, not ash),
        // solid accent glyph, glass rim overlay below.
        // Unique solid placeholder colour per song (hue rotated from
        // the scheme seed by id) — colour blocking, no gradient.
        final seed = HSLColor.fromColor(scheme.primary);
        final bg = seed
            .withHue((seed.hue + (song.id.hashCode % 5) * 36) % 360)
            .withSaturation(0.52)
            .withLightness(0.16)
            .toColor();
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            color: bg,
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (bytes != null)
                Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  cacheWidth: (size * 2).round(),
                )
              else
                Icon(
                  Icons.music_note_rounded,
                  color: Colors.white.withValues(alpha: 0.85),
                  size: size * 0.34,
                ),
              // Subtle rim only. v1.1.0: the bright specular line across
              // the top edge pooled into a white flash on every small
              // rounded-square tile (Maximoff's screenshot) — removed.
              // One faint outline, nothing on the top edge.
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                      width: 1,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Playlist cover (v1.1.7, Booming Music inspiration): a symmetrical
/// 2x2 mosaic — first songs' artwork where present, solid saturated
/// preset quadrants where not — with a small liquid-glass lens badge
/// centred over the colour so refraction has something to bend.
/// One uniform outline all the way around; no gradient, no ash.
class PlaylistCover extends StatelessWidget {
  final AppController c;
  final List<Song> songs;
  final PlaylistCoverPreset preset;
  final double size;
  final IconData badgeIcon;
  const PlaylistCover(
    this.c, {
    super.key,
    required this.songs,
    required this.preset,
    this.size = 64,
    this.badgeIcon = Icons.queue_music_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final cell = size / 2;
    Widget quadrant(int i) {
      // Solid saturated quadrant first; real artwork covers it when
      // the song has embedded art. (Artwork's dark placeholder would
      // muddy the mosaic, so it is not used here.)
      final base = Container(
        width: cell,
        height: cell,
        color: preset.quadrants[i],
        child: Icon(
          Icons.music_note_rounded,
          color: Colors.white.withValues(alpha: 0.9),
          size: cell * 0.42,
        ),
      );
      if (i >= songs.length) return base;
      return FutureBuilder<Uint8List?>(
        future: c.artwork(songs[i]),
        builder: (context, snap) {
          final bytes = snap.data;
          if (bytes == null) return base;
          return Image.memory(
            bytes,
            width: cell,
            height: cell,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            cacheWidth: (cell * 2).round(),
          );
        },
      );
    }

    return SizedBox(
      key: const Key('playlist-cover'),
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(size * 0.22),
            child: Column(
              children: [
                Row(children: [quadrant(0), quadrant(1)]),
                Row(children: [quadrant(2), quadrant(3)]),
              ],
            ),
          ),
          IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(size * 0.22),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.22),
                  width: 1,
                ),
              ),
            ),
          ),
          // Glass lens badge over the saturated mosaic centre.
          Glass(
            lens: true,
            radius: 999,
            reflectionStrength: 1.2,
            child: SizedBox(
              width: size * 0.42,
              height: size * 0.42,
              child: Icon(badgeIcon, color: Colors.white, size: size * 0.24),
            ),
          ),
        ],
      ),
    );
  }
}

/// Regular seekbar, exactly as asked: a line, the played part highlighted,
/// a circle thumb. Tap anywhere = instant seek. Drag = live scrub with
/// instant seek on release (and throttled seeks while dragging).
class RegularSeekBar extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final Color accent;
  final ValueChanged<Duration> onSeek;
  const RegularSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.accent,
    required this.onSeek,
  });

  @override
  State<RegularSeekBar> createState() => _RegularSeekBarState();
}

class _RegularSeekBarState extends State<RegularSeekBar> {
  double? _dragFraction;
  DateTime _lastSeek = DateTime.fromMillisecondsSinceEpoch(0);

  double get _fraction {
    if (_dragFraction != null) return _dragFraction!;
    if (widget.duration.inMilliseconds <= 0) return 0;
    return (widget.position.inMilliseconds / widget.duration.inMilliseconds)
        .clamp(0.0, 1.0);
  }

  void _seekToFraction(double f, {bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastSeek).inMilliseconds < 140) return;
    _lastSeek = now;
    widget.onSeek(
      Duration(
        milliseconds: (widget.duration.inMilliseconds * f.clamp(0, 1)).round(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = Duration(
      milliseconds: (widget.duration.inMilliseconds * _fraction).round(),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            double fracAt(double dx) => (dx / width).clamp(0.0, 1.0);
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                final f = fracAt(d.localPosition.dx);
                setState(() => _dragFraction = f);
                _seekToFraction(f, force: true); // instant seek on tap
                Future<void>.delayed(const Duration(milliseconds: 60), () {
                  if (mounted) setState(() => _dragFraction = null);
                });
              },
              onHorizontalDragStart: (d) =>
                  setState(() => _dragFraction = fracAt(d.localPosition.dx)),
              onHorizontalDragUpdate: (d) {
                final f = fracAt(d.localPosition.dx);
                setState(() => _dragFraction = f);
                _seekToFraction(f);
              },
              onHorizontalDragEnd: (_) {
                if (_dragFraction != null) {
                  _seekToFraction(_dragFraction!, force: true);
                }
                setState(() => _dragFraction = null);
              },
              child: SizedBox(
                height: 36,
                width: width,
                child: CustomPaint(
                  painter: _SeekPainter(
                    fraction: _fraction,
                    accent: widget.accent,
                    dragging: _dragFraction != null,
                  ),
                ),
              ),
            );
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              fmtDur(shown),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              fmtDur(widget.duration),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 13,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SeekPainter extends CustomPainter {
  final double fraction;
  final Color accent;
  final bool dragging;
  _SeekPainter({
    required this.fraction,
    required this.accent,
    required this.dragging,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final track = Paint()
      ..color = Colors.white.withValues(alpha: 0.22)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(2, y), Offset(size.width - 2, y), track);
    final playedX = 2 + (size.width - 4) * fraction;
    final played = Paint()
      ..color = accent
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(2, y), Offset(playedX, y), played);
    // circle thumb with glow
    canvas.drawCircle(
      Offset(playedX, y),
      dragging ? 13 : 10,
      Paint()..color = accent.withValues(alpha: 0.35),
    );
    canvas.drawCircle(
      Offset(playedX, y),
      dragging ? 9 : 7.5,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      Offset(playedX, y),
      dragging ? 5 : 4,
      Paint()..color = accent,
    );
  }

  @override
  bool shouldRepaint(_SeekPainter old) =>
      old.fraction != fraction ||
      old.dragging != dragging ||
      old.accent != accent;
}

/// Deterministic per-track waveform shape (v1.1.1, Namida-inspired
/// waveform seekbar). EchoGlass has no offline audio decoder to
/// extract a true waveform, so the bar shape is generated from the
/// track identity: same track, same shape every time; different
/// tracks, visibly different rhythm. Amplitudes are smoothed so bars
/// rise and fall like phrases instead of white noise, with a gentle
/// intro/outro taper. Returns [count] values in 0.16..1.0.
List<double> waveformBarsFor(String seedKey, int count) {
  if (count <= 0) return const [];
  // FNV-1a hash of the seed -> LCG stream (stable across runs,
  // unlike String.hashCode which is only stable within a run).
  var h = 0x811c9dc5;
  for (final unit in seedKey.codeUnits) {
    h = ((h ^ unit) * 0x01000193) & 0xffffffff;
  }
  var state = h == 0 ? 0x9e3779b9 : h;
  double next() {
    state = (state * 1664525 + 1013904223) & 0xffffffff;
    return state / 0xffffffff;
  }

  // Phrase-level envelope: a few slow swells across the track.
  final swellPhase = next() * math.pi * 2;
  final swellRate = 2.2 + next() * 2.4;
  final raw = List<double>.generate(count, (i) {
    final f = count == 1 ? 0.0 : i / (count - 1);
    final swell = 0.72 + 0.28 * math.sin(swellPhase + f * math.pi * swellRate);
    final taper = 0.78 + 0.22 * math.sin(math.pi * (0.08 + 0.84 * f));
    // Beat accents: every few bars a stronger hit, like a kick pattern.
    final beat = (i % 4 == 0) ? 1.18 : 1.0;
    return (0.22 + 0.78 * next()) * swell * taper * beat;
  });
  // One light smoothing pass: neighbours relate, rhythm survives.
  for (var pass = 0; pass < 1; pass++) {
    final prev = List<double>.of(raw);
    for (var i = 0; i < count; i++) {
      final a = prev[math.max(0, i - 1)];
      final b = prev[math.min(count - 1, i + 1)];
      raw[i] = (a + prev[i] * 2 + b) / 4;
    }
  }
  final peak = raw.fold(0.0, math.max);
  return [
    for (final v in raw)
      (0.16 + 0.84 * (peak <= 0 ? 0 : v / peak)).clamp(0.16, 1.0),
  ];
}

/// Waveform seekbar (v1.1.1): the track as solid bars, played portion
/// in the solid accent/artwork colour, upcoming bars in soft white,
/// playhead bar bright. Tap = instant seek, drag = live scrub with
/// throttled seeks and a final seek on release — same contract as
/// [RegularSeekBar], which stays for compact surfaces.
class WaveformSeekBar extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final Color accent;

  /// Track identity seeding the bar shape (song id + duration).
  final String seedKey;
  final ValueChanged<Duration> onSeek;
  final double height;
  const WaveformSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.accent,
    required this.seedKey,
    required this.onSeek,
    this.height = 56,
  });

  @override
  State<WaveformSeekBar> createState() => _WaveformSeekBarState();
}

class _WaveformSeekBarState extends State<WaveformSeekBar> {
  double? _dragFraction;
  DateTime _lastSeek = DateTime.fromMillisecondsSinceEpoch(0);

  double get _fraction {
    if (_dragFraction != null) return _dragFraction!;
    if (widget.duration.inMilliseconds <= 0) return 0;
    return (widget.position.inMilliseconds / widget.duration.inMilliseconds)
        .clamp(0.0, 1.0);
  }

  void _seekToFraction(double f, {bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastSeek).inMilliseconds < 140) return;
    _lastSeek = now;
    widget.onSeek(
      Duration(
        milliseconds: (widget.duration.inMilliseconds * f.clamp(0, 1)).round(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = Duration(
      milliseconds: (widget.duration.inMilliseconds * _fraction).round(),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            double fracAt(double dx) => (dx / width).clamp(0.0, 1.0);
            return Semantics(
              slider: true,
              label: 'Seek bar',
              value: '${(_fraction * 100).round()}%',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) {
                  final f = fracAt(d.localPosition.dx);
                  setState(() => _dragFraction = f);
                  _seekToFraction(f, force: true); // instant seek on tap
                  Future<void>.delayed(const Duration(milliseconds: 60), () {
                    if (mounted) setState(() => _dragFraction = null);
                  });
                },
                onHorizontalDragStart: (d) =>
                    setState(() => _dragFraction = fracAt(d.localPosition.dx)),
                onHorizontalDragUpdate: (d) {
                  final f = fracAt(d.localPosition.dx);
                  setState(() => _dragFraction = f);
                  _seekToFraction(f);
                },
                onHorizontalDragEnd: (_) {
                  if (_dragFraction != null) {
                    _seekToFraction(_dragFraction!, force: true);
                  }
                  setState(() => _dragFraction = null);
                },
                child: SizedBox(
                  height: widget.height,
                  width: width,
                  child: CustomPaint(
                    painter: _WaveformPainter(
                      fraction: _fraction,
                      accent: widget.accent,
                      seedKey: widget.seedKey,
                      dragging: _dragFraction != null,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              fmtDur(shown),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              fmtDur(widget.duration),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 13,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final double fraction;
  final Color accent;
  final String seedKey;
  final bool dragging;
  _WaveformPainter({
    required this.fraction,
    required this.accent,
    required this.seedKey,
    required this.dragging,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final count = (size.width / 7).floor().clamp(28, 72);
    final bars = waveformBarsFor(seedKey, count);
    final slot = size.width / count;
    final barW = math.min(3.6, slot * 0.52);
    final midY = size.height / 2;
    final playhead = fraction * (count - 1);
    for (var i = 0; i < count; i++) {
      final barFrac = count == 1 ? 0.0 : i / (count - 1);
      final played = barFrac <= fraction;
      final isHead = (i - playhead).abs() < 0.5;
      // While scrubbing, bars swell around the finger (Namida feel).
      final swell = dragging
          ? 1 + 0.35 * math.exp(-math.pow(i - playhead, 2) / 18)
          : 1.0;
      final h = math.min(
        size.height,
        math.max(4.0, bars[i] * size.height * 0.92 * swell),
      );
      final color = isHead
          ? Colors.white
          : played
          ? accent
          : Colors.white.withValues(alpha: 0.30);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * slot + (slot - barW) / 2, midY - h / 2, barW, h),
          Radius.circular(barW / 2),
        ),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.fraction != fraction ||
      old.accent != accent ||
      old.seedKey != seedKey ||
      old.dragging != dragging;
}

/// Animated spectrum bars (visualizer flair inspired by Oto/Poweramp).
/// Decorative motion tied to playback state; pauses freeze the bars.
class SpectrumBars extends StatefulWidget {
  final bool playing;
  final Color accent;
  final int bars;
  final double height;
  const SpectrumBars({
    super.key,
    required this.playing,
    required this.accent,
    this.bars = 28,
    this.height = 44,
  });

  @override
  State<SpectrumBars> createState() => _SpectrumBarsState();
}

class _SpectrumBarsState extends State<SpectrumBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat();

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          return CustomPaint(
            size: Size.infinite,
            painter: _BarsPainter(
              t: widget.playing ? _anim.value : 0.12,
              accent: widget.accent,
              bars: widget.bars,
              playing: widget.playing,
            ),
          );
        },
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  final double t;
  final Color accent;
  final int bars;
  final bool playing;
  _BarsPainter({
    required this.t,
    required this.accent,
    required this.bars,
    required this.playing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bw = size.width / bars;
    for (var i = 0; i < bars; i++) {
      final wave = playing
          ? (0.35 +
                0.65 *
                    (0.5 +
                        0.5 *
                            math.sin(t * math.pi * 4 + i * 0.85) *
                            math.cos(t * math.pi * 2.3 + i * 0.37)))
          : 0.14;
      final h = size.height * wave.clamp(0.08, 1.0);
      final paint = Paint()..color = accent.withValues(alpha: 0.9);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * bw + bw * 0.22, size.height - h, bw * 0.55, h),
          const Radius.circular(4),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.t != t || old.playing != playing;
}

/// Solid colour-block backdrop (v1.1.0, PixelPlayer expressive colour
/// blocking + Eclipse 2's preview background): a deep solid base with
/// large saturated SOLID shapes — circles and rounded blocks in unique
/// theme-derived hues, crisp edges, no gradient field and no soft
/// radial orbs. Floating glass needs saturated colour with real edges
/// passing behind it: that is what bends and flares at the pill's rim
/// and melts into colour frost in its interior. A random gradient
/// gives the glass nothing to reflect (Maximoff's verdict).
class GlowBackdrop extends StatelessWidget {
  final Song? song;
  final Color accent;
  const GlowBackdrop({super.key, this.song, required this.accent});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Deep solid base.
          ColoredBox(color: _tone(scheme.primary, 0.065, 0.55)),
          // Top-right solid disc behind header + shuffle button.
          Positioned(
            top: -130,
            right: -90,
            child: _disc(_solid(scheme.primary, 0, 0.27), 330),
          ),
          // Left rounded block behind search / first cards.
          Positioned(
            top: 190,
            left: -150,
            child: Transform.rotate(
              angle: -0.32,
              child: _block(_solid(scheme.tertiary, 30, 0.24), 330, 240, 64),
            ),
          ),
          // Mid-right disc in a rotated hue (unique colour, not a
          // scheme repeat) behind the list.
          Positioned(
            top: 470,
            right: -160,
            child: _disc(_solid(scheme.secondary, 70, 0.23), 380),
          ),
          // Small bright accent disc, left, for a colour pop in gaps.
          Positioned(
            top: 640,
            left: -40,
            child: _disc(_solid(scheme.tertiary, 110, 0.27), 150),
          ),
          // Bottom colour field: two solid blocks meeting under the
          // navigation pill + circle, so the frosted pill interior
          // shows real saturated colour with an edge crossing it.
          Positioned(
            left: -60,
            bottom: -70,
            child: _block(_solid(scheme.primary, 40, 0.26), 300, 230, 72),
          ),
          Positioned(
            right: -70,
            bottom: -50,
            child: _disc(_solid(scheme.secondary, -30, 0.27), 300),
          ),
          // Thin solid dark veil only at the very top, for header text.
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 120,
            child: ColoredBox(color: Color(0x2E000000)),
          ),
        ],
      ),
    );
  }

  Color _tone(Color c, double lightness, double saturation) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withSaturation(saturation).withLightness(lightness).toColor();
  }

  /// Solid saturated colour: scheme hue rotated by [shift] degrees at a
  /// controlled lightness so white text stays readable over it.
  Color _solid(Color c, double shift, double lightness) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withHue((hsl.hue + shift) % 360)
        .withSaturation(0.62)
        .withLightness(lightness)
        .toColor();
  }

  Widget _disc(Color color, double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );

  Widget _block(Color color, double w, double h, double radius) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

void showSongMenu(
  BuildContext context,
  AppController c,
  Song song, {
  List<Song>? contextList,
}) {
  final accent = accentOf(c);
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) {
      Widget item(IconData icon, String label, VoidCallback onTap) => ListTile(
        leading: Icon(icon, color: accent),
        title: Text(
          label,
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        onTap: () {
          Navigator.pop(sheetContext);
          onTap();
        },
      );
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Glass(
          radius: 28,
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Artwork(c, song, size: 48, radius: 14),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  '${song.artist} • ${song.album}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
                ),
              ),
              const Divider(color: Colors.white24, height: 1),
              item(
                c.favorites.contains(song.id)
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                c.favorites.contains(song.id)
                    ? 'Remove from favorites'
                    : 'Add to favorites',
                () => c.toggleFavorite(song),
              ),
              item(
                Icons.playlist_play_rounded,
                'Play next',
                () => c.playNext(song),
              ),
              item(
                Icons.queue_music_rounded,
                'Add to queue',
                () => c.addToQueueEnd(song),
              ),
              item(Icons.playlist_add_rounded, 'Add to playlist', () {
                showAddToPlaylist(context, c, song);
              }),
              item(Icons.info_outline_rounded, 'Song details', () {
                showSongDetails(context, c, song);
              }),
            ],
          ),
        ),
      );
    },
  );
}

void showAddToPlaylist(BuildContext context, AppController c, Song song) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.all(12),
      child: Glass(
        radius: 28,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                'Add to playlist',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            for (final p in c.playlists)
              ListTile(
                leading: Icon(Icons.queue_music_rounded, color: accentOf(c)),
                title: Text(
                  p.name,
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  '${p.songIds.length} songs',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.65)),
                ),
                onTap: () {
                  c.addToPlaylist(p, song);
                  Navigator.pop(sheetContext);
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text('Added to ${p.name}')));
                },
              ),
            ListTile(
              leading: const Icon(Icons.add_rounded, color: Colors.white),
              title: const Text(
                'New playlist',
                style: TextStyle(color: Colors.white),
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                final name = await promptText(context, 'New playlist', 'Name');
                if (name != null && name.trim().isNotEmpty) {
                  c.createPlaylist(name);
                  c.addToPlaylist(c.playlists.last, song);
                }
              },
            ),
          ],
        ),
      ),
    ),
  );
}

void showSongDetails(BuildContext context, AppController c, Song song) {
  final rows = <(String, String)>[
    ('Title', song.title),
    ('Artist', song.artist),
    ('Album', song.album),
    ('Duration', fmtDur(song.duration)),
    if (song.genre.isNotEmpty) ('Genre', song.genre),
    if (song.year > 0) ('Year', '${song.year}'),
    ('Folder', song.folder.isEmpty ? '—' : song.folder),
    ('File', song.path.isEmpty ? 'Built-in demo' : song.path),
    ('Size', fmtSize(song.sizeBytes)),
    ('Plays', '${c.playCounts[song.id] ?? 0}'),
  ];
  showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      child: Glass(
        radius: 28,
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Artwork(c, song, size: 56, radius: 16),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    song.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 84,
                      child: Text(
                        k,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        v,
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<String?> promptText(
  BuildContext context,
  String title,
  String hint,
) async {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xFF14141A),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        style: const TextStyle(color: Colors.white),
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(dialogContext, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, ctrl.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

class SongTile extends StatelessWidget {
  final AppController c;
  final Song song;
  final VoidCallback onTap;
  final bool playing;
  const SongTile(
    this.c,
    this.song, {
    super.key,
    required this.onTap,
    this.playing = false,
  });

  @override
  Widget build(BuildContext context) {
    final accent = accentOf(c);
    final isCurrent = c.current?.id == song.id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Glass(
        radius: 20,
        blur: false,
        // Every song row is liquid glass; the currently-playing row
        // is FROSTED glass so it stands apart from the liquid rows
        // around it (Maximoff, v1.1.2). No per-row backdrop blur —
        // translucent fill + streak + rim reads liquid over the
        // colour-block backdrop without list jank.
        style: isCurrent ? GlassStyle.frosted : GlassStyle.liquid,
        reflectionStrength: isCurrent ? 0.5 : 0.85,
        tint: isCurrent ? accent : null,
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Artwork(c, song, size: 52, radius: 15),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${song.artist} • ${song.album}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.78),
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
            if (isCurrent)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(Icons.graphic_eq_rounded, color: accent, size: 20),
              ),
            if (c.favorites.contains(song.id))
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.favorite_rounded,
                  color: c.scheme.tertiary,
                  size: 18,
                ),
              ),
            Text(
              fmtDur(song.duration),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 13,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.more_vert_rounded, color: Colors.white70),
              onPressed: () => showSongMenu(context, c, song),
            ),
          ],
        ),
      ),
    );
  }
}
