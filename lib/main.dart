import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'app.dart';
import 'glass.dart';
import 'motion.dart';
import 'player.dart';
import 'screens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await preloadGlass();
  // Audio focus: proper music session so calls/navigation duck
  // or pause us, other players pause us, and unplugging
  // headphones (becoming noisy) pauses instead of blasting the
  // speaker. just_audio's interruption handling does the work;
  // this makes the session attributes explicit, not default.
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.music());
  final equalizer = AndroidEqualizer();
  final loudness = AndroidLoudnessEnhancer();
  final player = AudioPlayer(
    handleInterruptions: true,
    androidApplyAudioAttributes: true,
    audioPipeline: AudioPipeline(androidAudioEffects: [loudness, equalizer]),
  );
  await loadAndroidSdkInt();
  final handler = await AudioService.init(
    builder: () => EchoAudioHandler(player),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.shawon.echoglass.playback',
      androidNotificationChannelName: 'Orbital playback',
      androidNotificationChannelDescription:
          'Playback controls for the current song',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      androidResumeOnClick: true,
      androidNotificationClickStartsActivity: true,
      // Alpha-only silhouette; the default full-colour launcher
      // icon renders as a tinted blob in the status bar.
      androidNotificationIcon: 'drawable/ic_notification',
    ),
  );
  final controller = PlayerController(
    handler,
    equalizer: equalizer,
    loudness: loudness,
  )..listenIndex();
  final state = AppState(controller);
  try {
    await state.init();
  } catch (_) {
    // A headless start (widget/headset after process death)
    // must still reach runApp, or opening the app later on
    // the cached engine shows a blank screen.
  }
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
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.resumed) state.onResumed();
    // Backgrounded/detached: the process may be killed before
    // the next 5-second position tick, so persist the exact
    // resume point (and widget state) now.
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.inactive ||
        lifecycle == AppLifecycleState.detached) {
      state.saveResumeNow();
    }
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
          duration: motionDuration(context, const Duration(milliseconds: 900)),
          curve: Curves.easeInOut,
          builder: (context, seed, _) {
            final accent = AppState.contrastAccent(
              seed ?? state.seed,
              state.isLight,
            );
            final tokens = state.tokens;
            final sheet = state.sheetColor;
            // Everything Material paints by default (dialogs,
            // sheets, snackbars, switches, text fields, buttons)
            // must follow the active background + tokens, not the
            // raw seed scheme: sunset dialogs were blue-grey,
            // snackbars seed-tinted, onPrimary matched a primary
            // colour that is never actually painted.
            final scheme =
                ColorScheme.fromSeed(
                  seedColor: seed ?? state.seed,
                  brightness: state.resolvedBrightness,
                ).copyWith(
                  primary: accent,
                  onPrimary: AppState.onAccent(accent),
                  surface: sheet,
                  onSurface: tokens.fg,
                  surfaceContainerLow: sheet,
                  surfaceContainer: sheet,
                  surfaceContainerHigh: sheet,
                  surfaceContainerHighest: sheet,
                  onSurfaceVariant: tokens.sub,
                  outline: tokens.sub.withValues(alpha: 0.55),
                  outlineVariant: tokens.sub.withValues(alpha: 0.30),
                );
            return MaterialApp(
              title: 'Orbital',
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                useMaterial3: true,
                colorScheme: scheme,
                scaffoldBackgroundColor: state.baseColor,
                extensions: [state.tokens],
                iconTheme: IconThemeData(color: tokens.fg),
                dividerTheme: DividerThemeData(
                  color: tokens.fg.withValues(alpha: 0.18),
                ),
                progressIndicatorTheme: ProgressIndicatorThemeData(
                  color: accent,
                  linearTrackColor: tokens.fg.withValues(alpha: 0.20),
                ),
                sliderTheme: SliderThemeData(
                  activeTrackColor: accent,
                  inactiveTrackColor: tokens.fg.withValues(alpha: 0.32),
                  thumbColor: tokens.fg,
                  overlayColor: accent.withValues(alpha: 0.20),
                  valueIndicatorColor: sheet,
                  valueIndicatorTextStyle: TextStyle(color: tokens.fg),
                ),
                switchTheme: SwitchThemeData(
                  thumbColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? AppState.onAccent(accent)
                        : tokens.sub,
                  ),
                  trackColor: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? accent
                        : tokens.fg.withValues(alpha: 0.18),
                  ),
                  trackOutlineColor: WidgetStateProperty.all(
                    Colors.transparent,
                  ),
                ),
                filledButtonTheme: FilledButtonThemeData(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: accent,
                    foregroundColor: AppState.onAccent(accent),
                    disabledBackgroundColor: tokens.fg.withValues(alpha: 0.16),
                    disabledForegroundColor: tokens.sub,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                outlinedButtonTheme: OutlinedButtonThemeData(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: tokens.fg,
                    side: BorderSide(color: tokens.fg.withValues(alpha: 0.40)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                textButtonTheme: TextButtonThemeData(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: accent,
                    textStyle: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                inputDecorationTheme: InputDecorationTheme(
                  labelStyle: TextStyle(color: tokens.sub),
                  hintStyle: TextStyle(color: tokens.sub),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(
                      color: tokens.sub.withValues(alpha: 0.55),
                    ),
                  ),
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: accent, width: 2),
                  ),
                ),
                textSelectionTheme: TextSelectionThemeData(
                  cursorColor: accent,
                  selectionColor: accent.withValues(alpha: 0.35),
                  selectionHandleColor: accent,
                ),
                listTileTheme: ListTileThemeData(
                  minTileHeight: 56,
                  iconColor: tokens.fg,
                  textColor: tokens.fg,
                  subtitleTextStyle: TextStyle(color: tokens.sub),
                ),
                dialogTheme: DialogThemeData(
                  backgroundColor: sheet,
                  surfaceTintColor: Colors.transparent,
                  titleTextStyle: TextStyle(
                    color: tokens.fg,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                  contentTextStyle: TextStyle(color: tokens.sub, height: 1.4),
                  shape: ContinuousRectangleBorder(
                    borderRadius: BorderRadius.circular(64),
                  ),
                ),
                bottomSheetTheme: BottomSheetThemeData(
                  backgroundColor: sheet,
                  surfaceTintColor: Colors.transparent,
                  shape: const ContinuousRectangleBorder(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(72),
                    ),
                  ),
                ),
                snackBarTheme: SnackBarThemeData(
                  backgroundColor: sheet,
                  contentTextStyle: TextStyle(
                    color: tokens.fg,
                    fontWeight: FontWeight.w700,
                  ),
                  actionTextColor: accent,
                  behavior: SnackBarBehavior.floating,
                  // Clear the bottom player capsule.
                  // Capsule top sits 105px from the bottom
                  // (18 margin + 87 tall); clear it with a gap.
                  // No nav-inset term here: Scaffold's layout
                  // already lifts a floating snackbar by
                  // viewPadding.bottom, matching the capsule's
                  // own inset shift (adding it here rose the
                  // snackbar by twice the inset — Pass 19 test).
                  insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 113),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide(color: tokens.fg.withValues(alpha: 0.16)),
                  ),
                ),
              ),
              // Cap extreme text scaling so glass rows/capsule
              // never overflow; 1.6x honours Android large text
              // (was 1.3x, which silently shrank it back).
              builder: (context, child) {
                final mq = MediaQuery.of(context);
                return MediaQuery(
                  data: mq.copyWith(
                    textScaler: mq.textScaler.clamp(
                      minScaleFactor: 0.85,
                      maxScaleFactor: 1.6,
                    ),
                  ),
                  child: AnnotatedRegion<SystemUiOverlayStyle>(
                    value: SystemUiOverlayStyle(
                      statusBarColor: Colors.transparent,
                      statusBarIconBrightness: state.isLight
                          ? Brightness.dark
                          : Brightness.light,
                      systemNavigationBarColor: state.baseColor,
                      systemNavigationBarIconBrightness: state.isLight
                          ? Brightness.dark
                          : Brightness.light,
                    ),
                    child: child!,
                  ),
                );
              },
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
    // System navigation inset: with 3-button navigation the
    // bar overlays the bottom 48px or so, and the capsule
    // (bottom: 18) sat underneath it. Everything anchored to
    // the capsule — toast, rail reserve, list clearance —
    // shifts up by the same inset so their relative geometry
    // is preserved. Gesture nav reports 0 here, so that
    // geometry is unchanged.
    final navInset = MediaQuery.viewPaddingOf(context).bottom;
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
          living: !state.background.isSolid,
          captureKey: Object.hash(
            state.background,
            state.seed,
            current?.artist,
            section,
          ),
          child: Stack(
            children: [
              // Capture ONLY the backdrop shapes (1.0.6): content
              // moves, shapes don't — glass can never show a stale
              // slice of scrolled/animated content again.
              Positioned.fill(
                child: GlassCaptureArea(
                  child: StreamBuilder<bool>(
                    stream: state.player.playing,
                    builder: (_, snap) => OrbitalBackdrop(
                      seed: state.seed,
                      visual: state.background,
                      word: current?.artist ?? 'Orbital',
                      section: section,
                      playing: snap.data ?? false,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  sortKey: const OrdinalSortKey(2, name: 'shell'),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      // Full width underneath the floating rail:
                      // no right-side reserve at all (1.0.3).
                      padding: const EdgeInsets.only(top: 74),
                      child: state.loading
                          ? Center(
                              child: GlassSurface(
                                radius: 32,
                                style: state.glass,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 24,
                                    vertical: 18,
                                  ),
                                  // Loose Flexible: the card still
                                  // shrink-wraps around the label
                                  // when it fits, but on narrow
                                  // screens / large text the label
                                  // ellipsizes instead of
                                  // overflowing the row.
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ExcludeSemantics(
                                        child: SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.5,
                                            color: context.fg,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Flexible(
                                        fit: FlexFit.loose,
                                        child: Text(
                                          'Building your library…',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: context.fg,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          : !state.permission
                          ? _permission()
                          : AnimatedSwitcher(
                              duration: motionDuration(
                                context,
                                const Duration(milliseconds: 420),
                              ),
                              switchInCurve: Curves.easeOutBack,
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
              ),
              // Floating glass header: wordmark capsule + action orbs.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  sortKey: const OrdinalSortKey(1, name: 'shell'),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: Row(
                        children: [
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: GlassSurface(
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
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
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
                            ),
                          ),
                          const Spacer(),
                          // Studio orb only (1.0.5): the old search orb
                          // just jumped to Songs, where the search
                          // field already lives — a duplicate.
                          GlassOrb(
                            key: const ValueKey('studio-orb'),
                            state: state,
                            icon: Icons.settings_rounded,
                            iconWidget: (size, color) =>
                                SymmetricalTuneIcon(size: size, color: color),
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
              ),
              // Vertical glass navigation rail, right edge, drag to scrub.
              Positioned(
                right: 16,
                top: 0,
                // Centre the rail in the space above the nav
                // bar, not the full screen: combined with the
                // reserve below, the rail's bottom edge rises
                // by the full inset, matching the capsule.
                bottom: navInset,
                child: Semantics(
                  container: true,
                  explicitChildNodes: true,
                  sortKey: const OrdinalSortKey(3, name: 'shell'),
                  child: Center(
                    child: KeyedSubtree(
                      key: const ValueKey('glass-rail'),
                      child: _GlassRail(
                      state: state,
                      section: section,
                      onSelect: _select,
                      // Fit between header and capsule on short
                      // screens instead of overlapping both.
                      maxHeight:
                          MediaQuery.sizeOf(context).height -
                          (current != null ? 226 : 160) -
                          navInset,
                      ),
                    ),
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
                  bottom: 18 + navInset,
                  child: Semantics(
                    container: true,
                    explicitChildNodes: true,
                    sortKey: const OrdinalSortKey(4, name: 'shell'),
                    child: _WaveCapsule(state: state),
                  ),
                ),
              // Glass toast: first back press on home.
              if (_exitHint)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: (current != null ? 118 : 28) + navInset,
                  child: Center(
                    child: GlassSurface(
                      radius: 24,
                      style: state.glass,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Semantics(
                          liveRegion: true,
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
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _permission() {
    final denied = state.permissionRequested && !state.permission;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 84, 24),
        child: GlassSurface(
          radius: 40,
          style: state.glass,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
            // Scrollable: the card overflowed by 164px in
            // landscape, cutting off the Allow button.
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.library_music_rounded,
                    color: context.fg,
                    size: 56,
                  ),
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
                    denied
                        ? 'Access was not granted. Tap below to try '
                              'again — if no prompt appears, allow '
                              'Music and audio for Orbital in system '
                              'Settings, then come back.'
                        : 'Allow audio access to build your offline '
                              'library. Nothing leaves your phone.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.sub, height: 1.4),
                  ),
                  const SizedBox(height: 18),
                  for (final line in const [
                    'Liquid glass that bends with every song',
                    'Letter-synced lyrics, tap a word to jump',
                    'No account, no streaming, no tracking',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_circle_rounded,
                            size: 18,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              line,
                              style: TextStyle(
                                color: context.fg,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: state.requestAndScan,
                    icon: const Icon(Icons.lock_open_rounded),
                    label: Text(denied ? 'Try again' : 'Allow access'),
                  ),
                  if (denied) ...[
                    const SizedBox(height: 6),
                    TextButton.icon(
                      onPressed: openAppSettings,
                      icon: const Icon(Icons.settings_rounded, size: 18),
                      label: const Text('Open system Settings'),
                    ),
                  ],
                ],
              ),
            ),
          ),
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
    required this.maxHeight,
  });
  final AppState state;
  final Section section;
  final ValueChanged<Section> onSelect;

  /// Height available between header and capsule. On short
  /// screens (landscape/split) the full-size rail overlapped the
  /// studio orb and the player capsule, blocking their taps.
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final items = state.pill;
    final index = items.indexOf(section);
    // 1.0.11 rail redesign: wider pill, taller items, lens
    // inset evenly — the 64px rail cramped icon+label inside
    // a 52px lens blob with shapes bleeding through.
    const railW = 72.0;
    // Total height is itemH*(n-1)+railW (end padding formula
    // below); solve for the item height that fits maxHeight.
    // No 34px floor: the floor made fullHeight exceed
    // maxHeight on short screens, so the centred rail
    // overlapped the header/capsule it was meant to clear.
    // Below ~34 the rail is icon-only and the icon shrinks
    // with the item (see _RailItem) instead of overflowing.
    final available = maxHeight.clamp(0.0, double.infinity);
    final perItemCap = items.isEmpty ? 68.0 : available / items.length;
    final itemH =
        (items.length < 2 ? 68.0 : (available - railW) / (items.length - 1))
            .clamp(0.0, perItemCap < 68.0 ? perItemCap : 68.0);
    final showLabels = itemH >= 44;
    // Lens symmetry (1.0.5): the 52px lens circle sits 6px from
    // every pill edge at the end items, concentric with the pill
    // ends (arc centre 32px from each end). That fixes the end
    // padding at 32 - itemH/2 = 1px; the old 8px padding put the
    // lens 13px from the end but 6px from the sides. The clamp
    // only bites when maxHeight < railW (degenerate split
    // screen), where the symmetric padding alone would exceed
    // the available height.
    final pad = (railW / 2 - itemH / 2).clamp(
      0.0,
      ((available - itemH * items.length) / 2).clamp(0.0, double.infinity),
    );
    final fullHeight = itemH * items.length + pad * 2;
    void scrub(double dy) {
      if (itemH <= 0 || items.isEmpty) return;
      final i = ((dy - pad) / itemH).floor().clamp(0, items.length - 1);
      onSelect(items[i]);
    }

    return GestureDetector(
      // Scrub/long-press are shortcuts; the labelled rail items
      // (and header Studio orb) are the accessible route. Without
      // this the detector adds an unlabelled full-height node.
      excludeFromSemantics: true,
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onSelect(Section.settings);
      },
      onVerticalDragUpdate: (d) => scrub(d.localPosition.dy),
      child: ButterSpring(
        target: index < 0 ? 0.0 : index.toDouble(),
        spring: Butter.glide,
        builder: (context, pos, _) {
          // Lens stretches while travelling, settles round:
          // LiquidDroid morph feel. Clamp pos so overshoot
          // never pushes the lens past the rail ends.
          final clamped = pos.clamp(0.0, (items.length - 1).toDouble());
          final travel = (index - pos).abs().clamp(0.0, 2.0);
          final stretch = 1 + travel * 0.22;
          return GlassSurface(
            radius: railW / 2,
            style: state.railGlass,
            shadow: false,
            // No lens when the current section is not on the
            // rail (index < 0): parking it on the first item
            // falsely marked that section as selected.
            selectedCenter: index < 0
                ? null
                : Offset(railW / 2, pad + itemH * clamped + itemH / 2),
            selectedSize: index < 0
                ? null
                : Size(
                    (railW - 16) / stretch,
                    ((itemH - 12) * stretch).clamp(0.0, railW - 8),
                  ),
            child: SizedBox(
              width: railW,
              height: fullHeight,
              child: Column(
                children: [
                  SizedBox(height: pad),
                  for (final s in items)
                    _RailItem(
                      section: s,
                      selected: s == section,
                      height: itemH,
                      showLabel: showLabels,
                      onTap: () => onSelect(s),
                    ),
                  SizedBox(height: pad),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// One rail item. Same labelled-button semantics and keyboard
/// focus ring as A11yButton, but without its 48dp minimum:
/// on short screens the rail item height itself is the budget
/// (icon-only, shrinking with the item), and forcing 48 would
/// overflow the rail column. Enter/Space activate when focused.
class _RailItem extends StatefulWidget {
  const _RailItem({
    required this.section,
    required this.selected,
    required this.height,
    required this.showLabel,
    required this.onTap,
  });
  final Section section;
  final bool selected;
  final double height;
  final bool showLabel;
  final VoidCallback onTap;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.section;
    return SizedBox(
      height: widget.height,
      child: Semantics(
        container: true,
        button: true,
        selected: widget.selected,
        label: s.label,
        onTap: widget.onTap,
        child: ExcludeSemantics(
          child: FocusableActionDetector(
            onShowFocusHighlight: (v) => setState(() => _focused = v),
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
            },
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  widget.onTap();
                  return null;
                },
              ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (s == Section.settings)
                        SymmetricalTuneIcon(
                          size: widget.showLabel
                              ? 25
                              : widget.height.clamp(0.0, 22.0),
                          color: widget.selected
                              ? Theme.of(context).colorScheme.primary
                              : context.sub,
                        )
                      else
                        Icon(
                          s.icon,
                          color: widget.selected
                              ? Theme.of(context).colorScheme.primary
                              : context.sub,
                          // Icon-only items can now be shorter
                          // than 22 on very short screens; shrink
                          // the icon rather than overflow the item.
                          size: widget.showLabel
                              ? 25
                              : widget.height.clamp(0.0, 22.0),
                        ),
                      if (widget.showLabel) const SizedBox(height: 2),
                      if (widget.showLabel)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            s.label,
                            maxLines: 1,
                            style: TextStyle(
                              color: widget.selected
                                  ? Theme.of(context).colorScheme.primary
                                  : context.sub,
                              fontSize: 10.5,
                              fontWeight: widget.selected
                                  ? FontWeight.w900
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (_focused)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(32),
                            border: Border.all(color: context.fg, width: 2.5),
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
    return GestureDetector(
      excludeFromSemantics: true,
      onTap: () => openPlayer(context, state),
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -250) openPlayer(context, state);
      },
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -300) state.player.next();
        if (v > 300) state.player.previous();
      },
      child: PressSquish(
          squish: 0.985,
          child: GlassSurface(
        // More rounded (full pill) + deep navy tint (1.0.6):
        // the capsule's blue was reading bright royal, Maximoff
        // wants dark blue.
        radius: 44,
        // 1.0.11: deep theme colour per background (fixed
        // navy fought Sunset/Aurora/Mono theming).
        style: state.capsuleGlass,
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
                    child: A11yButton(
                      label:
                          'Now playing: ${song.title} by ${song.artist}. '
                          'Open player',
                      radius: 20,
                      ringColor: Colors.white,
                      onTap: () => openPlayer(context, state),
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
                              color: Colors.white.withValues(alpha: 0.80),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Tooltip(
                    message: 'Previous track',
                    child: A11yButton(
                      label: 'Previous track',
                      radius: 24,
                      ringColor: Colors.white,
                      onTap: state.player.previous,
                      child: const SizedBox(
                        width: 48,
                        height: 48,
                        child: Icon(
                          Icons.skip_previous_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                    ),
                  ),
                  // Glass play orb (1.0.10), not a flat solid disc.
                  StreamBuilder<bool>(
                    stream: state.player.playing,
                    builder: (_, snap) => GlassOrb(
                      state: state,
                      style: state.capsuleGlass,
                      foreground: Colors.white,
                      icon: (snap.data ?? false)
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 52,
                      iconSize: 30,
                      tooltip: (snap.data ?? false) ? 'Pause' : 'Play',
                      onTap: state.player.toggle,
                    ),
                  ),
                  Tooltip(
                    message: 'Next track',
                    child: A11yButton(
                      label: 'Next track',
                      radius: 24,
                      ringColor: Colors.white,
                      onTap: state.player.next,
                      child: const SizedBox(
                        width: 48,
                        height: 48,
                        child: Icon(
                          Icons.skip_next_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                    ),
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
                  // Decoder duration wins: MediaStore can report
                  // 0, which pinned the progress line at empty.
                  final realDur = state.player.player.duration;
                  final total = (realDur != null && realDur > Duration.zero)
                      ? realDur.inMilliseconds
                      : song.duration.inMilliseconds;
                  final frac = total == 0
                      ? 0.0
                      : ((snap.data ?? Duration.zero).inMilliseconds / total)
                            .clamp(0.0, 1.0);
                  return Semantics(
                    container: true,
                    label: 'Playback progress',
                    value: '${(frac * 100).round()} percent',
                    child: ExcludeSemantics(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: frac,
                          minHeight: 5,
                          backgroundColor: Colors.white.withValues(alpha: 0.30),
                          // Capsule is deep theme glass in every
                          // background; progress takes the
                          // dark-surface accent of the theme.
                          color: AppState.contrastAccent(state.seed, false),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}
