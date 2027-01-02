import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'app.dart';
import 'glass.dart';
import 'motion.dart';
import 'lrc.dart';
import 'models.dart';
import 'player.dart';
import 'screens.dart' show DiscStage, promptName;

/// Parse [text] for [song], applying the CUE slice shift when
/// the text carries whole-file timings. Sidecar/embedded text
/// is always whole-file ([wholeFile]); edited/picked text is
/// shifted only when a line falls inside the slice window
/// [cueStart, cueStart + duration] — evidence it is the whole
/// album file (the editor is prefilled with that raw text)
/// rather than slice-relative lines the user wrote from
/// scratch for this track. A slice-relative line merely
/// running past the slice end is not such evidence: shifting
/// it by cueStart dropped every line.
Lyrics parseLyricsForSong(
  Song song,
  String text, {
  required String source,
  bool wholeFile = false,
}) {
  final parsed = parseLrc(text, trackDuration: song.duration, source: source);
  if (!song.isCue || !parsed.synced) return parsed;
  final cueStart = Duration(milliseconds: song.cueStartMs ?? 0);
  final inSlice = parsed.lines.any(
    (l) => l.start >= cueStart && l.start <= cueStart + song.duration,
  );
  if (!wholeFile && !inSlice) return parsed;
  return parsed.shiftedBy(cueStart, sliceDuration: song.duration);
}

class _SeekStepIntent extends Intent {
  const _SeekStepIntent(this.seconds);
  final int seconds;
}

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
  int _lyricsGen = 0;
  bool lyricsLoading = false;
  final ScrollController _lyricsScroll = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastLine = -999;
  bool _userScrolling = false;
  // Waveform scrub position while dragging (null = not
  // scrubbing). The seek itself lands on release: seeking on
  // every drag update flooded the decoder with seeks.
  double? _scrubFrac;
  bool _seekFocused = false;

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
    // Reduced motion stills per-letter scale/lift/glow too;
    // static current-line rendering covers the paused ticker.
    final shouldRun =
        showLyrics &&
        _audio.playing &&
        !MediaQuery.disableAnimationsOf(context);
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
    final gen = ++_lyricsGen;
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
      found = parseLyricsForSong(song, edited, source: 'Edited in Orbital');
    } else {
      final sidecar = await fetchSidecarLyrics(song);
      if (sidecar != null && sidecar.trim().isNotEmpty) {
        raw = sidecar;
        found = parseLyricsForSong(
          song,
          sidecar,
          source: 'Sidecar .lrc file',
          wholeFile: true,
        );
      } else {
        final embedded = await fetchEmbeddedLyrics(song);
        if (embedded != null && embedded.trim().isNotEmpty) {
          raw = embedded;
          found = parseLyricsForSong(
            song,
            embedded,
            source: 'Embedded lyrics tag',
            wholeFile: true,
          );
        }
      }
    }
    if (!mounted || lyricsFor != song.id || gen != _lyricsGen) return;
    void apply() {
      if (!mounted || lyricsFor != song.id || gen != _lyricsGen) return;
      setState(() {
        lyrics = found;
        rawLyricsText = raw;
        lyricsLoading = false;
      });
    }

    // Edited lyrics resolve with no await, so this can run
    // inside build (called from build) — setState there throws.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  Future<void> _pickLrc(Song song) async {
    final text = await pickLyricsFile();
    if (!mounted) return;
    if (text != null && text.trim().isNotEmpty) {
      // Picked lyrics persist as this song's edited lyrics.
      state.saveEditedLyrics(song, text);
      // Track may have advanced while picker was open: never
      // paint song A's lyrics over song B, and never bump the
      // generation of B's in-flight load (that stranded B on
      // "loading" forever: its load aborted, early-return
      // then blocked every retry).
      if (state.player.current?.id != song.id) return;
      _lyricsGen++;
      setState(() {
        rawLyricsText = text;
        lyrics = parseLyricsForSong(song, text, source: 'Picked .lrc file');
        lyricsLoading = false;
      });
    }
    // Null/empty = picker cancelled or unreadable; cancelling
    // must stay silent (was: error toast on every cancel).
  }

  void _centerLine(int index) {
    if (_userScrolling || index < 0) return;
    final ctx = _lineKeys[index]?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.42,
      duration: motionDuration(context, const Duration(milliseconds: 550)),
      curve: Curves.easeOutCubic,
    );
  }

  void _seekLyric(Song song, Duration t) {
    final target = t - Duration(milliseconds: state.lyricsOffsetMs(song));
    // Decoder duration wins over MediaStore metadata (which
    // can be short/long for VBR/CUE), and the target lands
    // just before the end: tapping the last line used to
    // seek to exactly the duration and skip the track.
    final realDur = state.player.player.duration;
    final dur = (realDur != null && realDur > Duration.zero)
        ? realDur
        : song.duration;
    state.player.seekTo(cappedSeekTarget(target, dur));
  }

  void _showLyricsTools(Song song) {
    final editor = TextEditingController(text: rawLyricsText ?? '');
    _showSheet(
      context,
      StatefulBuilder(
        builder: (context, setLocal) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Lyrics timing',
                style: TextStyle(
                  color: context.fg,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Offset for this song: ${(state.lyricsOffsetMs(song) / 1000).toStringAsFixed(1)}s. Positive makes lyrics appear earlier.',
                style: TextStyle(color: context.fg.withValues(alpha: 0.85)),
              ),
              Slider(
                value: state.lyricsOffsetMs(song).toDouble(),
                min: -10000,
                max: 10000,
                divisions: 200,
                label:
                    '${(state.lyricsOffsetMs(song) / 1000).toStringAsFixed(1)}s',
                semanticFormatterCallback: (v) =>
                    'Lyrics offset ${(v / 1000).toStringAsFixed(1)} seconds',
                onChanged: (v) {
                  state.setLyricsOffset(song, v.round());
                  setLocal(() {});
                },
              ),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () {
                      state.setLyricsOffset(song, 0);
                      setLocal(() {});
                    },
                    child: const Text('Reset offset'),
                  ),
                  if (state.editedLyrics.containsKey(song.id))
                    TextButton(
                      onPressed: () {
                        state.clearEditedLyrics(song);
                        Navigator.pop(context);
                        // Only reload if still current; force-
                        // loading A over B painted A's lyrics.
                        if (state.player.current?.id == song.id) {
                          _loadLyrics(song, force: true);
                        }
                      },
                      child: Text('Discard edits'),
                    ),
                ],
              ),
              Divider(color: context.fg.withValues(alpha: 0.24)),
              Text(
                'Edit LRC lines',
                style: TextStyle(
                  color: context.fg,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Saved inside Orbital for this song only — your original file is never changed.',
                style: TextStyle(
                  color: context.fg.withValues(alpha: 0.85),
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 10),
              Semantics(
                label: 'Edit LRC lines',
                child: TextField(
                  controller: editor,
                  maxLines: 10,
                  minLines: 5,
                  style: TextStyle(color: context.fg, fontFamily: 'monospace'),
                  decoration: InputDecoration(
                    hintText: '[00:12.50]Lyric line here',
                    hintStyle: TextStyle(
                      color: context.fg.withValues(alpha: 0.65),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: () {
                    state.saveEditedLyrics(song, editor.text);
                    if (state.player.current?.id != song.id) {
                      Navigator.pop(context);
                      return;
                    }
                    _lyricsGen++;
                    setState(() {
                      rawLyricsText = editor.text;
                      lyrics = parseLyricsForSong(
                        song,
                        editor.text,
                        source: 'Edited in Orbital',
                      );
                      lyricsLoading = false;
                    });
                    Navigator.pop(context);
                  },
                  icon: const Icon(Icons.save_rounded),
                  label: const Text('Save lyrics'),
                ),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(editor.dispose);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state.player,
      builder: (context, _) {
        final song = state.player.current;
        if (song == null) {
          return Scaffold(
            backgroundColor: state.baseColor,
            body: Center(
              child: Text(
                'Nothing playing',
                style: TextStyle(color: context.sub),
              ),
            ),
          );
        }
        if (showLyrics) _loadLyrics(song);
        final scheme = Theme.of(context).colorScheme;
        final size = MediaQuery.sizeOf(context);
        final width = size.width;
        // Short screens (landscape, split-screen, small phones):
        // the fixed column overflowed by ~98px in landscape and
        // pushed transport/dock off-screen. Compact mode shrinks
        // chrome/gaps so every control stays reachable; portrait
        // phones (>=640 tall) are untouched.
        final compact = size.height < 640;
        // Tiny heights (landscape phones, split-screen): compact
        // chrome still overflowed by 28px at 360 tall + 1.6x text
        // and the lyrics panel overflowed its slot in landscape.
        // Chrome shrinks a further step (targets stay >=48dp);
        // >=440 tall is untouched.
        final tiny = size.height < 440;
        final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
        // Dock grows with text: fixed 58px FittedBox-scaled the
        // 1.6x dock labels back to ~1.2x.
        final dockHeight = 58 + (scale - 1).clamp(0.0, 0.6) * 14;
        // Transport orbs fit their fifth of the row: at 320 wide
        // the slot is 56px, so 58px prev/next rendered as
        // ellipses. Normal widths keep designed sizes.
        final transportSlot = (width - 40) / 5;
        double orbSize(double desired) {
          final fit = transportSlot - 2;
          return (fit < desired ? fit : desired).clamp(40.0, desired);
        }

        return Scaffold(
          backgroundColor: Colors.transparent,
          body: GlassBackdrop(
            living: !state.background.isSolid,
            captureKey: Object.hash(
              state.background,
              state.seed,
              song.artist,
              song.id,
            ),
            child: Stack(
              children: [
                // 1.0.11: capture backdrop shapes + artwork
                // scenery + theme shapes crossing every panel.
                // Shapes-only capture left large player panels
                // sampling the dark base colour — flat slabs
                // with nothing to bend (Maximoff screenshots).
                // The scenery is static (never scrolls), so the
                // 1.0.6 stale-slice problem cannot return.
                Positioned.fill(
                  child: GlassCaptureArea(
                    child: _PlayerScenery(state: state, song: song),
                  ),
                ),
                Positioned.fill(
                  child: SafeArea(
                    child: GestureDetector(
                      excludeFromSemantics: true,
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
                                  style: state.playerGlass,
                                  icon: Icons.keyboard_arrow_down_rounded,
                                  size: compact ? 44 : 52,
                                  iconSize: 30,
                                  tooltip: 'Close player',
                                  onTap: () => Navigator.pop(context),
                                ),
                                Expanded(
                                  child: Center(
                                    child: Kicker('Playing from ${song.album}'),
                                  ),
                                ),
                                GlassOrb(
                                  state: state,
                                  style: state.playerGlass,
                                  icon: state.player.favorites.contains(song.id)
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  size: compact ? 44 : 52,
                                  tooltip: 'Favorite',
                                  active: state.player.favorites.contains(
                                    song.id,
                                  ),
                                  toggled: state.player.favorites.contains(
                                    song.id,
                                  ),
                                  onTap: () {
                                    state.player.toggleFavorite(song.id);
                                    state.saveFavorites();
                                  },
                                ),
                              ],
                            ),
                            SizedBox(height: tiny ? 4 : (compact ? 6 : 10)),
                            // Disc <-> lyrics morph (1.0.3): eased
                            // fade + scale + rise, never a hard cut.
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: motionDuration(
                                  context,
                                  const Duration(milliseconds: 560),
                                ),
                                switchInCurve: Curves.easeOutBack,
                                switchOutCurve: Curves.easeInCubic,
                                layoutBuilder: (current, previous) => Stack(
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
                                        child: LayoutBuilder(
                                          builder: (context, c) => Center(
                                            child: DiscStage(
                                              state: state,
                                              song: song,
                                              // Fit the space actually
                                              // left: a 240px floor
                                              // cropped over the title
                                              // panel on short screens.
                                              size: math
                                                  .min(
                                                    (width - 90).clamp(
                                                      0.0,
                                                      330.0,
                                                    ),
                                                    c.maxHeight,
                                                  )
                                                  .clamp(0.0, 330.0),
                                            ),
                                          ),
                                        ),
                                      )
                                    : KeyedSubtree(
                                        key: const ValueKey('lyrics'),
                                        child: GlassPanel(
                                          state: state,
                                          style: state.playerGlass,
                                          radius: 40,
                                          padding: const EdgeInsets.fromLTRB(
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
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: context.fg
                                                            .withValues(
                                                              alpha: 0.82,
                                                            ),
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ),
                                                  GlassOrb(
                                                    state: state,
                                                    style: state.playerGlass,
                                                    icon:
                                                        Icons.settings_rounded,
                                                    iconWidget: (size, color) =>
                                                        SymmetricalTuneIcon(
                                                          size: size,
                                                          color: color,
                                                        ),
                                                    size: 40,
                                                    iconSize: 20,
                                                    tooltip: 'Lyrics timing & editor',
                                                    onTap: () =>
                                                        _showLyricsTools(song),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  GlassOrb(
                                                    state: state,
                                                    style: state.playerGlass,
                                                    icon: Icons
                                                        .folder_open_rounded,
                                                    size: 40,
                                                    iconSize: 20,
                                                    tooltip: 'Open .lrc file',
                                                    onTap: () => _pickLrc(song),
                                                  ),
                                                ],
                                              ),
                                              // Breathing gap so
                                              // lyrics never crowd
                                              // the edit/add orbs
                                              // (Maximoff 1.0.4).
                                              SizedBox(
                                                height: compact ? 8 : 16,
                                              ),
                                              Expanded(
                                                child: _lyricsView(song),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                            SizedBox(height: tiny ? 4 : (compact ? 8 : 14)),
                            // Glass title panel. Hidden only in
                            // tiny-height lyrics mode, where it
                            // starved the lyrics panel into
                            // overflowing; disc mode keeps it.
                            if (!(tiny && showLyrics))
                              GlassPanel(
                                state: state,
                                style: state.playerGlass,
                                radius: 34,
                                padding: EdgeInsets.symmetric(
                                  horizontal: 22,
                                  vertical: tiny ? 6 : (compact ? 8 : 14),
                                ),
                                child: Column(
                                  children: [
                                    Semantics(
                                      header: true,
                                      child: Text(
                                        song.title,
                                        maxLines: compact ? 1 : 2,
                                        textAlign: TextAlign.center,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: context.fg,
                                          fontSize: tiny
                                              ? 20
                                              : (compact ? 22 : 26),
                                          height: 1.1,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: -0.6,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      song.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: scheme.primary,
                                        fontSize: tiny ? 14 : 16,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            SizedBox(height: tiny ? 4 : (compact ? 8 : 14)),
                            _waveSeek(
                              song,
                              height: tiny ? 48 : (compact ? 56 : 78),
                            ),
                            SizedBox(height: tiny ? 4 : (compact ? 10 : 18)),
                            // Transport hierarchy (1.0.3): play is
                            // the hero, prev/next medium, shuffle/
                            // repeat small and quiet at the edges.
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Center(
                                    child: GlassOrb(
                                      state: state,
                                      style: state.playerGlass,
                                      icon: Icons.shuffle_rounded,
                                      size: tiny ? 38 : (compact ? 40 : 44),
                                      iconSize: 20,
                                      active: state.player.shuffle,
                                      toggled: state.player.shuffle,
                                      tooltip: 'Shuffle',
                                      onTap: () => state.player.setShuffle(
                                        !state.player.shuffle,
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Center(
                                    child: GlassOrb(
                                      state: state,
                                      style: state.playerGlass,
                                      icon: Icons.skip_previous_rounded,
                                      tooltip: 'Previous track',
                                      size: orbSize(
                                        tiny ? 46 : (compact ? 50 : 58),
                                      ),
                                      iconSize: compact ? 28 : 32,
                                      onTap: state.player.previous,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Center(
                                    child: LayoutBuilder(
                                      builder: (context, c) {
                                        // True circle: an 88 orb in a
                                        // ~74 slot rendered as a tall
                                        // ellipse (visual pass).
                                        final d = c.maxWidth.clamp(
                                          tiny ? 48.0 : 56.0,
                                          tiny ? 56.0 : (compact ? 64.0 : 88.0),
                                        );
                                        return StreamBuilder<bool>(
                                          stream: state.player.playing,
                                          builder: (_, snap) => GlassOrb(
                                            state: state,
                                            style: state.playGlass,
                                            foreground: Colors.white,
                                            icon: (snap.data ?? false)
                                                ? Icons.pause_rounded
                                                : Icons.play_arrow_rounded,
                                            tooltip: (snap.data ?? false)
                                                ? 'Pause'
                                                : 'Play',
                                            size: d,
                                            iconSize: d * 0.5,
                                            onTap: state.player.toggle,
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Center(
                                    child: GlassOrb(
                                      state: state,
                                      style: state.playerGlass,
                                      icon: Icons.skip_next_rounded,
                                      tooltip: 'Next track',
                                      size: orbSize(
                                        tiny ? 46 : (compact ? 50 : 58),
                                      ),
                                      iconSize: compact ? 28 : 32,
                                      onTap: state.player.next,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Center(
                                    child: GlassOrb(
                                      state: state,
                                      style: state.playerGlass,
                                      icon: state.player.loop == LoopMode.one
                                          ? Icons.repeat_one_rounded
                                          : Icons.repeat_rounded,
                                      size: tiny ? 38 : (compact ? 40 : 44),
                                      iconSize: 20,
                                      active: state.player.loop != LoopMode.off,
                                      tooltip: switch (state.player.loop) {
                                        LoopMode.off => 'Repeat off',
                                        LoopMode.all => 'Repeat all',
                                        LoopMode.one => 'Repeat one',
                                      },
                                      onTap: state.player.cycleLoop,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: tiny ? 4 : (compact ? 10 : 18)),
                            // Secondary actions: ONE slim glass
                            // dock, exact quarters. 1.0.11: the
                            // selected Lyrics tab is the shader
                            // zoom lens filling its quarter
                            // (inset 6 on every side, concentric
                            // with the dock pill) — the old
                            // cramped bordered pill + dot inside
                            // the quarter read bad (Maximoff).
                            // No dividers: they cut across the
                            // lens. Sleep/Speed active states
                            // keep accent colour only.
                            LayoutBuilder(
                              builder: (context, c) => ButterSpring(
                                target: showLyrics ? 1.0 : 0.0,
                                spring: Butter.pop,
                                builder: (_, lens, child) => GlassSurface(
                                radius: dockHeight / 2,
                                style: state.playerGlass,
                                shadow: false,
                                selectedCenter: lens > 0.02
                                    ? Offset(c.maxWidth / 8, dockHeight / 2)
                                    : null,
                                selectedSize: lens > 0.02
                                    ? Size(
                                        (c.maxWidth / 4 - 12) *
                                            lens.clamp(0.0, 1.15),
                                        (dockHeight - 12) *
                                            lens.clamp(0.0, 1.15),
                                      )
                                    : null,
                                child: SizedBox(
                                  height: dockHeight,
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
                                      _dockAction(
                                        icon: Icons.layers_rounded,
                                        label: 'Queue',
                                        onTap: () => _queueSheet(context),
                                      ),
                                      _dockAction(
                                        icon: Icons.bedtime_rounded,
                                        semanticLabel:
                                            state.player.sleepEndsAt == null
                                            ? 'Sleep timer'
                                            : 'Sleep timer, stops at '
                                                  '${state.player.sleepEndsAt!.hour.toString().padLeft(2, '0')}:${state.player.sleepEndsAt!.minute.toString().padLeft(2, '0')}',
                                        label: state.player.sleepEndsAt == null
                                            ? 'Sleep'
                                            : '${state.player.sleepEndsAt!.hour.toString().padLeft(2, '0')}:${state.player.sleepEndsAt!.minute.toString().padLeft(2, '0')}',
                                        active:
                                            state.player.sleepEndsAt != null,
                                        onTap: () => _sleepSheet(context),
                                      ),
                                      _dockAction(
                                        icon: Icons.speed_rounded,
                                        semanticLabel:
                                            'Speed and pitch, '
                                            '${state.player.speed.toStringAsFixed(2)} times',
                                        label:
                                            '${state.player.speed.toStringAsFixed(2)}×',
                                        active: state.player.speed != 1.0,
                                        onTap: () => _speedSheet(context),
                                      ),
                                    ],
                                  ),
                                ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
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

  /// One quiet action inside the slim secondary dock: icon over a
  /// small label, accent when active. Equal quarters; the
  /// Lyrics selection lens is drawn by the dock shader.
  Widget _dockAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
    String? semanticLabel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final color = active ? scheme.primary : context.fg.withValues(alpha: 0.88);
    return Expanded(
      child: A11yButton(
        label: semanticLabel ?? label,
        selected: active ? true : null,
        radius: 24,
        onTap: onTap,
        // No inner pill/dot (1.0.11): selection is the dock's
        // shader lens; icon+label sit centred in the quarter.
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Waveform seek in a glass capsule, flanked by elapsed/total
  /// time in their own small glass boxes OUTSIDE the wave box
  /// (Maximoff 1.0.3), equal width, symmetrical. Tap/drag to seek.
  Widget _waveSeek(Song song, {double height = 78}) {
    Widget timeBox(String text, {bool bright = false}) {
      final box = height >= 78 ? 52.0 : 44.0;
      return SizedBox(
        width: box,
        height: box,
        child: GlassSurface(
          radius: 20,
          style: state.playerGlass,
          shadow: false,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  text,
                  maxLines: 1,
                  style: TextStyle(
                    color: bright
                        ? context.fg
                        : context.fg.withValues(alpha: 0.85),
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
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
        // The decoder's duration wins over MediaStore's (which
        // can be 0 or wrong for VBR/CUE): with a 0 duration the
        // old code showed a 1-second track and every seek
        // landed at the start.
        final realDur = state.player.player.duration;
        final total = (realDur != null && realDur > Duration.zero)
            ? realDur
            : (song.duration.inMilliseconds == 0
                  ? const Duration(seconds: 1)
                  : song.duration);
        final playFrac = (pos.inMilliseconds / total.inMilliseconds).clamp(
          0.0,
          1.0,
        );
        final frac = _scrubFrac ?? playFrac;
        final shownPos = _scrubFrac == null
            ? pos
            : Duration(
                milliseconds: (_scrubFrac! * total.inMilliseconds).round(),
              );
        final scheme = Theme.of(context).colorScheme;
        void seekAt(double dx, double width) {
          final f = (dx / width).clamp(0.0, 1.0);
          // Land just before the end so a full-right scrub
          // doesn't complete/skip the track.
          final ms = (f * total.inMilliseconds).round();
          final capped = total.inMilliseconds > 1000
              ? ms.clamp(0, total.inMilliseconds - 500)
              : ms;
          state.player.seekTo(Duration(milliseconds: capped));
        }

        // TalkBack/switch: the waveform is a slider adjustable
        // in 10-second steps; time boxes are folded into its
        // value instead of separate stops.
        Duration clamped(Duration d) =>
            d < Duration.zero ? Duration.zero : (d > total ? total : d);
        void step(int seconds) => state.player.seekTo(
          seconds > 0
              ? cappedSeekTarget(pos + Duration(seconds: seconds), total)
              : clamped(pos + Duration(seconds: seconds)),
        );
        // Keyboard path: Tab reaches the waveform, arrows step
        // 10s like the TalkBack slider actions, ring shows focus.
        return FocusableActionDetector(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowRight): _SeekStepIntent(10),
            SingleActivator(LogicalKeyboardKey.arrowLeft): _SeekStepIntent(-10),
          },
          actions: {
            _SeekStepIntent: CallbackAction<_SeekStepIntent>(
              onInvoke: (intent) {
                step(intent.seconds);
                return null;
              },
            ),
          },
          onShowFocusHighlight: (v) => setState(() => _seekFocused = v),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(height / 2),
              border: _seekFocused
                  ? Border.all(color: context.fg, width: 2.5)
                  : null,
            ),
            child: Semantics(
              container: true,
              slider: true,
              label: 'Seek',
              value: '${fmtDuration(shownPos)} of ${fmtDuration(total)}',
              increasedValue:
                  '${fmtDuration(clamped(shownPos + const Duration(seconds: 10)))} '
                  'of ${fmtDuration(total)}',
              decreasedValue:
                  '${fmtDuration(clamped(shownPos - const Duration(seconds: 10)))} '
                  'of ${fmtDuration(total)}',
              // Capped just before the end like the drag scrub:
              // stepping to exactly the duration completed/skipped
              // the track instead of playing its last seconds.
              onIncrease: () => step(10),
              onDecrease: () => step(-10),
              child: ExcludeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    timeBox(fmtDuration(shownPos), bright: true),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: height,
                        child: GlassSurface(
                          radius: height / 2,
                          style: state.playerGlass,
                          shadow: false,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                            child: LayoutBuilder(
                              builder: (context, c) => GestureDetector(
                                onTapDown: (d) =>
                                    seekAt(d.localPosition.dx, c.maxWidth),
                                onHorizontalDragStart: (d) => setState(
                                  () => _scrubFrac =
                                      (d.localPosition.dx / c.maxWidth).clamp(
                                        0.0,
                                        1.0,
                                      ),
                                ),
                                onHorizontalDragUpdate: (d) => setState(
                                  () => _scrubFrac =
                                      (d.localPosition.dx / c.maxWidth).clamp(
                                        0.0,
                                        1.0,
                                      ),
                                ),
                                onHorizontalDragEnd: (d) {
                                  final f = _scrubFrac;
                                  setState(() => _scrubFrac = null);
                                  if (f != null) {
                                    seekAt(f * c.maxWidth, c.maxWidth);
                                  }
                                },
                                onHorizontalDragCancel: () =>
                                    setState(() => _scrubFrac = null),
                                child: SizedBox(
                                  height: height,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      for (var i = 0; i < 36; i++) ...[
                                        Expanded(
                                          child: Container(
                                            height:
                                                10 +
                                                (height - 32) *
                                                    ((song.id.hashCode +
                                                            i * 37) %
                                                        100) /
                                                    100,
                                            decoration: BoxDecoration(
                                              color: i / 36 <= frac
                                                  ? scheme.primary
                                                  : context.fg.withValues(
                                                      alpha: 0.34,
                                                    ),
                                              borderRadius:
                                                  BorderRadius.circular(4),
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
                    const SizedBox(width: 8),
                    timeBox(fmtDuration(total)),
                  ],
                ),
              ),
            ),
          ),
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
      return Center(
        child: Semantics(
          label: 'Loading lyrics',
          child: ExcludeSemantics(child: CircularProgressIndicator()),
        ),
      );
    }
    final lrc = lyrics;
    if (lrc == null || lrc.lines.isEmpty) {
      // Scrollable: landscape/tiny split leaves ~70px here,
      // the fixed column overflowed and clipped the chip.
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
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
                    Text(
                      'No lyrics found for this song',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: context.fg,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Orbital looks for a .lrc file with the same name as the song, and for lyrics embedded in the file tags. You can also pick an .lrc file yourself.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: context.fg.withValues(alpha: 0.88),
                      ),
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
            ),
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
                  color: context.fg.withValues(alpha: 0.92),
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

  Future<void> _showSheet(BuildContext context, Widget child) =>
      showGlassSheet(context, state, child);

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
            color: context.fg.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(99),
          ),
        ),
        const SizedBox(height: 14),
        // Symmetric header: 48px orb + 14px gap on BOTH sides
        // (close orb was 44 with no gap, so the title column sat
        // off-centre and long subtitles touched the close orb).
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
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.fg,
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.fg.withValues(alpha: 0.82),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            GlassOrb(
              state: state,
              icon: Icons.close_rounded,
              size: 48,
              iconSize: 22,
              tooltip: 'Close',
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ],
    );
  }

  void _queueSheet(BuildContext context) {
    final accent = state.accent;
    // One controller for the sheet's life: recreating it in the
    // builder reset scroll on every remove. Rows are in play
    // order, so under shuffle the sheet shows what will
    // actually play next, not list order.
    final startOrder = state.player.playOrderIndices;
    final startPos = startOrder.indexOf(state.player.currentIndex);
    // Exact row stride, derived from the text scale the rows
    // will actually render at: the old fixed 74px assumed the
    // 48px artwork always set the height, so at large text the
    // sheet opened rows away from the playing track. Row height
    // = 20 padding + max(artwork, two text lines); +8 gap.
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    // 1.55 = line-height headroom over the font sizes; at 1.25
    // the two lines overflowed their row at 1.6x text.
    final textBlock = (15.5 + 13) * 1.55 * scale + 2;
    final rowHeight = 20 + (textBlock > 48 ? textBlock : 48.0);
    final stride = rowHeight + 8;
    final scroll = ScrollController(
      initialScrollOffset: startPos > 2 ? (startPos - 2) * stride : 0,
    );
    _showSheet(
      context,
      StatefulBuilder(
        builder: (context, setSheetState) {
          final queue = state.player.queueSongs;
          final order = state.player.playOrderIndices;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _sheetHeader(
                context,
                icon: Icons.layers_rounded,
                title: 'Queue',
                subtitle: queue.isEmpty
                    ? 'Nothing queued'
                    : '${queue.length} tracks • tap to play • '
                          'long-press to remove',
              ),
              const SizedBox(height: 16),
              if (queue.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    'Play a song and the queue will appear here.',
                    style: TextStyle(color: context.sub),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    // Open at the playing track, not the top.
                    // itemExtent pins every row to the stride the
                    // initial offset was computed from.
                    controller: scroll,
                    itemExtent: stride,
                    itemCount: order.length,
                    itemBuilder: (_, row) {
                      final i = order[row];
                      final s = queue[i];
                      final isCurrent = i == state.player.currentIndex;
                      Future<void> remove() async {
                        await state.player.removeFromQueue(i, expectedId: s.id);
                        setSheetState(() {});
                      }

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: A11yButton(
                          label:
                              '${s.title} by ${s.artist}'
                              '${isCurrent ? ', now playing' : ', ${fmtDuration(s.duration)}'}',
                          selected: isCurrent ? true : null,
                          radius: 26,
                          onTap: () {
                            // Tap-to-play: also starts playback
                            // when paused, restores faded volume.
                            state.player.playQueueItem(i, expectedId: s.id);
                            Navigator.pop(context);
                          },
                          onLongPress: isCurrent ? null : remove,
                          customActions: isCurrent
                              ? const {}
                              : {'Remove from queue': remove},
                          // Real glass like every other row (was a
                          // flat fg-tint fill — the one non-glass
                          // surface in the sheet). Current track
                          // keeps its accent wash + ring inside
                          // the glass. Fixed metrics: 48 artwork,
                          // 12 gap, 54 trailing slot so durations
                          // and the playing icon share a right edge.
                          child: GlassSurface(
                            radius: 26,
                            style: state.glass,
                            shadow: false,
                            child: Container(
                              height: rowHeight,
                              decoration: ShapeDecoration(
                                color: isCurrent
                                    ? accent.withValues(alpha: 0.24)
                                    : Colors.transparent,
                                shape: ContinuousRectangleBorder(
                                  borderRadius: BorderRadius.circular(26),
                                  side: BorderSide(
                                    color: context.fg.withValues(
                                      alpha: isCurrent ? 0.35 : 0.10,
                                    ),
                                  ),
                                ),
                              ),
                              padding: const EdgeInsets.fromLTRB(
                                10,
                                10,
                                14,
                                10,
                              ),
                              child: Row(
                                children: [
                                  Artwork(song: s, size: 48, radius: 17),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: context.fg,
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
                                            color: context.fg.withValues(
                                              alpha: 0.80,
                                            ),
                                            fontSize: 13,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    width: 54,
                                    child: Align(
                                      alignment: Alignment.centerRight,
                                      child: isCurrent
                                          ? Icon(
                                              Icons.graphic_eq_rounded,
                                              color: context.fg,
                                              size: 22,
                                            )
                                          : Text(
                                              fmtDuration(s.duration),
                                              maxLines: 1,
                                              textAlign: TextAlign.right,
                                              style: TextStyle(
                                                color: context.fg.withValues(
                                                  alpha: 0.78,
                                                ),
                                                fontSize: 13,
                                                fontWeight: FontWeight.w700,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: GlassChip(
                      state: state,
                      expand: true,
                      label: 'Clear up next',
                      icon: Icons.playlist_remove_rounded,
                      onTap: () async {
                        await state.player.clearUpNext();
                        setSheetState(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GlassChip(
                      state: state,
                      expand: true,
                      label: 'Save queue',
                      icon: Icons.bookmark_add_rounded,
                      onTap: queue.isEmpty
                          ? null
                          : () async {
                              final name = await promptName(
                                context,
                                state,
                                title: 'Save queue',
                                hint: 'Queue name',
                              );
                              if (name == null) return;
                              state.saveCurrentQueue(name);
                              if (context.mounted) {
                                // Pop the queue sheet first: the
                                // snackbar renders on the shell
                                // Scaffold, behind the modal sheet.
                                Navigator.pop(context);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Queue “$name” saved'),
                                  ),
                                );
                              }
                            },
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    ).whenComplete(scroll.dispose);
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
      SingleChildScrollView(
        child: Column(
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
          return SingleChildScrollView(
            child: Column(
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
            ),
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
    final accent = state.accent;
    return Container(
      decoration: ShapeDecoration(
        color: context.fg.withValues(alpha: 0.07),
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(30),
          side: BorderSide(color: context.fg.withValues(alpha: 0.10)),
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
                  style: TextStyle(
                    color: context.fg,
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
                  color: accent.withValues(alpha: 0.30),
                  shape: ContinuousRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(color: context.fg.withValues(alpha: 0.30)),
                  ),
                ),
                child: Text(
                  '${value.toStringAsFixed(2)}×',
                  style: TextStyle(
                    color: context.fg,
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
                tooltip: 'Reset $label to 1.00×',
                onTap: onReset,
              ),
            ],
          ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 7,
              activeTrackColor: accent,
              inactiveTrackColor: context.fg.withValues(alpha: 0.20),
              thumbColor: context.fg,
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
              semanticFormatterCallback: (v) =>
                  '$label ${v.toStringAsFixed(2)} times',
              onChanged: onChanged,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // 1.00x tick sits at its true slider position
                // (33% for speed 0.5-2.0), not centred.
                final frac = ((1.0 - min) / (max - min)).clamp(0.0, 1.0);
                final style = TextStyle(
                  color: context.fg.withValues(alpha: 0.78),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                );
                return Stack(
                  children: [
                    Text('${min.toStringAsFixed(2)}×', style: style),
                    Positioned(
                      left: (constraints.maxWidth * frac - 18).clamp(
                        0.0,
                        constraints.maxWidth - 36,
                      ),
                      child: Text('1.00×', style: style),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text('${max.toStringAsFixed(2)}×', style: style),
                    ),
                  ],
                );
              },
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

  Widget _words(BuildContext context, Duration position) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 2,
      children: [
        if (line.words.isEmpty)
          Text(
            '♪',
            style: TextStyle(
              color: context.fg.withValues(alpha: 0.8),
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
    final opacity = isCurrent ? 1.0 : (distance == 1 ? 0.88 : 0.78);
    final listenable = positionListenable;
    // One button per line: letters are separate Text widgets,
    // so TalkBack otherwise spells the line out letter by letter.
    return A11yButton(
      label:
          '${line.text.isEmpty ? 'Instrumental' : line.text}, '
          'seek to ${fmtDuration(line.start)}',
      selected: isCurrent ? true : null,
      radius: 16,
      onTap: () => onSeek(line.start),
      child: AnimatedOpacity(
        duration: motionDuration(context, const Duration(milliseconds: 500)),
        curve: Curves.easeOutCubic,
        opacity: opacity,
        child: AnimatedScale(
          duration: motionDuration(context, const Duration(milliseconds: 550)),
          curve: Curves.easeOutCubic,
          scale: scale,
          alignment: Alignment.center,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: listenable == null
                ? _words(context, Duration.zero)
                : ValueListenableBuilder<Duration>(
                    valueListenable: listenable,
                    builder: (context, pos, _) =>
                        _words(context, pos + positionOffset),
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
            child: _letter(context, i),
          ),
      ],
    );
  }

  Widget _letter(BuildContext context, int i) {
    const base = TextStyle(
      fontSize: 29,
      height: 1.12,
      fontWeight: FontWeight.w900,
      letterSpacing: 0.2,
    );
    if (!active) {
      return Text(
        word.text[i],
        style: base.copyWith(color: context.fg.withValues(alpha: 0.95)),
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
      color: context.fg.withValues(alpha: 0.55 + 0.25 * a),
    );
    final bright = base.copyWith(
      color: context.fg,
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

/// Player scenery (1.0.11): what the player glass refracts.
///
/// Until 1.0.10 the capture held only OrbitalBackdrop shapes,
/// whose saturated discs live at the screen edges — the
/// full-width title/waveform/dock/lyrics panels sampled the
/// dark base colour in their interiors and read as flat dark
/// slabs with no liquid glass (Maximoff's screenshots), and
/// the album cover never appeared under the player UI.
///
/// Now the captured scenery is, back to front:
/// 1. the themed OrbitalBackdrop (same as the shell, so the
///    player matches the app theme/background),
/// 2. the song's artwork as a full-bleed wash under a theme
///    scrim (per-song theming inside the player itself),
/// 3. theme-coloured discs/rings/squircles positioned to
///    cross the title, waveform, transport and dock zones,
///    so every panel rim has a hard colour edge to bend and
///    split into dispersion.
/// Everything here is static scenery — it never scrolls or
/// moves — so the 1.0.6 stale-slice glitch cannot return.
/// The visible background around the panels is this same
/// scenery, so glass and surroundings always agree.
class _PlayerScenery extends StatefulWidget {
  const _PlayerScenery({required this.state, required this.song});
  final AppState state;
  final Song song;

  @override
  State<_PlayerScenery> createState() => _PlayerSceneryState();
}

class _PlayerSceneryState extends State<_PlayerScenery> {
  @override
  void initState() {
    super.initState();
    _ensureArtwork();
  }

  @override
  void didUpdateWidget(_PlayerScenery old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id) _ensureArtwork();
  }

  Future<void> _ensureArtwork() async {
    final song = widget.song;
    if (song.artwork != null && song.artwork!.isNotEmpty) return;
    final art = await fetchArtwork(song, priority: true);
    if (!mounted || art == null || art.isEmpty) return;
    setState(() {});
    // The capture may have run before the cover landed;
    // recapture so panels refract the artwork, not shapes only.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) GlassBackdrop.of(context)?.requestRecapture();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final song = widget.song;
    final art = song.artwork;
    final light = state.isLight;
    if (state.background.isSolid) {
      return ColoredBox(color: state.baseColor);
    }
    // Theme shape colours: concept palettes for the four
    // concept backgrounds, seed-built shapes for Dark Orbital.
    // Light Glass pastel shapes are too pale to refract
    // visibly; scenery uses mid-saturated family colours so
    // panel rims bend real colour, not white-on-white.
    final shapes = switch (state.background) {
      BackgroundVisual.darkOrbital => OrbitalBackdrop.darkOrbitalShapes(
        state.seed,
      ),
      BackgroundVisual.lightGlass => const [
        Color(0xFFEAF0F7),
        Color(0xFF93C5FD),
        Color(0xFF6EE7B7),
        Color(0xFFF9A8D4),
        Color(0xFFFCD34D),
        Color(0xFFC4B5FD),
        Color(0xFF67E8F9),
        Color(0xFFFCA5A5),
        Color(0xFF86EFAC),
        Color(0xFFA5B4FC),
        Color(0xFFFDE68A),
      ],
      _ => OrbitalBackdrop.shapeColors(state.background),
    };
    Color shape(int i) =>
        shapes[i % shapes.length].withValues(alpha: light ? 0.90 : 0.88);
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth, h = c.maxHeight;
        Widget disc(Color col, double size, double cx, double cy) => Positioned(
          left: cx * w - size / 2,
          top: cy * h - size / 2,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: col, shape: BoxShape.circle),
          ),
        );
        Widget ring(
          Color col,
          double size,
          double width,
          double cx,
          double cy,
        ) => Positioned(
          left: cx * w - size / 2,
          top: cy * h - size / 2,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: col, width: width),
            ),
          ),
        );
        Widget squircle(
          Color col,
          double size,
          double angle,
          double cx,
          double cy,
        ) => Positioned(
          left: cx * w - size / 2,
          top: cy * h - size / 2,
          child: Transform.rotate(
            angle: angle,
            child: Container(
              width: size,
              height: size,
              decoration: ShapeDecoration(
                color: col,
                shape: ContinuousRectangleBorder(
                  borderRadius: BorderRadius.circular(size * 0.42),
                ),
              ),
            ),
          ),
        );
        return ExcludeSemantics(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fill(
                child: StreamBuilder<bool>(
                  stream: state.player.playing,
                  builder: (_, snap) => OrbitalBackdrop(
                    seed: state.seed,
                    visual: state.background,
                    word: song.artist,
                    playing: snap.data ?? false,
                  ),
                ),
              ),
              // Artwork wash: the cover itself, full-bleed,
              // under a theme scrim. Panels refract its edges
              // and colours; the disc still shows it sharp.
              if (art != null && art.isNotEmpty)
                Positioned.fill(
                  child: Opacity(
                    opacity: light ? 0.55 : 0.72,
                    child: Image.memory(
                      art,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      cacheWidth: 720,
                    ),
                  ),
                ),
              Positioned.fill(
                child: ColoredBox(
                  color: state.baseColor.withValues(alpha: light ? 0.10 : 0.12),
                ),
              ),
              // Theme shapes crossing every glass zone, so no
              // panel interior sits over flat base colour.
              // Disc/lyrics zone:
              ring(shape(2), w * 1.25, 26, 0.5, 0.30),
              disc(shape(3), w * 0.52, 0.08, 0.42),
              squircle(shape(4), w * 0.58, 0.35, 0.96, 0.46),
              // Title zone:
              disc(shape(5), w * 0.62, 0.92, 0.63),
              squircle(shape(6), w * 0.50, -0.28, 0.02, 0.68),
              // Waveform + transport zone:
              ring(shape(7), w * 0.95, 20, 0.18, 0.82),
              disc(shape(8), w * 0.44, 0.88, 0.84),
              // Dock zone:
              squircle(shape(9), w * 0.72, 0.18, 0.42, 1.02),
              disc(shape(10), w * 0.36, 0.06, 0.97),
            ],
          ),
        );
      },
    );
  }
}
