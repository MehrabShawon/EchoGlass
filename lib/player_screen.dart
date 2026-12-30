import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import 'app.dart';
import 'glass.dart';
import 'lrc.dart';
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
  Lyrics? lyrics;
  String? rawLyricsText;
  String? lyricsFor;
  bool lyricsLoading = false;
  final ScrollController _lyricsScroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastLine = -999;
  bool _userScrolling = false;

  AppState get state => widget.state;

  @override
  void dispose() {
    _lyricsScroll.dispose();
    super.dispose();
  }

  /// EchoGlass load order: user-edited > sidecar .lrc > embedded USLT.
  Future<void> _loadLyrics(Song song, {bool force = false}) async {
    if (!force && lyricsFor == song.id) return;
    lyricsFor = song.id;
    _lastLine = -999;
    _lineKeys.clear();
    lyrics = null;
    rawLyricsText = null;
    lyricsLoading = true;
    // _loadLyrics is triggered from build; defer the rebuild.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    Lyrics? found;
    String? raw;
    final edited = state.editedLyrics[song.id];
    if (edited != null && edited.trim().isNotEmpty) {
      raw = edited;
      found = parseLrc(
        edited,
        trackDuration: song.duration,
        source: 'Edited in Orbital',
      );
    } else {
      final sidecar = await fetchSidecarLyrics(song);
      if (sidecar != null && sidecar.trim().isNotEmpty) {
        raw = sidecar;
        found = parseLrc(
          sidecar,
          trackDuration: song.duration,
          source: 'Sidecar .lrc file',
        );
      } else {
        final embedded = await fetchEmbeddedLyrics(song);
        if (embedded != null && embedded.trim().isNotEmpty) {
          raw = embedded;
          found = parseLrc(
            embedded,
            trackDuration: song.duration,
            source: 'Embedded lyrics tag',
          );
        }
      }
    }
    if (!mounted || lyricsFor != song.id) return;
    setState(() {
      lyrics = found;
      rawLyricsText = raw;
      lyricsLoading = false;
    });
  }

  Future<void> _pickLrc(Song song) async {
    final text = await pickLyricsFile();
    if (!mounted) return;
    if (text != null && text.trim().isNotEmpty) {
      // Picked lyrics persist as this song's edited lyrics.
      state.saveEditedLyrics(song, text);
      setState(() {
        rawLyricsText = text;
        lyrics = parseLrc(
          text,
          trackDuration: song.duration,
          source: 'Picked .lrc file',
        );
        lyricsLoading = false;
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open that lyrics file.')),
      );
    }
  }

  void _centerLine(int index) {
    if (_userScrolling || index < 0) return;
    final ctx = _lineKeys[index]?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.42,
      duration: const Duration(milliseconds: 550),
      curve: Curves.easeOutCubic,
    );
  }

  void _seekLyric(Song song, Duration t) {
    final target = t - Duration(milliseconds: state.lyricsOffsetMs(song));
    state.player.player.seek(target.isNegative ? Duration.zero : target);
  }

  void _showLyricsTools(Song song) {
    final editor = TextEditingController(text: rawLyricsText ?? '');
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
          child: GlassPanel(
            state: state,
            radius: 36,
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
                    'Offset for this song: ${(state.lyricsOffsetMs(song) / 1000).toStringAsFixed(1)}s. Positive makes lyrics appear earlier.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.74),
                    ),
                  ),
                  Slider(
                    value: state.lyricsOffsetMs(song).toDouble(),
                    min: -10000,
                    max: 10000,
                    divisions: 200,
                    label:
                        '${(state.lyricsOffsetMs(song) / 1000).toStringAsFixed(1)}s',
                    onChanged: (v) {
                      state.setLyricsOffset(song, v.round());
                      setLocal(() {});
                    },
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          state.setLyricsOffset(song, 0);
                          setLocal(() {});
                        },
                        child: const Text('Reset offset'),
                      ),
                      const Spacer(),
                      if (state.editedLyrics.containsKey(song.id))
                        TextButton(
                          onPressed: () {
                            state.clearEditedLyrics(song);
                            Navigator.pop(sheetContext);
                            _loadLyrics(song, force: true);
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
                    'Saved inside Orbital for this song only — your original file is never changed.',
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
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: () {
                        state.saveEditedLyrics(song, editor.text);
                        setState(() {
                          rawLyricsText = editor.text;
                          lyrics = parseLrc(
                            editor.text,
                            trackDuration: song.duration,
                            source: 'Edited in Orbital',
                          );
                        });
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
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.keyboard_arrow_down_rounded,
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
                                        active: state.player.favorites.contains(
                                          song.id,
                                        ),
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
                                          size: (width - 90).clamp(
                                            240.0,
                                            330.0,
                                          ),
                                        ),
                                      ),
                                    )
                                  else
                                    Expanded(
                                      child: GlassPanel(
                                        state: state,
                                        radius: 40,
                                        padding: const EdgeInsets.fromLTRB(
                                          18,
                                          10,
                                          18,
                                          10,
                                        ),
                                        child: Column(
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    lyrics?.source ?? 'Lyrics',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      color: Colors.white
                                                          .withValues(
                                                            alpha: 0.65,
                                                          ),
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                                GlassOrb(
                                                  state: state,
                                                  icon: Icons.tune_rounded,
                                                  size: 40,
                                                  iconSize: 20,
                                                  tooltip:
                                                      'Lyrics timing & editor',
                                                  onTap: () =>
                                                      _showLyricsTools(song),
                                                ),
                                                const SizedBox(width: 8),
                                                GlassOrb(
                                                  state: state,
                                                  icon:
                                                      Icons.folder_open_rounded,
                                                  size: 40,
                                                  iconSize: 20,
                                                  tooltip: 'Open .lrc file',
                                                  onTap: () => _pickLrc(song),
                                                ),
                                              ],
                                            ),
                                            Expanded(child: _lyricsView(song)),
                                          ],
                                        ),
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
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.shuffle_rounded,
                                        size: 52,
                                        active: state.player.shuffle,
                                        onTap: () => state.player.setShuffle(
                                          !state.player.shuffle,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.skip_previous_rounded,
                                        size: 62,
                                        iconSize: 34,
                                        onTap: state.player.previous,
                                      ),
                                      const SizedBox(width: 12),
                                      StreamBuilder<bool>(
                                        stream: state.player.playing,
                                        builder: (_, snap) => GlassOrb(
                                          state: state,
                                          icon: (snap.data ?? false)
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          size: 84,
                                          iconSize: 42,
                                          onTap: state.player.toggle,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.skip_next_rounded,
                                        size: 62,
                                        iconSize: 34,
                                        onTap: state.player.next,
                                      ),
                                      const SizedBox(width: 12),
                                      GlassOrb(
                                        state: state,
                                        icon: state.player.loop == LoopMode.one
                                            ? Icons.repeat_one_rounded
                                            : Icons.repeat_rounded,
                                        size: 52,
                                        active:
                                            state.player.loop != LoopMode.off,
                                        onTap: state.player.cycleLoop,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: GlassChip(
                                          expand: true,
                                          state: state,
                                          label: 'Lyrics',
                                          icon: Icons.lyrics_rounded,
                                          active: showLyrics,
                                          onTap: () => setState(
                                            () => showLyrics = !showLyrics,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: GlassChip(
                                          expand: true,
                                          state: state,
                                          label: 'Queue',
                                          icon: Icons.layers_rounded,
                                          onTap: () => _queueSheet(context),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: GlassChip(
                                          expand: true,
                                          state: state,
                                          label:
                                              state.player.sleepEndsAt == null
                                              ? 'Sleep'
                                              : 'Sleep ${state.player.sleepEndsAt!.hour.toString().padLeft(2, '0')}:${state.player.sleepEndsAt!.minute.toString().padLeft(2, '0')}',
                                          icon: Icons.bedtime_rounded,
                                          active:
                                              state.player.sleepEndsAt != null,
                                          onTap: () => _sleepSheet(context),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: GlassChip(
                                          expand: true,
                                          state: state,
                                          label: '${state.player.speed}x',
                                          icon: Icons.speed_rounded,
                                          onTap: () => _speedSheet(context),
                                        ),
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

  /// Letter-synced karaoke inside the glass panel, ported from
  /// EchoGlass: driven by the player's position stream (50ms), active
  /// line auto-centres (pauses while the user scrolls, resumes after
  /// 3s), tap any letter/word/line to seek there.
  Widget _lyricsView(Song song) {
    if (lyricsLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final lrc = lyrics;
    if (lrc == null || lrc.lines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.lyrics_rounded,
                color: Theme.of(context).colorScheme.primary,
                size: 48,
              ),
              const SizedBox(height: 12),
              const Text(
                'No lyrics found for this song',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Orbital looks for a .lrc file with the same name as the song, and for lyrics embedded in the file tags. You can also pick an .lrc file yourself.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
              ),
              const SizedBox(height: 16),
              GlassChip(
                state: state,
                label: 'Pick .lrc file',
                icon: Icons.folder_open_rounded,
                onTap: () => _pickLrc(song),
              ),
            ],
          ),
        ),
      );
    }
    if (!lrc.synced) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(10, 16, 10, 32),
        children: [
          for (final line in lrc.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Text(
                line.text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.92),
                  fontSize: 21,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      );
    }
    final accent = Theme.of(context).colorScheme.primary;
    return StreamBuilder<Duration>(
      stream: state.player.player.createPositionStream(
        minPeriod: const Duration(milliseconds: 50),
      ),
      builder: (context, snap) {
        final pos =
            (snap.data ?? state.player.player.position) +
            Duration(milliseconds: state.lyricsOffsetMs(song));
        final current = lrc.lineIndexAt(pos);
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
                if (mounted) _centerLine(_lastLine);
              });
            }
            return false;
          },
          child: ListView.builder(
            controller: _lyricsScroll,
            padding: const EdgeInsets.fromLTRB(6, 120, 6, 140),
            itemCount: lrc.lines.length,
            itemBuilder: (context, i) {
              final key = _lineKeys.putIfAbsent(i, () => GlobalKey());
              return _LyricLineView(
                key: key,
                line: lrc.lines[i],
                position: pos,
                distance: (i - current).abs(),
                isCurrent: i == current,
                accent: accent,
                onSeek: (t) => _seekLyric(song, t),
              );
            },
          ),
        );
      },
    );
  }

  void _queueSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: GlassPanel(
            state: state,
            radius: 36,
            padding: const EdgeInsets.symmetric(vertical: 8),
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
        ),
      ),
    );
  }

  void _sleepSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: GlassPanel(
            state: state,
            radius: 36,
            padding: const EdgeInsets.all(20),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final m in [5, 10, 15, 30, 45, 60])
                  ChoiceChip(
                    label: Text('$m min'),
                    selected: false,
                    onSelected: (_) {
                      state.player.setSleepTimer(Duration(minutes: m));
                      Navigator.pop(context);
                    },
                  ),
                ChoiceChip(
                  label: const Text('Off'),
                  selected: state.player.sleepEndsAt == null,
                  onSelected: (_) {
                    state.player.setSleepTimer(null);
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _speedSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: GlassPanel(
            state: state,
            radius: 36,
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const Text(
                  'Speed',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.center,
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
                const SizedBox(height: 16),
                const Text(
                  'Pitch',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  children: [
                    for (final v in [0.75, 0.9, 1.0, 1.1, 1.25])
                      ChoiceChip(
                        label: Text('${v}x'),
                        selected: state.player.pitch == v,
                        onSelected: (_) {
                          state.player.setPitch(v);
                          Navigator.pop(context);
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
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
    final scale = isCurrent ? 1.0 : (distance == 1 ? 0.84 : 0.74);
    final opacity = isCurrent ? 1.0 : (distance == 1 ? 0.66 : 0.48);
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
          alignment: Alignment.center,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 2,
              children: [
                if (line.words.isEmpty)
                  Text(
                    '♪',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.8),
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                for (final word in line.words)
                  _WordView(
                    word: word,
                    position: position,
                    active: isCurrent,
                    accent: accent,
                    onSeek: onSeek,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One word, letter by letter: each letter lights up exactly when its
/// slice of time arrives. Tap a letter = instant seek there.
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < word.text.length; i++)
          GestureDetector(
            onTap: () => onSeek(word.letterStart(i)),
            child: _letter(i),
          ),
      ],
    );
  }

  Widget _letter(int i) {
    final start = word.letterStart(i);
    final end = word.letterEnd(i);
    final singing = position > start && position < end;
    final sung = position >= end;
    const base = TextStyle(
      fontSize: 29,
      height: 1.12,
      fontWeight: FontWeight.w900,
      letterSpacing: 0.2,
    );
    if (!active) {
      return Text(
        word.text[i],
        style: base.copyWith(color: Colors.white.withValues(alpha: 0.95)),
      );
    }
    if (!sung && !singing) {
      return Text(
        word.text[i],
        style: base.copyWith(color: Colors.white.withValues(alpha: 0.55)),
      );
    }
    return Transform.scale(
      scale: singing ? 1.14 : 1.0,
      child: Text(
        word.text[i],
        style: base.copyWith(
          color: Colors.white,
          shadows: [
            Shadow(color: accent.withValues(alpha: 0.85), blurRadius: 16),
          ],
        ),
      ),
    );
  }
}
