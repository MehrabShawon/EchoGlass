import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'glass.dart';
import 'library_screen.dart';
import 'player_screen.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw behind the navigation bar so no black strip shows at the bottom.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );
  final controller = AppController();
  await controller.init();
  await preloadLensProgram();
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
          final scheme = c.scheme;
          final accent = scheme.primary;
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
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.6,
                ),
                headlineLarge: TextStyle(
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.4,
                ),
                titleLarge: TextStyle(fontWeight: FontWeight.w800),
                bodyLarge: TextStyle(fontSize: 16.5),
              ),
              filledButtonTheme: FilledButtonThemeData(
                style: FilledButton.styleFrom(
                  backgroundColor: scheme.primary,
                  foregroundColor: scheme.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15.5,
                  ),
                ),
              ),
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: OutlinedButton.styleFrom(
                  foregroundColor: scheme.onSurface,
                  side: BorderSide(color: scheme.outline),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 14,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                  textStyle: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15.5,
                  ),
                ),
              ),
              chipTheme: ChipThemeData(
                backgroundColor: scheme.primary.withValues(alpha: 0.14),
                selectedColor: scheme.secondaryContainer,
                labelStyle: TextStyle(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w700,
                ),
                secondaryLabelStyle: TextStyle(
                  color: scheme.onSecondaryContainer,
                  fontWeight: FontWeight.w800,
                ),
                side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              sliderTheme: SliderThemeData(
                activeTrackColor: accent,
                thumbColor: scheme.primary,
                inactiveTrackColor: scheme.surfaceContainerHighest,
                overlayColor: accent.withValues(alpha: 0.2),
              ),
              switchTheme: SwitchThemeData(
                thumbColor: WidgetStateProperty.resolveWith(
                  (s) => s.contains(WidgetState.selected)
                      ? scheme.onPrimary
                      : scheme.outline,
                ),
                trackColor: WidgetStateProperty.resolveWith(
                  (s) => s.contains(WidgetState.selected)
                      ? scheme.primary
                      : scheme.surfaceContainerHighest,
                ),
              ),
              snackBarTheme: SnackBarThemeData(
                backgroundColor: scheme.inverseSurface,
                contentTextStyle: TextStyle(color: scheme.onInverseSurface),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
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

/// Responsive shell: phones get library + glass nav pill + now-playing
/// circle; tablets/foldables (wide) get two-pane library + player.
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
              Expanded(
                flex: 5,
                child: LibraryScreen(c, showNowPlayingCircle: false),
              ),
              Container(width: 1, color: Colors.white.withValues(alpha: 0.12)),
              Expanded(flex: 4, child: NowPlayingScreen(c, embedded: true)),
            ],
          );
        }
        return AnimatedBuilder(
          animation: c,
          builder: (context, _) => Stack(
            children: [
              // Full-screen backdrop incl. behind the floating pill and
              // navigation bar — no black bottom border.
              Positioned.fill(
                child: GlowBackdrop(song: c.current, accent: accentOf(c)),
              ),
              // Library scrolls full-height BEHIND the floating nav
              // pill + now-playing circle (lists carry bottom padding)
              // so content refracts through the glass; no solid strip
              // behind either.
              LibraryScreen(c, showBackdrop: false),
            ],
          ),
        );
      },
    );
  }
}
