import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';

import 'controller.dart';
import 'glass.dart';
import 'lrc.dart';
import 'models.dart';
import 'more_screens.dart';
import 'widgets.dart';

class NowPlayingScreen extends StatelessWidget {
  final AppController c;
  final bool embedded;
  const NowPlayingScreen(this.c, {super.key, this.embedded = false});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final song = c.current;
        final accent = accentOf(c);
        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              GlowBackdrop(song: song, accent: accent),
              SafeArea(
                child: song == null
                    ? _empty(context)
                    : LayoutBuilder(
                        builder: (context, box) {
                          final wide = box.maxWidth > 760;
                          final content = wide
                              ? Row(
                                  children: [
                                    Expanded(child: _artSide(context, song)),
                                    Expanded(
                                      child: _controlsSide(context, song),
                                    ),
                                  ],
                                )
                              : Column(
                                  children: [
                                    _topBar(context),
                                    Expanded(child: _artSide(context, song)),
                                    _controlsSide(context, song),
                                  ],
                                );
                          return content;
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _empty(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Glass(
        radius: 32,
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.music_note_rounded, color: Colors.white, size: 54),
            const SizedBox(height: 14),
            const Text(
              'Nothing playing yet',
              style: TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Pick a song from your library — or try the built-in demo with letter-synced lyrics.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () => c.playQueue([demoSong], 0),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Play demo track'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _topBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          if (!embedded)
            Glass(
              lens: true,
              radius: 18,
              child: IconButton(
                icon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Colors.white,
                  size: 28,
                ),
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
          const Spacer(),
          Glass(
            lens: true,
            radius: 999,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              c.current?.isDemo == true ? 'DEMO TRACK' : 'NOW PLAYING',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.6,
              ),
            ),
          ),
          const Spacer(),
          Glass(
            lens: true,
            radius: 18,
            child: IconButton(
              icon: const Icon(Icons.queue_music_rounded, color: Colors.white),
              tooltip: 'Queue',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => QueueScreen(c)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _artSide(BuildContext context, Song song) {
    final accent = accentOf(c);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: GestureDetector(
              // Swipe artwork: next / previous (PlayerPro, Retro style)
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -220) c.next();
                if (v > 220) c.previous();
              },
              child: LayoutBuilder(
                builder: (context, box) {
                  final size = box.maxWidth.clamp(180.0, 430.0);
                  // Solid artwork-colour block offset behind the art
                  // (Namida artwork-driven theming): one saturated
                  // unique colour, no gradient, so the glass top bar
                  // and controls have real colour to bend over.
                  final blockHsl = HSLColor.fromColor(artworkAccentOf(c));
                  final blockColor = blockHsl
                      .withHue((blockHsl.hue + 42) % 360)
                      .withSaturation(0.74)
                      .withLightness(0.42)
                      .toColor();
                  final mirrorColor = blockHsl
                      .withHue((blockHsl.hue - 42) % 360)
                      .withSaturation(0.74)
                      .withLightness(0.42)
                      .toColor();
                  // Symmetrical artwork composition (v1.1.3): mirrored
                  // solid artwork-hue discs left/right behind a centred
                  // glass-framed artwork — balanced, not offset blocks.
                  return Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      Positioned(
                        left: -size * 0.16,
                        top: size * 0.08,
                        child: Container(
                          width: size * 0.52,
                          height: size * 0.52,
                          decoration: BoxDecoration(
                            color: blockColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Positioned(
                        right: -size * 0.16,
                        bottom: size * 0.08,
                        child: Container(
                          width: size * 0.52,
                          height: size * 0.52,
                          decoration: BoxDecoration(
                            color: mirrorColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 450),
                        switchInCurve: Curves.easeOutBack,
                        transitionBuilder: (child, anim) => ScaleTransition(
                          scale: Tween(begin: 0.92, end: 1.0).animate(anim),
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                        child: Artwork(
                          c,
                          song,
                          key: ValueKey(song.id),
                          size: size,
                          radius: 36,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 18),
          StreamBuilder<PlayerState>(
            stream: c.player.playerStateStream,
            builder: (context, snap) => SpectrumBars(
              playing: snap.data?.playing ?? false,
              accent: accent,
              height: 40,
            ),
          ),
        ],
      ),
    );
  }

  Widget _controlsSide(BuildContext context, Song song) {
    final accent = accentOf(c);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 27,
                        height: 1.1,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${song.artist} • ${song.album}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.75),
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(
                  c.favorites.contains(song.id)
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: c.favorites.contains(song.id)
                      ? c.scheme.tertiary
                      : Colors.white,
                  size: 29,
                ),
                onPressed: () => c.toggleFavorite(song),
              ),
            ],
          ),
          const SizedBox(height: 14),
          StreamBuilder<Duration>(
            stream: c.player.createPositionStream(
              minPeriod: const Duration(milliseconds: 120),
            ),
            builder: (context, snap) {
              final pos = snap.data ?? c.player.position;
              final dur = c.player.duration ?? song.duration;
              return WaveformSeekBar(
                position: pos,
                duration: dur,
                accent: artworkAccentOf(c),
                seedKey: '${song.id}:${song.durationMs}',
                onSeek: c.seekTo,
              );
            },
          ),
          const SizedBox(height: 8),
          Glass(
            lens: true,
            reflectionStrength: 1.2,
            radius: 32,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  icon: Icon(
                    Icons.shuffle_rounded,
                    color: c.shuffle ? accent : Colors.white70,
                  ),
                  tooltip: 'Shuffle',
                  onPressed: c.toggleShuffle,
                ),
                IconButton(
                  icon: const Icon(
                    Icons.skip_previous_rounded,
                    color: Colors.white,
                    size: 38,
                  ),
                  onPressed: c.previous,
                ),
                StreamBuilder<PlayerState>(
                  stream: c.player.playerStateStream,
                  builder: (context, snap) {
                    final playing = snap.data?.playing ?? false;
                    final loading =
                        snap.data?.processingState == ProcessingState.loading ||
                        snap.data?.processingState == ProcessingState.buffering;
                    return Container(
                      width: 74,
                      height: 74,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent,
                      ),
                      child: IconButton(
                        icon: loading
                            ? SizedBox(
                                width: 30,
                                height: 30,
                                child: CircularProgressIndicator(
                                  color: c.scheme.onPrimary,
                                  strokeWidth: 3,
                                ),
                              )
                            : Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: c.scheme.onPrimary,
                                size: 42,
                              ),
                        onPressed: c.togglePlay,
                      ),
                    );
                  },
                ),
                IconButton(
                  icon: const Icon(
                    Icons.skip_next_rounded,
                    color: Colors.white,
                    size: 38,
                  ),
                  onPressed: c.next,
                ),
                IconButton(
                  icon: Icon(
                    c.repeat == EchoRepeat.one
                        ? Icons.repeat_one_rounded
                        : Icons.repeat_rounded,
                    color: c.repeat == EchoRepeat.off ? Colors.white70 : accent,
                  ),
                  tooltip: 'Repeat: ${c.repeat.name}',
                  onPressed: c.cycleRepeat,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _optionTile(
                context,
                Icons.lyrics_rounded,
                'Lyrics',
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => LyricsScreen(c)),
                ),
              ),
              const SizedBox(width: 8),
              _optionTile(
                context,
                Icons.queue_music_rounded,
                'Queue',
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => QueueScreen(c)),
                ),
              ),
              const SizedBox(width: 8),
              _optionTile(
                context,
                Icons.equalizer_rounded,
                'Equalizer',
                () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => EqualizerScreen(c)),
                ),
              ),
              const SizedBox(width: 8),
              _optionTile(
                context,
                c.sleepEndsAt != null
                    ? Icons.bedtime_rounded
                    : Icons.bedtime_outlined,
                'Sleep',
                () => showSleepTimer(context, c),
              ),
              const SizedBox(width: 8),
              _optionTile(
                context,
                Icons.more_horiz_rounded,
                'More',
                () => _showMoreOptions(context, c, song),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Widget _optionTile(
  BuildContext context,
  IconData icon,
  String label,
  VoidCallback onTap,
) {
  return Expanded(
    child: Glass(
      lens: true,
      radius: 20,
      reflectionStrength: 1.1,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      onTap: onTap,
      // Full tile width (v1.1.5): a bare Column shrink-wraps to the
      // label width inside the Glass stack and hugs the left edge —
      // Maximoff's screenshot. SizedBox infinity + centred column +
      // scale-down label keeps icon+label symmetrical, Equalizer
      // included, with equal padding both sides.
      child: SizedBox(
        width: double.infinity,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 21),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Glass more-options sheet (v1.1.3): speed, add to playlist, song
/// details — replaces the removed Set A/B + bookmark controls.
void _showMoreOptions(BuildContext context, AppController c, Song song) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
      child: Glass(
        lens: true,
        radius: 28,
        reflectionStrength: 1.2,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.speed_rounded, color: Colors.white),
              title: const Text(
                'Speed & pitch',
                style: TextStyle(color: Colors.white),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                showSpeedPitch(context, c);
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.playlist_add_rounded,
                color: Colors.white,
              ),
              title: const Text(
                'Add to playlist',
                style: TextStyle(color: Colors.white),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _showAddToPlaylist(context, c, song);
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_rounded, color: Colors.white),
              title: const Text(
                'Song details',
                style: TextStyle(color: Colors.white),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _showSongDetails(context, song);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

void _showAddToPlaylist(BuildContext context, AppController c, Song song) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
      child: Glass(
        lens: true,
        radius: 28,
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (c.playlists.isEmpty)
              const ListTile(
                title: Text(
                  'No playlists yet — create one in Music.',
                  style: TextStyle(color: Colors.white),
                ),
              ),
            for (final playlist in c.playlists)
              ListTile(
                leading: const Icon(
                  Icons.queue_music_rounded,
                  color: Colors.white,
                ),
                title: Text(
                  playlist.name,
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () {
                  c.addToPlaylist(playlist, song);
                  Navigator.pop(sheetContext);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Added to ${playlist.name}.')),
                  );
                },
              ),
          ],
        ),
      ),
    ),
  );
}

void _showSongDetails(BuildContext context, Song song) {
  showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: const Color(0xFF14141D),
      title: Text(song.title, style: const TextStyle(color: Colors.white)),
      content: Text(
        'Artist: ${song.artist}\nAlbum: ${song.album}\n'
        'Duration: ${fmtDur(song.duration)}',
        style: const TextStyle(color: Colors.white70),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

void showSleepTimer(BuildContext context, AppController c) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.all(12),
      child: Glass(
        radius: 28,
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Sleep timer',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in [5, 10, 15, 30, 45, 60, 90])
                  ChoiceChip(
                    label: Text('$m min'),
                    selected: false,
                    onSelected: (_) {
                      c.setSleepTimer(Duration(minutes: m));
                      Navigator.pop(sheetContext);
                    },
                  ),
                ChoiceChip(
                  label: const Text('Off'),
                  selected: c.sleepEndsAt == null,
                  onSelected: (_) {
                    c.setSleepTimer(null);
                    Navigator.pop(sheetContext);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

void showSpeedPitch(BuildContext context, AppController c) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setLocal) => Padding(
        padding: const EdgeInsets.all(12),
        child: Glass(
          radius: 28,
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Speed & pitch',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Speed ${c.speed.toStringAsFixed(2)}x',
                style: const TextStyle(color: Colors.white),
              ),
              Slider(
                value: c.speed,
                min: 0.5,
                max: 2.0,
                divisions: 30,
                onChanged: (v) {
                  setLocal(() {});
                  c.setSpeedPitch(v, c.pitch);
                },
              ),
              Text(
                'Pitch ${c.pitch.toStringAsFixed(2)}x',
                style: const TextStyle(color: Colors.white),
              ),
              Slider(
                value: c.pitch,
                min: 0.5,
                max: 1.5,
                divisions: 20,
                onChanged: (v) {
                  setLocal(() {});
                  c.setSpeedPitch(c.speed, v);
                },
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    c.setSpeedPitch(1, 1);
                    setLocal(() {});
                  },
                  child: const Text('Reset to 1.00x'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Full-screen letter-synced karaoke lyrics.
/// Everything is driven by the player's own position stream (16ms), so
/// lyrics can never drift from the song — seeks, pauses and track changes
/// are reflected instantly. Tap any letter/word to seek there immediately.
class LyricsScreen extends StatefulWidget {
  final AppController c;
  const LyricsScreen(this.c, {super.key});

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _keys = {};
  int _lastLine = -999;
  bool _userScrolling = false;

  AppController get c => widget.c;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _centerLine(int index) {
    if (_userScrolling || index < 0) return;
    final ctx = _keys[index]?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.42,
      duration: const Duration(milliseconds: 550),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _pickLrc() async {
    try {
      const channel = MethodChannel('com.shawon.echoglass/media');
      final text = await channel.invokeMethod<String>('pickLrc');
      if (text != null && text.trim().isNotEmpty) {
        c.setPickedLyrics(text);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open that lyrics file.')),
        );
      }
    }
  }

  void _showLyricsTools(BuildContext context) {
    final song = c.current;
    if (song == null) return;
    final editor = TextEditingController(text: c.rawLyricsText ?? '');
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setLocal) => Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            12,
            12,
            12 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Glass(
            radius: 28,
            padding: const EdgeInsets.all(18),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Lyrics timing',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Offset for this song: ${(c.lyricsOffsetMs(song) / 1000).toStringAsFixed(1)}s. Positive makes lyrics appear earlier.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.74),
                    ),
                  ),
                  Slider(
                    value: c.lyricsOffsetMs(song).toDouble(),
                    min: -5000,
                    max: 5000,
                    divisions: 100,
                    label:
                        '${(c.lyricsOffsetMs(song) / 1000).toStringAsFixed(1)}s',
                    onChanged: (v) {
                      c.setLyricsOffset(v.round());
                      setLocal(() {});
                    },
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          c.setLyricsOffset(0);
                          setLocal(() {});
                        },
                        child: const Text('Reset offset'),
                      ),
                      const Spacer(),
                      if (c.editedLyrics.containsKey(song.id))
                        TextButton(
                          onPressed: () {
                            c.clearEditedLyrics();
                            Navigator.pop(sheetContext);
                          },
                          child: const Text('Discard edits'),
                        ),
                    ],
                  ),
                  const Divider(color: Colors.white24),
                  const Text(
                    'Edit LRC lines',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Saved inside EchoGlass for this song only — your original file is never changed.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.74),
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: editor,
                    maxLines: 10,
                    minLines: 5,
                    style: const TextStyle(
                      color: Colors.white,
                      fontFamily: 'monospace',
                    ),
                    decoration: InputDecoration(
                      hintText: '[00:12.50]Lyric line here',
                      hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.4),
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: () {
                        c.saveEditedLyrics(editor.text);
                        Navigator.pop(sheetContext);
                      },
                      icon: const Icon(Icons.save_rounded),
                      label: const Text('Save lyrics'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final song = c.current;
        final accent = accentOf(c);
        final lyrics = c.lyrics;
        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              GlowBackdrop(song: song, accent: accent),
              SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: Row(
                        children: [
                          Glass(
                            radius: 18,
                            child: IconButton(
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                color: Colors.white,
                                size: 28,
                              ),
                              onPressed: () => Navigator.maybePop(context),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  song?.title ?? 'Lyrics',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  lyrics == null
                                      ? (song?.artist ?? '')
                                      : '${song?.artist ?? ''} • ${lyrics.source}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.7),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Glass(
                            radius: 18,
                            child: IconButton(
                              icon: const Icon(
                                Icons.tune_rounded,
                                color: Colors.white,
                              ),
                              tooltip: 'Lyrics timing & editor',
                              onPressed: () => _showLyricsTools(context),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Glass(
                            radius: 18,
                            child: IconButton(
                              icon: const Icon(
                                Icons.folder_open_rounded,
                                color: Colors.white,
                              ),
                              tooltip: 'Open .lrc file',
                              onPressed: _pickLrc,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: _body(context, song, lyrics, accent)),
                    _miniControls(context, song, accent),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context, Song? song, Lyrics? lyrics, Color accent) {
    if (song == null) {
      return const Center(
        child: Text(
          'Play a song first',
          style: TextStyle(color: Colors.white, fontSize: 18),
        ),
      );
    }
    if (c.lyricsLoading) {
      return Center(child: CircularProgressIndicator(color: accent));
    }
    if (lyrics == null || lyrics.lines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(26),
          child: Glass(
            radius: 32,
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lyrics_rounded, color: accent, size: 56),
                const SizedBox(height: 14),
                const Text(
                  'No lyrics found for this song',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'EchoGlass looks for a .lrc file with the same name as the song, and for lyrics embedded in the file tags. You can also pick an .lrc file yourself.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.78)),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _pickLrc,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: const Text('Pick .lrc file'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () => c.playQueue([demoSong], 0),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Try the demo track'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (!lyrics.synced) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 40),
        children: [
          for (final line in lyrics.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Text(
                line.text,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.92),
                  fontSize: 23,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      );
    }
    return StreamBuilder<Duration>(
      stream: c.player.createPositionStream(
        minPeriod: const Duration(milliseconds: 50),
      ),
      builder: (context, snap) {
        final pos =
            (snap.data ?? c.player.position) +
            Duration(milliseconds: c.lyricsOffsetMs(song));
        final current = lyrics.lineIndexAt(pos);
        if (current != _lastLine) {
          _lastLine = current;
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _centerLine(current),
          );
        }
        return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollStartNotification && n.dragDetails != null) {
              _userScrolling = true;
            }
            if (n is ScrollEndNotification) {
              Future<void>.delayed(const Duration(seconds: 3), () {
                _userScrolling = false;
                _centerLine(_lastLine);
              });
            }
            return false;
          },
          child: ListView.builder(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(
              28,
              MediaQuery.sizeOf(context).height * 0.30,
              28,
              MediaQuery.sizeOf(context).height * 0.34,
            ),
            itemCount: lyrics.lines.length,
            itemBuilder: (context, i) {
              final key = _keys.putIfAbsent(i, () => GlobalKey());
              return _LyricLineView(
                key: key,
                line: lyrics.lines[i],
                position: pos,
                distance: (i - current).abs(),
                isCurrent: i == current,
                accent: accent,
                onSeek: c.seekTo,
              );
            },
          ),
        );
      },
    );
  }

  Widget _miniControls(BuildContext context, Song? song, Color accent) {
    if (song == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      child: Glass(
        radius: 28,
        reflectionStrength: 1.5,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StreamBuilder<Duration>(
              stream: c.player.createPositionStream(
                minPeriod: const Duration(milliseconds: 120),
              ),
              builder: (context, snap) => WaveformSeekBar(
                position: snap.data ?? c.player.position,
                duration: c.player.duration ?? song.duration,
                accent: artworkAccentOf(c),
                seedKey: '${song.id}:${song.durationMs}',
                height: 38,
                onSeek: c.seekTo,
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(
                    Icons.skip_previous_rounded,
                    color: Colors.white,
                    size: 34,
                  ),
                  onPressed: c.previous,
                ),
                StreamBuilder<PlayerState>(
                  stream: c.player.playerStateStream,
                  builder: (context, snap) => IconButton(
                    icon: Icon(
                      (snap.data?.playing ?? false)
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: accent,
                      size: 54,
                    ),
                    onPressed: c.togglePlay,
                  ),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.skip_next_rounded,
                    color: Colors.white,
                    size: 34,
                  ),
                  onPressed: c.next,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LyricLineView extends StatelessWidget {
  final LyricLine line;
  final Duration position;
  final int distance;
  final bool isCurrent;
  final Color accent;
  final ValueChanged<Duration> onSeek;

  const _LyricLineView({
    super.key,
    required this.line,
    required this.position,
    required this.distance,
    required this.isCurrent,
    required this.accent,
    required this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final scale = isCurrent ? 1.0 : (distance == 1 ? 0.82 : 0.72);
    final opacity = isCurrent ? 1.0 : (distance == 1 ? 0.66 : 0.50);
    Widget content = Wrap(
      spacing: 9,
      runSpacing: 2,
      children: [
        for (final word in line.words)
          _WordView(
            word: word,
            position: position,
            active: isCurrent,
            accent: accent,
            onSeek: onSeek,
          ),
      ],
    );
    // Distant lines recede via opacity + scale (blur falloff removed:
    // ImageFiltered rendered as an opaque grey panel on some renderers).
    return GestureDetector(
      onTap: () => onSeek(line.start),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
        opacity: opacity,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 460),
          curve: Curves.easeOutBack,
          scale: scale,
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 13),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// One word, letter by letter: each letter fills with popped gradient color
/// exactly when its slice of time arrives. Tap a letter = instant seek there.
class _WordView extends StatelessWidget {
  final LyricWord word;
  final Duration position;
  final bool active;
  final Color accent;
  final ValueChanged<Duration> onSeek;

  const _WordView({
    required this.word,
    required this.position,
    required this.active,
    required this.accent,
    required this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    const fontSize = 34.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < word.text.length; i++)
          GestureDetector(
            onTap: () => onSeek(word.letterStart(i)),
            child: _letter(i, fontSize),
          ),
      ],
    );
  }

  Widget _letter(int i, double fontSize) {
    final start = word.letterStart(i);
    final end = word.letterEnd(i);
    double p;
    if (position <= start) {
      p = 0;
    } else if (position >= end) {
      p = 1;
    } else {
      p =
          (position - start).inMicroseconds /
          ((end - start).inMicroseconds < 1 ? 1 : (end - start).inMicroseconds);
    }
    final sung = position >= end;
    final singing = p > 0 && p < 1;
    final base = TextStyle(
      fontSize: fontSize,
      height: 1.12,
      fontWeight: FontWeight.w900,
      letterSpacing: 0.2,
    );
    if (!active) {
      // Past/upcoming lines: clean white; line opacity handles recession.
      return Text(
        word.text[i],
        style: base.copyWith(color: Colors.white.withValues(alpha: 0.95)),
      );
    }
    if (!sung && !singing) {
      // Not yet sung in the active line: readable dim white.
      return Text(
        word.text[i],
        style: base.copyWith(color: Colors.white.withValues(alpha: 0.55)),
      );
    }
    // Solid sung letter (no gradient sweep).
    return Transform.scale(
      scale: singing ? 1.14 : 1.0,
      child: Text(
        word.text[i],
        style: base.copyWith(
          color: Colors.white,
          shadows: singing || sung
              ? [Shadow(color: accent.withValues(alpha: 0.85), blurRadius: 16)]
              : null,
        ),
      ),
    );
  }
}
