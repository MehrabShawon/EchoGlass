import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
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

class _PlayerScreenState extends State<PlayerScreen>
    with SingleTickerProviderStateMixin {
  bool showLyrics = false;
  Lyrics? lyrics;
  String? rawLyricsText;
  String? lyricsFor;
  bool lyricsLoading = false;
  final ScrollController _lyricsScroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastLine = -999;
  bool _userScrolling = false;

  // Butter-smooth karaoke clock (Maximoff 1.0.2). The player's position
  // stream only ticks every ~50-100ms, which made letters snap. Instead
  // a frame-rate ticker interpolates from an anchor (last known real
  // position + monotonic clock + speed); stream samples gently blend
  // the anchor back to truth so corrections never jump. Only the
  // current lyric line listens, so the rest of the UI (and the glass
  // backdrop capture) is not rebuilt per frame.
  late final Ticker _lyricTicker;
  final ValueNotifier<Duration> _smoothPos = ValueNotifier(Duration.zero);
  final Stopwatch _anchorClock = Stopwatch()..start();
  Duration _anchorPos = Duration.zero;
  int _anchorAtUs = 0;
  double _anchorSpeed = 1;
  bool _anchorPlaying = false;
  int _listLine = -999;
  final List<StreamSubscription<dynamic>> _clockSubs = [];

  AppState get state => widget.state;
  AudioPlayer get _audio => state.player.player;

  @override
  void initState() {
    super.initState();
    _lyricTicker = createTicker((_) {
      _smoothPos.value = _predictedPos();
      _checkLineChange();
    });
    _anchorPos = _audio.position;
    _anchorSpeed = _audio.speed;
    _anchorPlaying = _audio.playing;
    _smoothPos.value = _anchorPos;
    _clockSubs.add(
      _audio
          .createPositionStream(minPeriod: const Duration(milliseconds: 100))
          .listen(_onPositionSample),
    );
    _clockSubs.add(
      _audio.playingStream.listen((playing) {
        _reanchor(_audio.position, playing: playing);
        _smoothPos.value = _anchorPos;
        _syncLyricTicker();
        _checkLineChange();
      }),
    );
    _clockSubs.add(
      _audio.speedStream.listen((speed) {
        _reanchor(_predictedPos(), speed: speed);
      }),
    );
    _clockSubs.add(
      _audio.positionDiscontinuityStream.listen((_) {
        // Seek / track change: snap, the user asked for the jump.
        _reanchor(_audio.position);
        _smoothPos.value = _anchorPos;
        _checkLineChange();
      }),
    );
  }

  Duration _predictedPos() {
    if (!_anchorPlaying) return _anchorPos;
    final elapsedUs = _anchorClock.elapsedMicroseconds - _anchorAtUs;
    return _anchorPos +
        Duration(microseconds: (elapsedUs * _anchorSpeed).round());
  }

  void _reanchor(Duration pos, {bool? playing, double? speed}) {
    _anchorPos = pos;
    _anchorAtUs = _anchorClock.elapsedMicroseconds;
    if (playing != null) _anchorPlaying = playing;
    if (speed != null) _anchorSpeed = speed;
  }

  void _onPositionSample(Duration reported) {
    if (!_anchorPlaying) {
      _reanchor(reported);
      _smoothPos.value = reported;
      return;
    }
    final predicted = _predictedPos();
    final drift = reported - predicted;
    if (drift.abs() > const Duration(milliseconds: 250)) {
      _reanchor(reported);
    } else if (drift != Duration.zero) {
      // Blend 35% of the drift per sample: inaudible, invisible, and
      // the interpolated clock converges on the real position.
      _reanchor(
        predicted +
            Duration(microseconds: (drift.inMicroseconds * 0.35).round()),
      );
    }
  }

  void _syncLyricTicker() {
    final shouldRun = showLyrics && _audio.playing;
    if (shouldRun && !_lyricTicker.isActive) {
      _reanchor(_audio.position, playing: true, speed: _audio.speed);
      _lyricTicker.start();
    } else if (!shouldRun && _lyricTicker.isActive) {
      _lyricTicker.stop();
      _smoothPos.value = _predictedPos();
    }
  }

  /// Rebuild the line list only when the current line actually changes;
  /// per-frame letter motion is confined to that line's listener.
  void _checkLineChange() {
    final lrc = lyrics;
    final song = state.player.current;
    if (!mounted || lrc == null || !lrc.synced || song == null) return;
    final pos =
        _smoothPos.value + Duration(milliseconds: state.lyricsOffsetMs(song));
    final current = lrc.lineIndexAt(pos);
    if (current != _listLine) {
      _listLine = current;
      if (current != _lastLine) {
        _lastLine = current;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _centerLine(current),
        );
      }
      setState(() {});
    }
  }

  @override
  void dispose() {
    _lyricTicker.dispose();
    for (final sub in _clockSubs) {
      sub.cancel();
    }
    _smoothPos.dispose();
    _lyricsScroll.dispose();
    super.dispose();
  }

  /// EchoGlass load order: user-edited > sidecar .lrc > embedded USLT.
  Future<void> _loadLyrics(Song song, {bool force = false}) async {
    if (!force && lyricsFor == song.id) return;
    lyricsFor = song.id;
    _lastLine = -999;
    _listLine = -999;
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
                                  // Disc <-> lyrics morph (1.0.3): eased
                                  // fade + scale + rise, never a hard cut.
                                  Expanded(
                                    child: AnimatedSwitcher(
                                      duration: const Duration(
                                        milliseconds: 560,
                                      ),
                                      switchInCurve: Curves.easeOutCubic,
                                      switchOutCurve: Curves.easeInCubic,
                                      layoutBuilder: (current, previous) =>
                                          Stack(
                                            fit: StackFit.expand,
                                            alignment: Alignment.center,
                                            children: [...previous, ?current],
                                          ),
                                      transitionBuilder: (child, anim) {
                                        final scale = Tween<double>(
                                          begin: 0.93,
                                          end: 1.0,
                                        ).animate(anim);
                                        final slide = Tween<Offset>(
                                          begin: const Offset(0, 0.035),
                                          end: Offset.zero,
                                        ).animate(anim);
                                        return FadeTransition(
                                          opacity: anim,
                                          child: SlideTransition(
                                            position: slide,
                                            child: ScaleTransition(
                                              scale: scale,
                                              child: child,
                                            ),
                                          ),
                                        );
                                      },
                                      child: !showLyrics
                                          ? KeyedSubtree(
                                              key: const ValueKey('disc'),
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
                                          : KeyedSubtree(
                                              key: const ValueKey('lyrics'),
                                              child: GlassPanel(
                                                state: state,
                                                radius: 40,
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                      18,
                                                      16,
                                                      18,
                                                      12,
                                                    ),
                                                child: Column(
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Expanded(
                                                          child: Text(
                                                            lyrics?.source ??
                                                                'Lyrics',
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              color: Colors
                                                                  .white
                                                                  .withValues(
                                                                    alpha: 0.65,
                                                                  ),
                                                              fontSize: 12,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                            ),
                                                          ),
                                                        ),
                                                        GlassOrb(
                                                          state: state,
                                                          icon: Icons
                                                              .tune_rounded,
                                                          size: 40,
                                                          iconSize: 20,
                                                          tooltip: 'Lyrics timing & editor',
                                                          onTap: () =>
                                                              _showLyricsTools(
                                                                song,
                                                              ),
                                                        ),
                                                        const SizedBox(
                                                          width: 8,
                                                        ),
                                                        GlassOrb(
                                                          state: state,
                                                          icon: Icons
                                                              .folder_open_rounded,
                                                          size: 40,
                                                          iconSize: 20,
                                                          tooltip:
                                                              'Open .lrc file',
                                                          onTap: () =>
                                                              _pickLrc(song),
                                                        ),
                                                      ],
                                                    ),
                                                    // Breathing gap so
                                                    // lyrics never crowd
                                                    // the edit/add orbs
                                                    // (Maximoff 1.0.4).
                                                    const SizedBox(height: 16),
                                                    Expanded(
                                                      child: _lyricsView(song),
                                                    ),
                                                  ],
                                                ),
                                              ),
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
                                  const SizedBox(height: 18),
                                  // Transport hierarchy (1.0.3): play is
                                  // the hero, prev/next medium, shuffle/
                                  // repeat small and quiet at the edges.
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.shuffle_rounded,
                                        size: 44,
                                        iconSize: 20,
                                        active: state.player.shuffle,
                                        tooltip: 'Shuffle',
                                        onTap: () => state.player.setShuffle(
                                          !state.player.shuffle,
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.skip_previous_rounded,
                                        size: 58,
                                        iconSize: 32,
                                        onTap: state.player.previous,
                                      ),
                                      const SizedBox(width: 16),
                                      StreamBuilder<bool>(
                                        stream: state.player.playing,
                                        builder: (_, snap) => GlassOrb(
                                          state: state,
                                          icon: (snap.data ?? false)
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          size: 88,
                                          iconSize: 44,
                                          onTap: state.player.toggle,
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      GlassOrb(
                                        state: state,
                                        icon: Icons.skip_next_rounded,
                                        size: 58,
                                        iconSize: 32,
                                        onTap: state.player.next,
                                      ),
                                      const SizedBox(width: 16),
                                      GlassOrb(
                                        state: state,
                                        icon: state.player.loop == LoopMode.one
                                            ? Icons.repeat_one_rounded
                                            : Icons.repeat_rounded,
                                        size: 44,
                                        iconSize: 20,
                                        active:
                                            state.player.loop != LoopMode.off,
                                        tooltip: 'Repeat',
                                        onTap: state.player.cycleLoop,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 18),
                                  // Secondary actions: ONE slim glass
                                  // dock, four quiet icon actions with
                                  // hairline dividers — not four tiles.
                                  GlassSurface(
                                    radius: 29,
                                    style: state.glass,
                                    shadow: false,
                                    child: SizedBox(
                                      height: 58,
                                      child: Row(
                                        children: [
                                          _dockAction(
                                            icon: Icons.lyrics_rounded,
                                            label: 'Lyrics',
                                            active: showLyrics,
                                            onTap: () {
                                              setState(
                                                () => showLyrics = !showLyrics,
                                              );
                                              _syncLyricTicker();
                                              _checkLineChange();
                                            },
                                          ),
                                          _dockDivider(),
                                          _dockAction(
                                            icon: Icons.layers_rounded,
                                            label: 'Queue',
                                            onTap: () => _queueSheet(context),
                                          ),
                                          _dockDivider(),
                                          _dockAction(
                                            icon: Icons.bedtime_rounded,
                                            label:
                                                state.player.sleepEndsAt == null
                                                ? 'Sleep'
                                                : '${state.player.sleepEndsAt!.hour.toString().padLeft(2, '0')}:${state.player.sleepEndsAt!.minute.toString().padLeft(2, '0')}',
                                            active:
                                                state.player.sleepEndsAt !=
                                                null,
                                            onTap: () => _sleepSheet(context),
                                          ),
                                          _dockDivider(),
                                          _dockAction(
                                            icon: Icons.speed_rounded,
                                            label:
                                                '${state.player.speed.toStringAsFixed(2)}×',
                                            active: state.player.speed != 1.0,
                                            onTap: () => _speedSheet(context),
                                          ),
                                        ],
                                      ),
                                    ),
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

  Widget _dockDivider() => Container(
    width: 1,
    height: 26,
    color: Colors.white.withValues(alpha: 0.14),
  );

  /// One quiet action inside the slim secondary dock: icon over a
  /// small label, accent + dot when active. Equal quarters.
  Widget _dockAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final color = active
        ? scheme.primary
        : Colors.white.withValues(alpha: 0.88);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        // Active dock action: one clean soft pill, no lens streaks.
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
          decoration: active
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  color: Colors.white.withValues(alpha: 0.10),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.30),
                  ),
                )
              : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 21, color: color),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 2),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? scheme.primary : Colors.transparent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Waveform seek in a glass capsule, flanked by elapsed/total
  /// time in their own small glass boxes OUTSIDE the wave box
  /// (Maximoff 1.0.3), equal width, symmetrical. Tap/drag to seek.
  Widget _waveSeek(Song song) {
    Widget timeBox(String text, {bool bright = false}) {
      return SizedBox(
        width: 66,
        height: 66,
        child: GlassSurface(
          radius: 24,
          style: state.glass,
          shadow: false,
          child: Center(
            child: Text(
              text,
              style: TextStyle(
                color: bright
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.72),
                fontSize: 14.5,
                fontWeight: FontWeight.w900,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
    }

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

        return Row(
          children: [
            timeBox(fmtDuration(pos), bright: true),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 66,
                child: GlassSurface(
                  radius: 33,
                  style: state.glass,
                  shadow: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: LayoutBuilder(
                      builder: (context, c) => GestureDetector(
                        onTapDown: (d) =>
                            seekAt(d.localPosition.dx, c.maxWidth),
                        onHorizontalDragUpdate: (d) =>
                            seekAt(d.localPosition.dx, c.maxWidth),
                        child: SizedBox(
                          height: 66,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              for (var i = 0; i < 36; i++) ...[
                                Expanded(
                                  child: Container(
                                    height:
                                        8 +
                                        34 *
                                            ((song.id.hashCode + i * 37) %
                                                100) /
                                            100,
                                    decoration: BoxDecoration(
                                      color: i / 36 <= frac
                                          ? scheme.primary
                                          : Colors.white.withValues(
                                              alpha: 0.30,
                                            ),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                                if (i < 35) const SizedBox(width: 3),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            timeBox(fmtDuration(total)),
          ],
        );
      },
    );
  }

  /// Letter-synced karaoke inside the glass panel, ported from
  /// EchoGlass: driven by the frame-rate interpolated clock above
  /// (smooth like butter, no 50ms stepping), active line auto-centres
  /// (pauses while the user scrolls, resumes after 3s), tap any
  /// letter/word/line to seek there.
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
    final offset = Duration(milliseconds: state.lyricsOffsetMs(song));
    final current = lrc.lineIndexAt(_smoothPos.value + offset);
    // Lines fade at viewport edges instead of clipping hard
    // under the header orbs (Maximoff 1.0.4).
    return ShaderMask(
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0.0, 0.10, 0.92, 1.0],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: NotificationListener<ScrollNotification>(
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
              distance: (i - current).abs(),
              isCurrent: i == current,
              accent: accent,
              onSeek: (t) => _seekLyric(song, t),
              // Only the singing line listens per frame; the rest are
              // static, so glass backdrop capture stays untouched.
              positionListenable: i == current ? _smoothPos : null,
              positionOffset: offset,
            );
          },
        ),
      ),
    );
  }

  // ---- Player sheets (1.0.3) -------------------------------------
  // Modal sheets live in the overlay, OUTSIDE the player's
  // GlassBackdrop, so their glass had no captured backdrop and
  // rendered near-transparent with the player bleeding through
  // (Maximoff's screenshots). Each sheet now carries its own
  // backdrop: the per-song OrbitalBackdrop clipped into the sheet,
  // captured and refracted by a frosted glass panel — real liquid
  // glass, readable text, no bleed-through. Shader untouched.

  GlassStyle get _sheetGlass => GlassStyle(
    // Frosted enough to read over any song theme, still glass.
    intensity: math.max(state.glassIntensity, 0.72),
    tint: Color.lerp(state.player.seed, Colors.black, 0.55)!,
    tintAmount: 0.85,
  );

  void _showSheet(BuildContext context, Widget child) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.80,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(36),
              child: GlassBackdrop(
                child: GlassCaptureArea(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: OrbitalBackdrop(
                          seed: state.player.seed,
                          word: state.player.current?.artist ?? '',
                        ),
                      ),
                      // Dim the themed backdrop so frosted glass
                      // stays readable over any song colours.
                      Positioned.fill(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.48),
                        ),
                      ),
                      GlassSurface(
                        radius: 36,
                        style: _sheetGlass,
                        shadow: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                          child: child,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sheetHeader(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Column(
      children: [
        // Grab handle: a small glass pill, centred.
        Container(
          width: 44,
          height: 5,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(99),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            GlassOrb(
              state: state,
              icon: icon,
              size: 48,
              iconSize: 24,
              active: true,
              onTap: null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 21,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.66),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            GlassOrb(
              state: state,
              icon: Icons.close_rounded,
              size: 44,
              iconSize: 22,
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ],
    );
  }

  void _queueSheet(BuildContext context) {
    final queue = state.player.queueSongs;
    final seed = state.player.seed;
    _showSheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _sheetHeader(
            context,
            icon: Icons.layers_rounded,
            title: 'Queue',
            subtitle: '${queue.length} tracks • tap to play',
          ),
          const SizedBox(height: 16),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: queue.length,
              itemBuilder: (_, i) {
                final s = queue[i];
                final isCurrent = s.id == state.player.current?.id;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GestureDetector(
                    onTap: () {
                      state.player.player.seek(Duration.zero, index: i);
                      Navigator.pop(context);
                    },
                    child: Container(
                      decoration: ShapeDecoration(
                        color: isCurrent
                            ? seed.withValues(alpha: 0.34)
                            : Colors.white.withValues(alpha: 0.07),
                        shape: ContinuousRectangleBorder(
                          borderRadius: BorderRadius.circular(26),
                          side: BorderSide(
                            color: Colors.white.withValues(
                              alpha: isCurrent ? 0.35 : 0.10,
                            ),
                          ),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(10, 9, 14, 9),
                      child: Row(
                        children: [
                          Artwork(song: s, size: 48, radius: 17),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 15.5,
                                    fontWeight: isCurrent
                                        ? FontWeight.w900
                                        : FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  s.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.62),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (isCurrent)
                            const Icon(
                              Icons.graphic_eq_rounded,
                              color: Colors.white,
                              size: 22,
                            )
                          else
                            Text(
                              fmtDuration(s.duration),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _sleepSheet(BuildContext context) {
    final ends = state.player.sleepEndsAt;
    final selected = state.player.sleepMinutes;
    Widget tile(String label, IconData icon, bool active, VoidCallback tap) {
      return Expanded(
        child: GlassChip(
          expand: true,
          state: state,
          label: label,
          icon: icon,
          active: active,
          onTap: tap,
        ),
      );
    }

    _showSheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _sheetHeader(
            context,
            icon: Icons.bedtime_rounded,
            title: 'Sleep timer',
            subtitle: ends == null
                ? 'Music fades out gently'
                : 'Stops at ${ends.hour.toString().padLeft(2, '0')}:${ends.minute.toString().padLeft(2, '0')}',
          ),
          const SizedBox(height: 18),
          for (final row in [
            [5, 10, 15],
            [30, 45, 60],
          ]) ...[
            Row(
              children: [
                for (var j = 0; j < row.length; j++) ...[
                  if (j > 0) const SizedBox(width: 10),
                  tile(
                    '${row[j]} min',
                    Icons.nightlight_round,
                    selected == row[j],
                    () {
                      state.player.setSleepTimer(Duration(minutes: row[j]));
                      Navigator.pop(context);
                    },
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              tile('Off', Icons.alarm_off_rounded, ends == null, () {
                state.player.setSleepTimer(null);
                Navigator.pop(context);
              }),
            ],
          ),
        ],
      ),
    );
  }

  void _speedSheet(BuildContext context) {
    var speed = state.player.speed;
    var pitch = state.player.pitch;
    _showSheet(
      context,
      StatefulBuilder(
        builder: (context, setSheet) {
          double snap(double v) => (v - 1).abs() < 0.03 ? 1.0 : v;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _sheetHeader(
                context,
                icon: Icons.speed_rounded,
                title: 'Speed & pitch',
                subtitle: 'Drag the sliders — applies live',
              ),
              const SizedBox(height: 20),
              _rateSlider(
                label: 'Music speed',
                icon: Icons.play_circle_fill_rounded,
                value: speed,
                min: 0.5,
                max: 2.0,
                onChanged: (v) {
                  setSheet(() => speed = snap(v));
                  state.player.setSpeed(speed);
                },
                onReset: () {
                  setSheet(() => speed = 1.0);
                  state.player.setSpeed(1.0);
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var j = 0; j < 4; j++) ...[
                    if (j > 0) const SizedBox(width: 10),
                    Expanded(
                      child: GlassChip(
                        expand: true,
                        state: state,
                        label: '${[0.75, 1.0, 1.25, 1.5][j]}×',
                        active: speed == [0.75, 1.0, 1.25, 1.5][j],
                        onTap: () {
                          setSheet(() => speed = [0.75, 1.0, 1.25, 1.5][j]);
                          state.player.setSpeed(speed);
                        },
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 20),
              _rateSlider(
                label: 'Pitch',
                icon: Icons.graphic_eq_rounded,
                value: pitch,
                min: 0.75,
                max: 1.25,
                onChanged: (v) {
                  setSheet(() => pitch = snap(v));
                  state.player.setPitch(pitch);
                },
                onReset: () {
                  setSheet(() => pitch = 1.0);
                  state.player.setPitch(1.0);
                },
              ),
            ],
          );
        },
      ),
    );
  }

  /// One continuous rate slider: glass squircle track card, accent
  /// fill, white orb thumb, live value bubble, min/1.00×/max ticks
  /// and a reset orb. Snaps to exactly 1.00× near the centre.
  Widget _rateSlider({
    required String label,
    required IconData icon,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
    required VoidCallback onReset,
  }) {
    final seed = state.player.seed;
    final accent = Color.lerp(seed, Colors.white, 0.35)!;
    return Container(
      decoration: ShapeDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(30),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, color: accent, size: 21),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              // Live value bubble.
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 6,
                ),
                decoration: ShapeDecoration(
                  color: seed.withValues(alpha: 0.42),
                  shape: ContinuousRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.30),
                    ),
                  ),
                ),
                child: Text(
                  '${value.toStringAsFixed(2)}×',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              GlassOrb(
                state: state,
                icon: Icons.restart_alt_rounded,
                size: 40,
                iconSize: 20,
                tooltip: 'Reset to 1.00×',
                onTap: onReset,
              ),
            ],
          ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 7,
              activeTrackColor: accent,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.20),
              thumbColor: Colors.white,
              overlayColor: accent.withValues(alpha: 0.22),
              thumbShape: const RoundSliderThumbShape(
                enabledThumbRadius: 13,
                elevation: 3,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 24),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final t in [
                  '${min.toStringAsFixed(2)}×',
                  '1.00×',
                  '${max.toStringAsFixed(2)}×',
                ])
                  Text(
                    t,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LyricLineView extends StatelessWidget {
  final LyricLine line;
  final int distance;
  final bool isCurrent;
  final Color accent;
  final ValueChanged<Duration> onSeek;

  /// Frame-rate position, set only for the singing line.
  final ValueNotifier<Duration>? positionListenable;
  final Duration positionOffset;

  const _LyricLineView({
    super.key,
    required this.line,
    required this.distance,
    required this.isCurrent,
    required this.accent,
    required this.onSeek,
    this.positionListenable,
    this.positionOffset = Duration.zero,
  });

  Widget _words(Duration position) {
    return Wrap(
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final scale = isCurrent ? 1.0 : (distance == 1 ? 0.84 : 0.74);
    final opacity = isCurrent ? 1.0 : (distance == 1 ? 0.66 : 0.48);
    final listenable = positionListenable;
    return GestureDetector(
      onTap: () => onSeek(line.start),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
        opacity: opacity,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 550),
          curve: Curves.easeOutCubic,
          scale: scale,
          alignment: Alignment.center,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: listenable == null
                ? _words(Duration.zero)
                : ValueListenableBuilder<Duration>(
                    valueListenable: listenable,
                    builder: (context, pos, _) => _words(pos + positionOffset),
                  ),
          ),
        ),
      ),
    );
  }
}

/// One word, letter by letter: a continuous highlight wave flows
/// across the letters — fill sweep, colour, glow, scale and lift all
/// interpolate per frame, nothing snaps. Tap a letter = seek there.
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
    final start = word.letterStart(i);
    final end = word.letterEnd(i);
    // a: eased wave activation (overlaps neighbours); f: raw fill
    // fraction inside this letter's own slice. Both continuous in
    // position, and position now moves every frame — butter.
    final a = letterActivation(position, start, end);
    final f = letterFillFraction(position, start, end);
    // Bell peaking mid-letter: drives the pop so scale/lift/glow rise
    // and settle smoothly instead of snapping on and off.
    final bell = math.sin(math.pi * a.clamp(0.0, 1.0));
    final dim = base.copyWith(
      color: Colors.white.withValues(alpha: 0.55 + 0.25 * a),
    );
    final bright = base.copyWith(
      color: Colors.white,
      shadows: [
        Shadow(
          color: accent.withValues(alpha: 0.30 * a + 0.55 * bell),
          blurRadius: 4 + 6 * a + 14 * bell,
        ),
      ],
    );
    final Widget glyph;
    if (f <= 0.02) {
      glyph = Text(word.text[i], style: dim);
    } else if (f >= 0.98) {
      glyph = Text(word.text[i], style: bright);
    } else {
      // Fill sweep: bright copy clipped to the sung fraction of the
      // letter's width, over the dim copy.
      glyph = Stack(
        children: [
          Text(word.text[i], style: dim),
          Positioned.fill(
            child: ClipRect(
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: f,
                child: Text(word.text[i], style: bright),
              ),
            ),
          ),
        ],
      );
    }
    return Transform.translate(
      offset: Offset(0, -2.4 * bell),
      child: Transform.scale(scale: 1 + 0.12 * bell, child: glyph),
    );
  }
}
