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
      androidNotificationChannelName: 'EchoGlass playback',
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
              title: 'EchoGlass',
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

  AppState get state => widget.state;

  Widget _screen(Section s) => switch (s) {
    Section.home => HomeScreen(state: state),
    Section.music => MusicScreen(state: state),
    Section.albums => GroupScreen(state: state, byAlbum: true),
    Section.artists => GroupScreen(state: state, byAlbum: false),
    Section.playlists => PlaylistsScreen(state: state),
    Section.settings => SettingsScreen(state: state),
  };

  @override
  Widget build(BuildContext context) {
    if (!state.pill.contains(section)) section = state.pill.first;
    return Scaffold(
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
                      bottom: false,
                      child: state.loading
                          ? const Center(child: CircularProgressIndicator())
                          : !state.permission
                          ? _permission()
                          : AnimatedSwitcher(
                              duration: const Duration(milliseconds: 380),
                              switchInCurve: Curves.easeOutCubic,
                              transitionBuilder: (child, anim) =>
                                  FadeTransition(
                                    opacity: anim,
                                    child: ScaleTransition(
                                      scale: Tween(
                                        begin: 0.97,
                                        end: 1.0,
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
                  ],
                ),
              ),
            ),
            // Floating now-playing circle, bottom right.
            if (state.player.current != null)
              Positioned(
                right: 18,
                bottom: 108,
                child: _NowPlayingCircle(state: state),
              ),
            // One liquid-glass navigation pill, screen-centred.
            Positioned(
              left: 0,
              right: 0,
              bottom: 22,
              child: Center(
                child: _NavPill(
                  state: state,
                  section: section,
                  onSelect: (s) {
                    HapticFeedback.selectionClick();
                    setState(() => section = s);
                  },
                ),
              ),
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
              'EchoGlass needs your music',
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

class _NavPill extends StatelessWidget {
  const _NavPill({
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
    const itemW = 76.0;
    const pillH = 68.0;
    final width = itemW * items.length + 16;
    return GestureDetector(
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onSelect(Section.settings);
      },
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: index.toDouble()),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutBack,
        builder: (context, pos, _) {
          return GlassSurface(
            radius: pillH / 2,
            style: state.glass,
            selectedCenter: Offset(8 + itemW * pos + itemW / 2, pillH / 2),
            selectedSize: const Size(itemW - 8, pillH - 14),
            child: SizedBox(
              width: width,
              height: pillH,
              child: Row(
                children: [
                  const SizedBox(width: 8),
                  for (final s in items)
                    SizedBox(
                      width: itemW,
                      child: InkWell(
                        onTap: () => onSelect(s),
                        borderRadius: BorderRadius.circular(pillH / 2),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              s.icon,
                              color: s == section
                                  ? Colors.white
                                  : Colors.white70,
                              size: 24,
                            ),
                            Text(
                              s.label,
                              style: TextStyle(
                                color: s == section
                                    ? Colors.white
                                    : Colors.white70,
                                fontSize: 12,
                                fontWeight: s == section
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _NowPlayingCircle extends StatelessWidget {
  const _NowPlayingCircle({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final song = state.player.current!;
    return GestureDetector(
      onTap: () => openPlayer(context, state),
      child: GlassSurface(
        radius: 38,
        style: state.glass,
        child: SizedBox(
          width: 76,
          height: 76,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Artwork(song: song, size: 58, radius: 29),
              Positioned(
                right: 6,
                bottom: 6,
                child: StreamBuilder<bool>(
                  stream: state.player.playing,
                  builder: (_, snap) => Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: Icon(
                      (snap.data ?? false)
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 16,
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
}
