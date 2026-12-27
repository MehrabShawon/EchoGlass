import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'glass.dart';
import 'models.dart';

/// Primary accent from the active Material 3 scheme (wallpaper / palette /
/// artwork seed). All surfaces should take colors from the scheme, never
/// from a hardcoded palette.
Color accentOf(AppController c) => c.scheme.primary;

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
        final bg = HSLColor.fromColor(scheme.primary)
            .withSaturation(0.42)
            .withLightness(0.09)
            .toColor();
        final fg = scheme.primary;
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            color: bg,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 1,
            ),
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
                Icon(Icons.music_note_rounded, color: fg, size: size * 0.34),
              // Glass rim: specular top edge + faint bottom refraction,
              // no fill wash over the artwork.
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.28),
                      width: 1,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: radius,
                right: radius,
                height: 1.2,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.white.withValues(alpha: 0),
                        Colors.white.withValues(alpha: 0.55),
                        Colors.white.withValues(alpha: 0),
                      ],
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

/// Ambient backdrop, Eclipse-2 composition: calm vertical gradient,
/// near-black at the top deepening into a scheme-tinted glow at the
/// bottom, with a few distinct soft color shapes so floating glass has
/// something to refract. Cards sit mostly solid on it; glass is reserved
/// for floating elements (mini-player pill, search, header, sheets).
class GlowBackdrop extends StatelessWidget {
  final Song? song;
  final Color accent;
  const GlowBackdrop({super.key, this.song, required this.accent});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Rich seed colour field: glass over plain black reads as grey shapes,
    // so the backdrop itself carries deep saturated colour — visible in
    // the gaps between cards and refracting through floating glass.
    // Cards stay neutral semi-solid on top, keeping the UI calm.
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  _tone(scheme.primary, 0.055, 0.55),
                  _tone(scheme.tertiary, 0.085, 0.60),
                  _tone(scheme.primary, 0.14, 0.65),
                  _tone(scheme.secondary, 0.19, 0.70),
                ],
                stops: const [0.0, 0.38, 0.72, 1.0],
              ),
            ),
          ),
          // Large soft saturated orbs: primary / tertiary / secondary,
          // placed behind header+search, mid-list and the pill so every
          // floating lens has colour to bend.
          Positioned(
            top: -110,
            right: -80,
            child: _orb(_vivid(scheme.primary), 340, 0.50),
          ),
          Positioned(
            top: 240,
            left: -140,
            child: _orb(_vivid(scheme.tertiary), 380, 0.42),
          ),
          Positioned(
            top: 520,
            right: -150,
            child: _orb(_vivid(scheme.secondary), 400, 0.44),
          ),
          Positioned(
            bottom: -90,
            left: -60,
            child: _orb(_vivid(scheme.primary), 360, 0.52),
          ),
          Positioned(
            bottom: 40,
            right: -70,
            child: _orb(_vivid(scheme.tertiary), 300, 0.40),
          ),
          // Gentle top/bottom darkening keeps white text readable.
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x59000000),
                  Color(0x00000000),
                  Color(0x00000000),
                  Color(0x40000000),
                ],
                stops: [0.0, 0.25, 0.8, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _tone(Color c, double lightness, double saturation) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withSaturation(saturation)
        .withLightness(lightness)
        .toColor();
  }

  Color _vivid(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withSaturation(0.85).withLightness(0.46).toColor();
  }

  Widget _orb(Color color, double size, double alpha) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: alpha),
            color.withValues(alpha: alpha * 0.45),
            color.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.55, 1.0],
        ),
      ),
    );
  }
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
        tint: isCurrent ? accent : Colors.white,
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
