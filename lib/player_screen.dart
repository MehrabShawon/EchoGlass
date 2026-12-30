import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import 'app.dart';
import 'glass.dart';
import 'models.dart';
import 'player.dart';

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
                          child: ColourBackdrop(seed: state.player.seed),
                        ),
                        SafeArea(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        color: Colors.white,
                                        size: 32,
                                      ),
                                      onPressed: () => Navigator.pop(context),
                                    ),
                                    const Spacer(),
                                    Text(
                                      song.album,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const Spacer(),
                                    IconButton(
                                      icon: Icon(
                                        state.player.favorites.contains(song.id)
                                            ? Icons.favorite_rounded
                                            : Icons.favorite_border_rounded,
                                        color: Colors.white,
                                      ),
                                      onPressed: () {
                                        state.player.toggleFavorite(song.id);
                                        state.saveFavorites();
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                if (!showLyrics)
                                  Expanded(
                                    child: Center(
                                      child: AspectRatio(
                                        aspectRatio: 1,
                                        child: Artwork(
                                          song: song,
                                          size: 340,
                                          radius: 32,
                                        ),
                                      ),
                                    ),
                                  )
                                else
                                  Expanded(child: _lyricsView(song)),
                                const SizedBox(height: 18),
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 26,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  '${song.artist} • ${song.album}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white60),
                                ),
                                const SizedBox(height: 14),
                                _seekBar(song),
                                const SizedBox(height: 8),
                                GlassSurface(
                                  radius: 40,
                                  style: state.glass,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceEvenly,
                                      children: [
                                        IconButton(
                                          icon: Icon(
                                            Icons.shuffle_rounded,
                                            color: state.player.shuffle
                                                ? scheme.primary
                                                : Colors.white70,
                                          ),
                                          onPressed: () =>
                                              state.player.setShuffle(
                                                !state.player.shuffle,
                                              ),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.skip_previous_rounded,
                                            color: Colors.white,
                                            size: 36,
                                          ),
                                          onPressed: state.player.previous,
                                        ),
                                        StreamBuilder<bool>(
                                          stream: state.player.playing,
                                          builder: (_, snap) => Container(
                                            decoration: BoxDecoration(
                                              color: scheme.primary,
                                              shape: BoxShape.circle,
                                            ),
                                            child: IconButton(
                                              icon: Icon(
                                                (snap.data ?? false)
                                                    ? Icons.pause_rounded
                                                    : Icons.play_arrow_rounded,
                                                color: Colors.white,
                                                size: 38,
                                              ),
                                              onPressed: state.player.toggle,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(
                                            Icons.skip_next_rounded,
                                            color: Colors.white,
                                            size: 36,
                                          ),
                                          onPressed: state.player.next,
                                        ),
                                        IconButton(
                                          icon: Icon(
                                            state.player.loop == LoopMode.one
                                                ? Icons.repeat_one_rounded
                                                : Icons.repeat_rounded,
                                            color:
                                                state.player.loop ==
                                                    LoopMode.off
                                                ? Colors.white70
                                                : scheme.primary,
                                          ),
                                          onPressed: state.player.cycleLoop,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceEvenly,
                                  children: [
                                    _tile(
                                      icon: Icons.lyrics_rounded,
                                      label: 'Lyrics',
                                      active: showLyrics,
                                      onTap: () => setState(
                                        () => showLyrics = !showLyrics,
                                      ),
                                    ),
                                    _tile(
                                      icon: Icons.queue_music_rounded,
                                      label: 'Queue',
                                      onTap: () => _queueSheet(context),
                                    ),
                                    _tile(
                                      icon: Icons.speed_rounded,
                                      label: '${state.player.speed}x',
                                      onTap: () => _speedSheet(context),
                                    ),
                                  ],
                                ),
                              ],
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

  Widget _tile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SolidCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      onTap: onTap,
      child: Column(
        children: [
          Icon(icon, color: active ? scheme.primary : Colors.white),
          const SizedBox(height: 4),
          Text(
            label,
            style: TextStyle(
              color: active ? scheme.primary : Colors.white70,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  Widget _seekBar(Song song) {
    return StreamBuilder<Duration>(
      stream: state.player.position,
      builder: (_, snap) {
        final pos = snap.data ?? Duration.zero;
        final total = song.duration.inMilliseconds == 0
            ? const Duration(seconds: 1)
            : song.duration;
        return Column(
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              ),
              child: Slider(
                value: pos.inMilliseconds
                    .clamp(0, total.inMilliseconds)
                    .toDouble(),
                max: total.inMilliseconds.toDouble(),
                onChanged: (v) =>
                    state.player.player.seek(Duration(milliseconds: v.round())),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  fmtDuration(pos),
                  style: const TextStyle(color: Colors.white60),
                ),
                Text(
                  fmtDuration(total),
                  style: const TextStyle(color: Colors.white60),
                ),
              ],
            ),
          ],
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
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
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
