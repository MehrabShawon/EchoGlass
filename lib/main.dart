import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'app.dart';
import 'glass.dart';
import 'player.dart';
import 'screens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await preloadGlass();
  final player = AudioPlayer();
  final handler = await AudioService.init(
    builder: () => EchoAudioHandler(player),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.shawon.echoglass.playback',
      androidNotificationChannelName: 'Orbital playback',
      androidNotificationOngoing: true,
    ),
  );
  final controller = PlayerController(handler)..listenIndex();
  final state = AppState(controller);
  await state.init();
  runApp(EchoGlassApp(state: state));
}

class EchoGlassApp extends StatelessWidget {
  const EchoGlassApp({
    super.key,
    required this.state,
    this.initialSection = Section.home,
  });
  final AppState state;
  final Section initialSection;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state, state.player]),
      builder: (context, _) {
        // Per-song theme: seed colour animates, whole app morphs.
        return TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: state.player.seed),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeInOut,
          builder: (context, seed, _) {
            final scheme = ColorScheme.fromSeed(
              seedColor: seed ?? state.player.seed,
              brightness: Brightness.dark,
            );
            return MaterialApp(
              title: 'Orbital',
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                useMaterial3: true,
                colorScheme: scheme,
                scaffoldBackgroundColor: const Color(0xFF0B0D14),
                sliderTheme: SliderThemeData(
                  activeTrackColor: scheme.primary,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                ),
              ),
              home: Shell(state: state, initialSection: initialSection),
            );
          },
        );
      },
    );
  }
}

/// v2.1 shell — no bottom pill, no player bubble.
/// Navigation is a vertical glass rail floating on the right edge;
/// the player is a wide glass wave-capsule along the bottom;
/// a glass header capsule + orbs float at the top. All chrome is
/// liquid glass refracting the orbital backdrop and scrolling content.
class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.state,
    this.initialSection = Section.home,
  });
  final AppState state;
  final Section initialSection;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  late Section section = widget.initialSection;

  // Adaptive rail (Maximoff 1.0.1): the rail + its reserved padding
  // ate 10-20% of the screen. Now it morphs down to a single glass
  // button on scroll / idle and content takes the full width; tap the
  // button (or stop scrolling for a beat) and it expands back. Studio
  // stays in the header regardless.
  bool _railExpanded = true;
  Timer? _railIdleTimer;
  Timer? _railReturnTimer;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _armRailIdleCollapse();
  }

  @override
  void dispose() {
    _railIdleTimer?.cancel();
    _railReturnTimer?.cancel();
    super.dispose();
  }

  void _armRailIdleCollapse() {
    _railIdleTimer?.cancel();
    _railIdleTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && _railExpanded) {
        setState(() => _railExpanded = false);
      }
    });
  }

  void _expandRail() {
    _railReturnTimer?.cancel();
    if (!_railExpanded) setState(() => _railExpanded = true);
    _armRailIdleCollapse();
  }

  void _collapseRail() {
    _railIdleTimer?.cancel();
    if (_railExpanded) setState(() => _railExpanded = false);
  }

  bool _onContentScroll(ScrollNotification n) {
    if (n is ScrollUpdateNotification &&
        n.dragDetails != null &&
        (n.scrollDelta ?? 0).abs() > 2) {
      _railReturnTimer?.cancel();
      _collapseRail();
    } else if (n is ScrollEndNotification && !_railExpanded) {
      // Idle after scrolling: rail glides back, then rests as a
      // button again if untouched (see _armRailIdleCollapse).
      _railReturnTimer?.cancel();
      _railReturnTimer = Timer(const Duration(milliseconds: 2800), () {
        if (mounted) _expandRail();
      });
    }
    return false;
  }

  Widget _screen(Section s) => switch (s) {
    Section.home => HomeScreen(state: state),
    Section.music => MusicScreen(state: state),
    Section.albums => GroupScreen(state: state, mode: GroupMode.albums),
    Section.artists => GroupScreen(state: state, mode: GroupMode.artists),
    Section.folders => GroupScreen(state: state, mode: GroupMode.folders),
    Section.genres => GroupScreen(state: state, mode: GroupMode.genres),
    Section.playlists => PlaylistsScreen(state: state),
    Section.settings => SettingsScreen(state: state),
  };

  void _select(Section s) {
    _armRailIdleCollapse();
    if (s == section) return;
    HapticFeedback.selectionClick();
    setState(() => section = s);
  }

  @override
  Widget build(BuildContext context) {
    // Studio is ALWAYS reachable (header orb + rail long-press),
    // even when nav customization removed it from the rail —
    // hiding it must never lock the user out of settings.
    if (section != Section.settings && !state.pill.contains(section)) {
      section = state.pill.first;
    }
    final current = state.player.current;
    return Scaffold(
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
                        word: current?.artist ?? 'Orbital',
                      ),
                    ),
                    SafeArea(
                      bottom: false,
                      child: AnimatedPadding(
                        // Full width when the rail rests as a button;
                        // right edge clears only while it is expanded.
                        duration: const Duration(milliseconds: 520),
                        curve: Curves.easeOutCubic,
                        padding: EdgeInsets.only(
                          right: _railExpanded ? 78 : 14,
                          top: 74,
                        ),
                        child: NotificationListener<ScrollNotification>(
                          onNotification: _onContentScroll,
                          child: state.loading
                              ? const Center(child: CircularProgressIndicator())
                              : !state.permission
                              ? _permission()
                              : AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 420),
                                  switchInCurve: Curves.easeOutCubic,
                                  switchOutCurve: Curves.easeInCubic,
                                  transitionBuilder: (child, anim) =>
                                      FadeTransition(
                                        opacity: anim,
                                        child: SlideTransition(
                                          position: Tween(
                                            begin: const Offset(0, 0.04),
                                            end: Offset.zero,
                                          ).animate(anim),
                                          child: child,
                                        ),
                                      ),
                                  child: KeyedSubtree(
                                    key: ValueKey(section),
                                    child: _screen(section),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Floating glass header: wordmark capsule + action orbs.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Row(
                    children: [
                      GlassSurface(
                        radius: 30,
                        style: state.glass,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 13,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.blur_circular_rounded,
                                color: Theme.of(context).colorScheme.primary,
                                size: 22,
                              ),
                              const SizedBox(width: 10),
                              const Text(
                                'Orbital',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Spacer(),
                      GlassOrb(
                        state: state,
                        icon: Icons.tune_rounded,
                        size: 52,
                        tooltip: 'Studio',
                        active: section == Section.settings,
                        onTap: () => _select(Section.settings),
                      ),
                      const SizedBox(width: 10),
                      GlassOrb(
                        state: state,
                        icon: Icons.search_rounded,
                        size: 52,
                        tooltip: 'Search songs',
                        onTap: () => _select(Section.music),
                      ),
                      const SizedBox(width: 10),
                      GlassOrb(
                        state: state,
                        icon: Icons.shuffle_rounded,
                        size: 52,
                        tooltip: 'Shuffle all',
                        onTap: state.songs.isEmpty
                            ? null
                            : () => state.player.playQueue(
                                [...state.songs]..shuffle(),
                                0,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Vertical glass navigation rail, right edge, drag to scrub.
            Positioned(
              right: 12,
              top: 0,
              bottom: 0,
              child: Center(
                child: _GlassRail(
                  state: state,
                  section: section,
                  expanded: _railExpanded,
                  onSelect: _select,
                  onExpand: _expandRail,
                ),
              ),
            ),
            // Wide glass wave-capsule player along the bottom, centred
            // with equal margins on both sides (Maximoff 1.0.1: it sat
            // left at ~half width, off-middle).
            if (current != null)
              Positioned(
                left: 16,
                right: 16,
                bottom: 18,
                child: _WaveCapsule(state: state),
              ),
          ],
        ),
      ),
    );
  }

  Widget _permission() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.library_music_rounded,
              color: Colors.white,
              size: 64,
            ),
            const SizedBox(height: 18),
            const Text(
              'Orbital needs your music',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Allow audio access to build your offline library. '
              'Nothing leaves your phone.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: state.requestAndScan,
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Allow access'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The rail: one tall liquid-glass capsule, icons stacked, the shader's
/// zoom lens gliding vertically to the selected section. Drag along it
/// to scrub through sections; long-press opens Studio (settings).
/// Adaptive (1.0.1): morphs down to a single glass button showing the
/// current section when collapsed (scroll/idle), tap expands it back.
class _GlassRail extends StatelessWidget {
  const _GlassRail({
    required this.state,
    required this.section,
    required this.expanded,
    required this.onSelect,
    required this.onExpand,
  });
  final AppState state;
  final Section section;
  final bool expanded;
  final ValueChanged<Section> onSelect;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final items = state.pill;
    final index = items.indexOf(section);
    const itemH = 62.0;
    const railW = 64.0;
    const buttonSize = 58.0;
    final fullHeight = itemH * items.length + 16;
    void scrub(double dy) {
      if (!expanded) return;
      final i = ((dy - 8) / itemH).floor().clamp(0, items.length - 1);
      onSelect(items[i]);
    }

    return GestureDetector(
      onTap: expanded ? null : onExpand,
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onSelect(Section.settings);
      },
      onVerticalDragUpdate: (d) => scrub(d.localPosition.dy),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: expanded ? 1.0 : 0.0),
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) {
          final width = lerpDouble(buttonSize, railW, t)!;
          final height = lerpDouble(buttonSize, fullHeight, t)!;
          return TweenAnimationBuilder<double>(
            tween: Tween(end: index < 0 ? 0.0 : index.toDouble()),
            duration: const Duration(milliseconds: 460),
            curve: Curves.easeOutBack,
            builder: (context, pos, _) {
              final lensY = lerpDouble(
                height / 2,
                8 + itemH * pos + itemH / 2,
                t,
              )!;
              return GlassSurface(
                radius: width / 2,
                style: state.glass,
                selectedCenter: Offset(width / 2, lensY),
                selectedSize: Size(
                  lerpDouble(44, railW - 12, t)!,
                  lerpDouble(44, itemH - 10, t)!,
                ),
                child: SizedBox(
                  width: width,
                  height: height,
                  child: ClipRect(
                    child: Stack(
                      children: [
                        // Collapsed: single glass button, current
                        // section's icon. Tap expands (see above).
                        Center(
                          child: Opacity(
                            opacity: (1 - t).clamp(0.0, 1.0),
                            child: Icon(
                              section.icon,
                              color: Colors.white,
                              size: 26,
                            ),
                          ),
                        ),
                        // Expanded: the full stacked rail.
                        Opacity(
                          opacity: t.clamp(0.0, 1.0),
                          child: IgnorePointer(
                            ignoring: t < 0.5,
                            child: OverflowBox(
                              maxHeight: fullHeight,
                              alignment: Alignment.center,
                              child: SizedBox(
                                width: railW,
                                height: fullHeight,
                                child: Column(
                                  children: [
                                    const SizedBox(height: 8),
                                    for (final s in items)
                                      SizedBox(
                                        height: itemH,
                                        child: InkWell(
                                          onTap: () => onSelect(s),
                                          borderRadius: BorderRadius.circular(
                                            railW / 2,
                                          ),
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                s.icon,
                                                color: s == section
                                                    ? Colors.white
                                                    : Colors.white70,
                                                size: 25,
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                s.label,
                                                style: TextStyle(
                                                  color: s == section
                                                      ? Colors.white
                                                      : Colors.white70,
                                                  fontSize: 10,
                                                  fontWeight: s == section
                                                      ? FontWeight.w900
                                                      : FontWeight.w500,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    const SizedBox(height: 8),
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
              );
            },
          );
        },
      ),
    );
  }
}

/// Bottom player: a wide liquid-glass capsule — artwork, title,
/// transport, and a progress line living inside the glass.
/// Swipe up to open the full player, sideways to skip.
class _WaveCapsule extends StatelessWidget {
  const _WaveCapsule({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final song = state.player.current!;
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () => openPlayer(context, state),
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -250) openPlayer(context, state);
      },
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -300) state.player.next();
        if (v > 300) state.player.previous();
      },
      child: GlassSurface(
        radius: 38,
        style: state.glass,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 8, 4),
              child: Row(
                children: [
                  Artwork(song: song, size: 54, radius: 27),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.65),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_previous_rounded,
                      color: Colors.white,
                      size: 30,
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
                          size: 30,
                        ),
                        onPressed: state.player.toggle,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.skip_next_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                    onPressed: state.player.next,
                  ),
                ],
              ),
            ),
            // Progress line inside the glass.
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 2, 22, 12),
              child: StreamBuilder<Duration>(
                stream: state.player.position,
                builder: (_, snap) {
                  final total = song.duration.inMilliseconds;
                  final frac = total == 0
                      ? 0.0
                      : ((snap.data ?? Duration.zero).inMilliseconds / total)
                            .clamp(0.0, 1.0);
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: frac,
                      minHeight: 5,
                      backgroundColor: Colors.white.withValues(alpha: 0.22),
                      color: scheme.primary,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
