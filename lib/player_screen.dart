import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import 'app.dart';
import 'glass.dart';
import 'models.dart';
import 'player.dart';
import 'screens.dart' show DiscStage;

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.state});
  final AppState state;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  bool showLyrics = false;
  List<LyricLine>? lyrics;
  String? lyricsFor;

  AppState get state => widget.state;

  Future<void> _loadLyrics(Song song) async {
    if (lyricsFor == song.id) return;
    lyricsFor = song.id;
    final raw = await fetchLyrics(song);
    if (!mounted) return;
    setState(() => lyrics = raw == null ? [] : parseLyrics(raw));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state.player,
      builder: (context, _) {
        final song = state.player.current;
        if (song == null) {
          return const Scaffold(
            backgroundColor: Color(0xFF0B0D14),
            body: Center(
              child: Text(
                'Nothing playing',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          );
        }
        if (showLyrics) _loadLyrics(song);
        final scheme = Theme.of(context).colorScheme;
        final width = MediaQuery.sizeOf(context).width;
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: GlassBackdrop(
            child: Stack(
              children: [
                Positioned.fill(
                  child: GlassCaptureArea(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: OrbitalBackdrop(
                            seed: state.player.seed,
                            word: song.artist,
                          ),
                        ),
                        SafeArea(
                          child: GestureDetector(
                            onVerticalDragEnd: (d) {
                              if ((d.primaryVelocity ?? 0) > 300) {
                                Navigator.pop(context);
                              }
                            },
                            onHorizontalDragEnd: (d) {
                              final v = d.primaryVelocity ?? 0;
                              if (v < -300) state.player.next();
                              if (v > 300) state.player.previous();
                            },
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                              child: Column(
                                children: [
                                  Row(
                                    children: [
                                      GlassOrb(
                                        state: state,
                                        icon:
                                            Icons.keyboard_arrow_down_rounded,
                                        size: 52,
                                        iconSize: 30,
                                        onTap: () => Navigator.pop(context),
                                      ),
                                      Expanded(
                                        child: Center(
                                          child: Kicker(
                                            'Playing from ${song.album}',
                                          ),
                                        ),
                                      ),
                                      GlassOrb(
                                        state: state,
                                        icon:
                                            state.player.favorites.contains(
                                              song.id,
                                            )
                                            ? Icons.favorite_rounded
                                            : Icons.favorite_border_rounded,
                                        size: 52,
                                        active: state.player.favorites
                                            .contains(song.id),
                                        onTap: () {
                                          state.player.toggleFavorite(song.id);
                                          state.saveFavorites();
                                        },
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  if (!showLyrics)
                                    Expanded(
                                      child: Center(
                                        child: DiscStage(
                                          state: state,
                                          song: song,
                                          size: width - 70,
                                        ),
                                      ),
                                    )
                                  else
                                    Expanded(
                                      child: GlassPanel(
                                        state: state,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 18,
                                          vertical: 10,
                                        ),
                                        child: _lyricsView(song),
                                      ),
                                    ),
                                  const SizedBox(height: 14),
                                  // Glass title panel.
                                  GlassPanel(
                                    state: state,
                                    radius: 34,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 22,
                                      vertical: 14,
                                    ),
                                    child: Column(
                                      children: [
                                        Text(
                                          song.title,
                                          maxLines: 2,
                                          textAlign: TextAlign.center,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 26,
                                            height: 1.1,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: -0.6,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          song.artist,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: scheme.primary,
                                            fontSize: 16,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  _waveSeek(song),
                                  const SizedBox(height: 16),
                                  // Transport: separate glass orbs.
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceEvenly,
                                    children: [
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.shuffle_rounded,
                                        size: 54,
                                        active: state.player.shuffle,
                                        onTap: () => state.player.setShuffle(
                                          !state.player.shuffle,
                                        ),
                                      ),
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.skip_previous_rounded,
                                        size: 64,
                                        iconSize: 34,
                                        onTap: state.player.previous,
                                      ),
                                      StreamBuilder<bool>(
                                        stream: state.player.playing,
                                        builder: (_, snap) => GlassOrb(
                                          state: state,
                                          icon: (snap.data ?? false)
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          size: 80,
                                          iconSize: 42,
                                          onTap: state.player.toggle,
                                        ),
                                      ),
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.skip_next_rounded,
                                        size: 64,
                                        iconSize: 34,
                                        onTap: state.player.next,
                                      ),
                                      GlassOrb(
                                        state: state,
                                        icon:
                                            state.player.loop == LoopMode.one
                                            ? Icons.repeat_one_rounded
                                            : Icons.repeat_rounded,
                                        size: 54,
                                        active:
                                            state.player.loop != LoopMode.off,
                                        onTap: state.player.cycleLoop,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  Wrap(
                                    alignment: WrapAlignment.center,
                                    spacing: 10,
                                    runSpacing: 10,
                                    children: [
                                      GlassChip(
                                        state: state,
                                        label: 'Lyrics',
                                        icon: Icons.lyrics_rounded,
                                        active: showLyrics,
                                        onTap: () => setState(
                                          () => showLyrics = !showLyrics,
                                        ),
                                      ),
                                      GlassChip(
                                        state: state,
                                        label: 'Queue',
                                        icon: Icons.layers_rounded,
                                        onTap: () => _queueSheet(context),
                                      ),
                                      GlassChip(
                                        state: state,
                                        label: '${state.player.speed}x',
                                        icon: Icons.speed_rounded,
                                        onTap: () => _speedSheet(context),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Waveform seek inside a glass capsule: deterministic bars per
  /// track, tap/drag to seek.
  Widget _waveSeek(Song song) {
    return StreamBuilder<Duration>(
      stream: state.player.position,
      builder: (_, snap) {
        final pos = snap.data ?? Duration.zero;
        final total = song.duration.inMilliseconds == 0
            ? const Duration(seconds: 1)
            : song.duration;
        final frac = (pos.inMilliseconds / total.inMilliseconds).clamp(
          0.0,
          1.0,
        );
        final scheme = Theme.of(context).colorScheme;
        void seekAt(double dx, double width) {
          final f = (dx / width).clamp(0.0, 1.0);
          state.player.player.seek(
            Duration(milliseconds: (f * total.inMilliseconds).round()),
          );
        }

        return GlassSurface(
          radius: 36,
          style: state.glass,
          shadow: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
            child: Column(
              children: [
                LayoutBuilder(
                  builder: (context, c) => GestureDetector(
                    onTapDown: (d) => seekAt(d.localPosition.dx, c.maxWidth),
                    onHorizontalDragUpdate: (d) =>
                        seekAt(d.localPosition.dx, c.maxWidth),
                    child: SizedBox(
                      height: 42,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          for (var i = 0; i < 44; i++) ...[
                            Expanded(
                              child: Container(
                                height:
                                    8 +
                                    30 *
                                        ((song.id.hashCode + i * 37) % 100) /
                                        100,
                                decoration: BoxDecoration(
                                  color: i / 44 <= frac
                                      ? scheme.primary
                                      : Colors.white.withValues(alpha: 0.30),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                            if (i < 43) const SizedBox(width: 3),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      fmtDuration(pos),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      fmtDuration(total),
                      style: const TextStyle(color: Colors.white60),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _lyricsView(Song song) {
    final lines = lyrics;
    if (lines == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (lines.isEmpty) {
      return const Center(
        child: Text(
          'No lyrics found.\nPut a .lrc file next to the song.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white60),
        ),
      );
    }
    return StreamBuilder<Duration>(
      stream: state.player.position,
      builder: (_, snap) {
        final pos = snap.data ?? Duration.zero;
        var active = 0;
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].time <= pos) active = i;
        }
        return ListView.builder(
          itemCount: lines.length,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              lines[i].text.isEmpty ? '♪' : lines[i].text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: i == active
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.45),
                fontSize: i == active ? 22 : 18,
                fontWeight: i == active ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
        );
      },
    );
  }

  void _queueSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF14161D),
      shape: const ContinuousRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(72)),
      ),
      builder: (_) => SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: state.player.queueSongs.length,
          itemBuilder: (_, i) {
            final s = state.player.queueSongs[i];
            final isCurrent = s.id == state.player.current?.id;
            return ListTile(
              leading: Artwork(song: s, size: 44),
              title: Text(
                s.title,
                style: TextStyle(
                  color: isCurrent
                      ? Theme.of(context).colorScheme.primary
                      : Colors.white,
                ),
              ),
              subtitle: Text(
                s.artist,
                style: const TextStyle(color: Colors.white60),
              ),
              onTap: () {
                state.player.player.seek(Duration.zero, index: i);
                Navigator.pop(context);
              },
            );
          },
        ),
      ),
    );
  }

  void _speedSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF14161D),
      shape: const ContinuousRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(72)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Wrap(
            spacing: 10,
            children: [
              for (final v in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                ChoiceChip(
                  label: Text('${v}x'),
                  selected: state.player.speed == v,
                  onSelected: (_) {
                    state.player.setSpeed(v);
                    Navigator.pop(context);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
