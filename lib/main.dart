import 'package:material_ui/material_ui.dart';
import 'package:just_audio/just_audio.dart';

import 'controller.dart';
import 'glass.dart';
import 'library_screen.dart';
import 'models.dart';
import 'player_screen.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController();
  await controller.init();
  runApp(EchoGlassApp(controller));
}

class EchoGlassApp extends StatelessWidget {
  final AppController c;
  const EchoGlassApp(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    return GlassScope(
      settings: c.glass,
      child: AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final accent = accentOf(c);
          final scheme = ColorScheme.dark(
            primary: accent,
            secondary: Pop.pink,
            tertiary: Pop.violet,
            surface: Colors.black,
            onSurface: Colors.white,
          );
          return MaterialApp(
            title: 'EchoGlass',
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: scheme,
              scaffoldBackgroundColor: Colors.black,
              canvasColor: Colors.black,
              textTheme: const TextTheme(
                displayLarge: TextStyle(
                    fontWeight: FontWeight.w900, letterSpacing: -0.6),
                headlineLarge: TextStyle(
                    fontWeight: FontWeight.w900, letterSpacing: -0.4),
                titleLarge: TextStyle(fontWeight: FontWeight.w800),
                bodyLarge: TextStyle(fontSize: 16.5),
              ),
              filledButtonTheme: FilledButtonThemeData(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999)),
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 15.5),
                ),
              ),
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.4)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999)),
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 15.5),
                ),
              ),
              chipTheme: ChipThemeData(
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                selectedColor: accent,
                labelStyle: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w700),
                secondaryLabelStyle: const TextStyle(
                    color: Colors.black, fontWeight: FontWeight.w800),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999)),
              ),
              sliderTheme: SliderThemeData(
                activeTrackColor: accent,
                thumbColor: Colors.white,
                inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                overlayColor: accent.withValues(alpha: 0.2),
              ),
              switchTheme: SwitchThemeData(
                thumbColor: WidgetStateProperty.resolveWith((s) =>
                    s.contains(WidgetState.selected)
                        ? Colors.black
                        : Colors.white70),
                trackColor: WidgetStateProperty.resolveWith((s) =>
                    s.contains(WidgetState.selected)
                        ? accent
                        : Colors.white24),
              ),
              snackBarTheme: SnackBarThemeData(
                backgroundColor: const Color(0xFF1B1B24),
                contentTextStyle: const TextStyle(color: Colors.white),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18)),
                behavior: SnackBarBehavior.floating,
              ),
            ),
            home: Shell(c),
          );
        },
      ),
    );
  }
}

/// Responsive shell: phones get library + glass mini-player; tablets and
/// foldables (wide) get a two-pane library + now-playing layout.
class Shell extends StatelessWidget {
  final AppController c;
  const Shell(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 900;
        if (wide) {
          return Row(
            children: [
              Expanded(flex: 5, child: LibraryScreen(c)),
              Container(width: 1, color: Colors.white.withValues(alpha: 0.12)),
              Expanded(flex: 4, child: NowPlayingScreen(c, embedded: true)),
            ],
          );
        }
        return Stack(
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 86),
              child: SizedBox.expand(),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 86),
              child: LibraryScreen(c),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: MiniPlayer(c),
            ),
          ],
        );
      },
    );
  }
}

class MiniPlayer extends StatelessWidget {
  final AppController c;
  const MiniPlayer(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final song = c.current;
        final accent = accentOf(c);
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Glass(
              radius: 26,
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => NowPlayingScreen(c)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (song != null)
                        Artwork(c, song, size: 50, radius: 15)
                      else
                        Container(
                          width: 50,
                          height: 50,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(15),
                            gradient:
                                LinearGradient(colors: [accent, Pop.pink]),
                          ),
                          child: const Icon(Icons.music_note_rounded,
                              color: Colors.white),
                        ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(song?.title ?? 'EchoGlass',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800)),
                            Text(
                                song == null
                                    ? 'Tap to open player • demo inside'
                                    : '${song.artist} • ${song.album}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color:
                                        Colors.white.withValues(alpha: 0.7),
                                    fontSize: 13)),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.lyrics_rounded,
                            color: Colors.white),
                        tooltip: 'Lyrics',
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => LyricsScreen(c)),
                        ),
                      ),
                      StreamBuilder<PlayerState>(
                        stream: c.player.playerStateStream,
                        builder: (context, snap) => IconButton(
                          icon: Icon(
                            (snap.data?.playing ?? false)
                                ? Icons.pause_circle_filled_rounded
                                : Icons.play_circle_filled_rounded,
                            color: accent,
                            size: 44,
                          ),
                          onPressed: () {
                            if (song == null) {
                              c.playQueue([demoSong], 0);
                            } else {
                              c.togglePlay();
                            }
                          },
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.skip_next_rounded,
                            color: Colors.white, size: 30),
                        onPressed: song == null ? null : c.next,
                      ),
                    ],
                  ),
                  if (song != null)
                    StreamBuilder<Duration>(
                      stream: c.player.createPositionStream(
                          minPeriod: const Duration(milliseconds: 200)),
                      builder: (context, snap) {
                        final dur = c.player.duration ?? song.duration;
                        final pos = snap.data ?? c.player.position;
                        final f = dur.inMilliseconds <= 0
                            ? 0.0
                            : (pos.inMilliseconds / dur.inMilliseconds)
                                .clamp(0.0, 1.0);
                        return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: f,
                              minHeight: 4,
                              backgroundColor:
                                  Colors.white.withValues(alpha: 0.18),
                              valueColor: AlwaysStoppedAnimation(accent),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
