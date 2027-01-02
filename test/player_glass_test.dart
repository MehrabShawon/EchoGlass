import 'dart:ui' as ui;

import 'package:echoglass/app.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/main.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:echoglass/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1.0.11 — Maximoff's 1.0.10 screenshot defects:
/// liquid glass missing on player panels, album cover not
/// visible under the player UI, Lyrics tab selection ugly,
/// settings icon asymmetrical, player theming mismatched.
List<Song> demoSongs() => [
  for (var i = 0; i < 4; i++)
    Song(
      id: '$i',
      uri: 'content://media/$i',
      path: '/music/song$i.mp3',
      title: 'Song Number $i',
      artist: 'Artist $i',
      album: 'Album $i',
      albumId: i,
      durationMs: 201000,
      folder: '/music',
      dateAdded: 1000 + i,
    ),
];

Future<AppState> setup(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  await preloadGlass();
  tester.view.physicalSize = const Size(412 * 2, 915 * 2);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final controller = PlayerController(EchoAudioHandler(AudioPlayer()));
  final state = AppState(controller);
  await state.init(demoSongs: demoSongs());
  controller.current = state.songs[1];
  controller.queueSongs = state.songs;
  return state;
}

Widget playerApp(AppState state) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: state.seed,
      brightness: state.resolvedBrightness,
    ).copyWith(primary: AppState.contrastAccent(state.seed, state.isLight)),
    extensions: [state.tokens],
  ),
  home: PlayerScreen(state: state),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'player/capsule glass follow theme family in every background',
    () async {
      SharedPreferences.setMockInitialValues({});
      final controller = PlayerController(EchoAudioHandler(AudioPlayer()));
      final state = AppState(controller);
      await state.init(demoSongs: demoSongs());
      final capsuleTints = <Color>{};
      for (final bg in BackgroundVisual.values) {
        state.appearanceMode = bg.isLight
            ? AppearanceMode.light
            : AppearanceMode.dark;
        state.setBackground(bg);
        expect(state.background, bg);
        if (bg.isSolid) {
          expect(state.playerGlass.solidColor, isNotNull, reason: '$bg');
          expect(state.glass.solidColor, isNotNull, reason: '$bg');
          expect(state.capsuleGlass.solidColor, isNotNull, reason: '$bg');
        } else {
          expect(state.playerGlass.tintAmount, 0.15, reason: '$bg');
          expect(state.playerGlass.clarity, 1.0, reason: '$bg');
          expect(state.playerGlass.tintStrength, 0.0, reason: '$bg');
          expect(state.glass.tintAmount, 0.35, reason: '$bg');
          expect(state.capsuleGlass.tintAmount, 1.0, reason: '$bg');
          expect(state.capsuleGlass.tintStrength, 0.8, reason: '$bg');
        }
        // Capsule: deep theme colour, distinct per family
        // (fixed navy everywhere was the mismatch).
        capsuleTints.add(
          state.capsuleGlass.solidColor ?? state.capsuleGlass.tint,
        );
        if (!bg.isSolid) {
          expect(
            state.capsuleGlass.tint,
            state.playGlass.tint,
            reason: 'capsule and play button share theme family: $bg',
          );
        }
      }
      expect(
        capsuleTints.length,
        greaterThanOrEqualTo(4),
        reason: 'each background gets its own capsule colour',
      );
    },
  );

  testWidgets('symmetrical tune icon is bilaterally symmetric', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: ValueKey('tune'),
              child: SymmetricalTuneIcon(size: 96, color: Colors.black),
            ),
          ),
        ),
      ),
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('tune')),
    );
    final image = boundary.toImageSync(pixelRatio: 1.0);
    final bytes = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final px = bytes!.buffer.asUint8List();
    bool dark(int x, int y) => px[(y * 96 + x) * 4 + 3] > 128;
    var mismatches = 0;
    for (var y = 0; y < 96; y++) {
      for (var x = 0; x < 96; x++) {
        if (dark(x, y) != dark(95 - x, y)) mismatches++;
        if (dark(x, y) != dark(x, 95 - y)) mismatches++;
      }
    }
    expect(
      mismatches,
      lessThan(40),
      reason: 'icon must mirror left-right and top-bottom',
    );
  });

  testWidgets('lyrics dock lens fills its quarter symmetrically', (
    tester,
  ) async {
    final state = await setup(tester);
    await tester.pumpWidget(playerApp(state));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('Lyrics'));
    // Dock lens is a spring now: pump frames until it settles.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The dock is the GlassSurface carrying a selected lens.
    final surfaces = tester
        .widgetList<GlassSurface>(find.byType(GlassSurface))
        .where((s) => s.selectedCenter != null)
        .toList();
    expect(
      surfaces,
      hasLength(1),
      reason: 'exactly one selected lens in the player dock',
    );
    final dock = surfaces.single;
    final dockRect = tester.getRect(
      find.byWidgetPredicate(
        (w) => w is GlassSurface && w.selectedCenter != null,
      ),
    );
    // Lens centred in the first quarter, inset 6 on all sides.
    expect(dock.selectedCenter!.dx, closeTo(dockRect.width / 8, 0.01));
    expect(dock.selectedCenter!.dy, closeTo(dockRect.height / 2, 0.01));
    expect(dock.selectedSize!.width, closeTo(dockRect.width / 4 - 12, 0.01));
    expect(dock.selectedSize!.height, closeTo(dockRect.height - 12, 0.01));
    // Equal quarters: label centres at 1/8, 3/8, 5/8, 7/8.
    final labels = ['Lyrics', 'Queue', 'Sleep', '1.00×'];
    for (var i = 0; i < 4; i++) {
      final c = tester.getCenter(find.text(labels[i]).last);
      expect(
        c.dx - dockRect.left,
        closeTo(dockRect.width * (2 * i + 1) / 8, 1.5),
        reason: '${labels[i]} centred in its quarter',
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  for (final bg in BackgroundVisual.values) {
    testWidgets('player renders glass scenery in ${bg.name}', (tester) async {
      final state = await setup(tester);
      state.appearanceMode = bg.isLight
          ? AppearanceMode.light
          : AppearanceMode.dark;
      state.setBackground(bg);
      await tester.pumpWidget(playerApp(state));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Lyrics'), findsOneWidget);
      expect(
        find.byType(SymmetricalTuneIcon),
        findsNothing,
        reason: 'tune icon only in lyrics header',
      );
      await tester.tap(find.text('Lyrics'));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(SymmetricalTuneIcon), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('studio orb aligns with rail and capsule right edge',
      (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [state.tokens]),
        home: EchoGlassApp(state: state),
      ),
    );
    await tester.pump(const Duration(milliseconds: 700));
    final orb = tester.getRect(find.byKey(const ValueKey('studio-orb')));
    final rail = tester.getRect(find.byKey(const ValueKey('glass-rail')));
    expect((orb.right - rail.right).abs(), lessThan(1.0),
        reason: 'settings orb right edge must align with navigation rail');
    expect(412 - rail.right, closeTo(16, 1));
  });
}
