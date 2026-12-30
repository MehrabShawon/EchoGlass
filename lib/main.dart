import 'dart:async';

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

class EchoGlassApp extends StatefulWidget {
  const EchoGlassApp({
    super.key,
    required this.state,
    this.initialSection = Section.home,
  });
  final AppState state;
  final Section initialSection;
  @override
  State<EchoGlassApp> createState() => _EchoGlassAppState();
}

class _EchoGlassAppState extends State<EchoGlassApp>
    with WidgetsBindingObserver {
  AppState get state => widget.state;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    if (state.appearanceMode == AppearanceMode.system) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state, state.player]),
      builder: (context, _) {
        // Per-song theme: seed colour animates, whole app morphs.
        return TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: state.seed),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeInOut,
          builder: (context, seed, _) {
            final scheme = ColorScheme.fromSeed(
              seedColor: seed ?? state.seed,
              brightness: state.resolvedBrightness,
            ).copyWith(
              primary: AppState.contrastAccent(seed ?? state.seed, state.isLight),
            );
            return MaterialApp(
              title: 'Orbital',
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                useMaterial3: true,
                colorScheme: scheme,
                scaffoldBackgroundColor: state.isLight
                    ? const Color(0xFFEAF0F7)
                    : const Color(0xFF0B0D14),
                extensions: [state.tokens],
                sliderTheme: SliderThemeData(
                  activeTrackColor: scheme.primary,
                  inactiveTrackColor: state.tokens.fg.withValues(alpha: 0.24),
                  thumbColor: state.tokens.fg,
                ),
              ),
              home: Shell(state: state, initialSection: widget.initialSection),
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
  Section _previous = Section.home;

  // Double-back-to-exit on home (1.0.5): first press shows a
  // glass toast, second within 2s exits.
  DateTime? _lastBackAt;
  bool _exitHint = false;
  Timer? _exitHintTimer;

  @override
  void dispose() {
    _exitHintTimer?.cancel();
    super.dispose();
  }

  void _onBack() {
    if (section != Section.home) {
      _exitHintTimer?.cancel();
      setState(() => _exitHint = false);
      _select(Section.home);
      return;
    }
    final now = DateTime.now();
    if (_lastBackAt != null &&
        now.difference(_lastBackAt!) <= const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackAt = now;
    setState(() => _exitHint = true);
    _exitHintTimer?.cancel();
    _exitHintTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _exitHint = false);
    });
  }

  // Rail (Maximoff 1.0.3): NOT adaptive. It always floats on the
  // right edge overlaying the content; everything underneath is
  // positioned full width, no reserved rail padding, no collapse
  // on scroll/idle. Only the capsule itself takes touches.
  AppState get state => widget.state;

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
    if (s == section) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (section != Section.settings) _previous = section;
      section = s;
    });
  }

  // Studio orb toggles (1.0.6): in Studio it returns to the
  // previous section (home if none), elsewhere it opens Studio.
  void _toggleStudio() {
    if (section == Section.settings) {
      _select(_previous == Section.settings ? Section.home : _previous);
    } else {
      _select(Section.settings);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Studio is ALWAYS reachable (header orb + rail long-press),
    // even when nav customization removed it from the rail —
    // hiding it must never lock the user out of settings. Home
    // gets the same guarantee: Android back always lands there
    // (1.0.5), even if Orbit was removed from the rail.
    if (section != Section.settings &&
        section != Section.home &&
        !state.pill.contains(section)) {
      section = state.pill.first;
    }
    final current = state.player.current;
    // Back handling (1.0.5): sections are state, not routes, so
    // without this Android back at the root exited the app from
    // any tab. Player/sheets/dialogs/detail pages are real
    // routes above this one and pop first as usual; only when
    // nothing is above the shell does this run — non-home goes
    // home, home needs a second press within 2s to exit.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        body: GlassBackdrop(
          captureKey: Object.hash(
            state.background,
            state.seed,
            current?.artist,
          ),
          child: Stack(
            children: [
              // Capture ONLY the backdrop shapes (1.0.6): content
              // moves, shapes don't — glass can never show a stale
              // slice of scrolled/animated content again.
              Positioned.fill(
                child: GlassCaptureArea(
                  child: OrbitalBackdrop(
                    seed: state.seed,
                    visual: state.background,
                    word: current?.artist ?? 'Orbital',
                  ),
                ),
              ),
              Positioned.fill(
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    // Full width underneath the floating rail:
                    // no right-side reserve at all (1.0.3).
                    padding: const EdgeInsets.only(top: 74),
                    child: state.loading
                        ? Center(child: CircularProgressIndicator())
                        : !state.permission
                        ? _permission()
                        : AnimatedSwitcher(
                            duration: const Duration(milliseconds: 420),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, anim) => FadeTransition(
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
                                Text(
                                  'Orbital',
                                  style: TextStyle(
                                    color: context.fg,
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
                        // Studio orb only (1.0.5): the old search orb
                        // just jumped to Songs, where the search
                        // field already lives — a duplicate.
                        GlassOrb(
                          state: state,
                          icon: Icons.tune_rounded,
                          size: 52,
                          tooltip: 'Studio',
                          active: section == Section.settings,
                          onTap: _toggleStudio,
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
                    onSelect: _select,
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
              // Glass toast: first back press on home.
              if (_exitHint)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: current != null ? 118 : 28,
                  child: Center(
                    child: GlassSurface(
                      radius: 24,
                      style: state.glass,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Text(
                          'Press back again to close',
                          style: TextStyle(
                            color: context.fg,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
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
  }

  Widget _permission() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.library_music_rounded, color: context.fg, size: 64),
            const SizedBox(height: 18),
            Text(
              'Orbital needs your music',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.fg,
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Allow audio access to build your offline library. '
              'Nothing leaves your phone.',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.sub),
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

/// The rail: one tall liquid-glass capsule floating on the right
/// edge, icons stacked, the shader's zoom lens gliding vertically
/// to the selected section. Drag along it to scrub through
/// sections; long-press opens Studio (settings). Always present,
/// overlaying full-width content (Maximoff 1.0.3) — no adaptive
/// collapse. Only the capsule itself intercepts touches.
class _GlassRail extends StatelessWidget {
  const _GlassRail({
    required this.state,
    required this.section,
    required this.onSelect,
  });
  final AppState state;
  final Section section;
  final ValueChanged<Section> onSelect;

  @override
  Widget build(BuildContext context) {
    final items = state.pill;
    final index = items.indexOf(section);
    const itemH = 62.0;
    const railW = 64.0;
    // Lens symmetry (1.0.5): the 52px lens circle sits 6px from
    // every pill edge at the end items, concentric with the pill
    // ends (arc centre 32px from each end). That fixes the end
    // padding at 32 - itemH/2 = 1px; the old 8px padding put the
    // lens 13px from the end but 6px from the sides.
    const pad = railW / 2 - itemH / 2;
    final fullHeight = itemH * items.length + pad * 2;
    void scrub(double dy) {
      final i = ((dy - pad) / itemH).floor().clamp(0, items.length - 1);
      onSelect(items[i]);
    }

    return GestureDetector(
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onSelect(Section.settings);
      },
      onVerticalDragUpdate: (d) => scrub(d.localPosition.dy),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: index < 0 ? 0.0 : index.toDouble()),
        duration: const Duration(milliseconds: 460),
        curve: Curves.easeOutBack,
        builder: (context, pos, _) {
          return GlassSurface(
            radius: railW / 2,
            style: state.glass,
            selectedCenter: Offset(railW / 2, pad + itemH * pos + itemH / 2),
            selectedSize: const Size(railW - 12, railW - 12),
            child: SizedBox(
              width: railW,
              height: fullHeight,
              child: Column(
                children: [
                  const SizedBox(height: pad),
                  for (final s in items)
                    SizedBox(
                      height: itemH,
                      child: InkWell(
                        onTap: () => onSelect(s),
                        borderRadius: BorderRadius.circular(railW / 2),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              s.icon,
                              color: s == section ? context.fg : context.sub,
                              size: 25,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              s.label,
                              style: TextStyle(
                                color: s == section ? context.fg : context.sub,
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
                  const SizedBox(height: pad),
                ],
              ),
            ),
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
        // More rounded (full pill) + deep navy tint (1.0.6):
        // the capsule's blue was reading bright royal, Maximoff
        // wants dark blue.
        radius: 44,
        style: state.navyGlass,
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
                          style: TextStyle(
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
                    icon: Icon(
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
                    icon: Icon(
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
