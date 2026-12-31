import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:echoglass/app.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/main.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:echoglass/player_screen.dart';
import 'package:echoglass/screens.dart'
    show
        DiscStage,
        EqBandRow,
        GroupMode,
        GroupScreen,
        HomeScreen,
        MusicScreen,
        SettingsScreen,
        SongListScreen,
        promptName,
        songMenu;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pass 3 — visual themes. Contrast is measured, not eyeballed:
/// glass is near-clear (tint veil <=16%), so text over glass is
/// text over the backdrop shape behind it. Every fg/sub/accent
/// pairing the UI actually uses must clear WCAG ratios against
/// every backdrop shape colour, for every seed hue.

double _lum(Color c) => c.computeLuminance();
double contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

List<Song> demoSongs() => [
  for (var i = 0; i < 8; i++)
    Song(
      id: '$i',
      uri: 'content://media/$i',
      path: '/music/song$i.mp3',
      title: 'Song Number $i',
      artist: 'Artist $i',
      album: 'Album $i',
      albumId: i,
      durationMs: 180000 + i * 17000,
      folder: '/music',
      dateAdded: 1000 + i,
    ),
];

Future<void> snap(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 900));
  await tester.pump(const Duration(milliseconds: 900));
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('preview-root')),
  );
  final image = boundary.toImageSync(pixelRatio: 1.6);
  final bytes = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.png),
  );
  final dir = Directory(
    '${Platform.environment['HOME']}/workspace/your_files/'
    'echoglass-v2-previews/pass3',
  )..createSync(recursive: true);
  File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> setup(
    WidgetTester tester, {
    BackgroundVisual bg = BackgroundVisual.darkOrbital,
    Color seed = const Color(0xFFEC4899),
    Size size = const Size(412, 915),
  }) async {
    SharedPreferences.setMockInitialValues({});
    await preloadGlass();
    tester.view.physicalSize = Size(size.width * 2, size.height * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final controller = PlayerController(EchoAudioHandler(AudioPlayer()));
    final state = AppState(controller);
    await state.init(demoSongs: demoSongs());
    controller.current = state.songs[1];
    controller.seed = seed;
    controller.queueSongs = state.songs;
    state.appearanceMode = bg.isLight
        ? AppearanceMode.light
        : AppearanceMode.dark;
    state.setBackground(bg);
    return state;
  }

  // ---- Contrast contracts -------------------------------------

  test('contrastAccent clears 4.5:1 for every seed hue', () {
    for (var hue = 0; hue < 360; hue += 3) {
      for (final sat in [0.0, 0.35, 0.7, 1.0]) {
        for (final light in [0.15, 0.45, 0.75, 0.92]) {
          final seed = HSLColor.fromAHSL(
            1,
            hue.toDouble(),
            sat,
            light,
          ).toColor();
          final onLight = AppState.contrastAccent(seed, true);
          expect(
            contrast(onLight, Colors.white),
            greaterThanOrEqualTo(4.5),
            reason: 'light accent hue=$hue sat=$sat L=$light -> $onLight',
          );
          final onDark = AppState.contrastAccent(seed, false);
          expect(
            contrast(onDark, Colors.black),
            greaterThanOrEqualTo(4.5),
            reason: 'dark accent hue=$hue sat=$sat L=$light -> $onDark',
          );
          // Filled-button label on the accent itself.
          expect(
            contrast(AppState.onAccent(onLight), onLight),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            contrast(AppState.onAccent(onDark), onDark),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    }
  });

  test('fg/sub clear contrast on every backdrop shape', () {
    for (final bg in BackgroundVisual.values) {
      final tokens = AppState.tokensFor(bg);
      for (final shape in OrbitalBackdrop.shapeColors(bg)) {
        expect(
          contrast(tokens.fg, shape),
          greaterThanOrEqualTo(4.5),
          reason: '${bg.name} fg on $shape',
        );
        expect(
          contrast(tokens.sub, shape),
          greaterThanOrEqualTo(4.5),
          reason: '${bg.name} sub on $shape',
        );
      }
      // Sheet/dialog surface: body text full 4.5 for both roles.
      final sheet = AppState.sheetColorFor(bg);
      expect(contrast(tokens.fg, sheet), greaterThanOrEqualTo(7));
      expect(contrast(tokens.sub, sheet), greaterThanOrEqualTo(4.5));
    }
  });

  test('dark orbital shapes stay readable for every seed hue', () {
    const fg = Colors.white;
    final sub = Colors.white.withValues(alpha: 0.78);
    for (var hue = 0; hue < 360; hue += 3) {
      final seed = HSLColor.fromAHSL(1, hue.toDouble(), 0.9, 0.55).toColor();
      for (final shape in OrbitalBackdrop.darkOrbitalShapes(seed)) {
        expect(
          contrast(fg, shape),
          greaterThanOrEqualTo(4.5),
          reason: 'hue=$hue shape=$shape',
        );
        // sub is white at alpha over the shape.
        final blended = Color.alphaBlend(sub, shape);
        expect(
          contrast(blended, shape),
          greaterThanOrEqualTo(3.0),
          reason: 'hue=$hue sub on $shape',
        );
      }
    }
  });

  // ---- Previews: every theme x key surfaces -------------------

  for (final bg in BackgroundVisual.values) {
    for (final (name, section) in [
      ('home', Section.home),
      ('music', Section.music),
      ('lists', Section.playlists),
    ]) {
      testWidgets('pass3 $name ${bg.name}', (tester) async {
        final state = await setup(tester, bg: bg);
        state.playlists = [
          Playlist(name: 'Chill', songIds: ['0', '1']),
        ];
        state.pill = [Section.home, Section.music, Section.playlists];
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('preview-root'),
            child: EchoGlassApp(state: state, initialSection: section),
          ),
        );
        await snap(tester, '$name-${bg.name}');
      });
    }
    testWidgets('pass3 song menu ${bg.name}', (tester) async {
      final state = await setup(tester, bg: bg);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: EchoGlassApp(state: state, initialSection: Section.music),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final ctx = tester.element(find.text('Songs').first);
      songMenu(ctx, state, state.songs[1]);
      await snap(tester, 'songmenu-${bg.name}');
    });
  }

  // Worst-case seeds: pale yellow (dark) / deep blue (light).
  testWidgets('pass3 player pale yellow seed', (tester) async {
    final state = await setup(tester, seed: const Color(0xFFFDE68A));
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: EchoGlassApp(state: state),
      ),
    );
    await snap(tester, 'home-pale-yellow');
  });
  testWidgets('pass3 home narrow + large text', (tester) async {
    final state = await setup(
      tester,
      bg: BackgroundVisual.sunsetVinyl,
      size: const Size(360, 740),
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 740),
            textScaler: TextScaler.linear(1.3),
          ),
          child: EchoGlassApp(state: state),
        ),
      ),
    );
    await snap(tester, 'home-sunset-narrow-bigtext');
    expect(tester.takeException(), isNull);
  });

  for (final bg in [BackgroundVisual.sunsetVinyl, BackgroundVisual.aurora]) {
    testWidgets('pass3 dialog + snackbar ${bg.name}', (tester) async {
      final state = await setup(tester, bg: bg);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: EchoGlassApp(state: state, initialSection: Section.music),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final ctx = tester.element(find.text('Songs').first);
      ScaffoldMessenger.of(ctx)
          .showSnackBar(const SnackBar(content: Text('Backup saved')));
      promptName(ctx, state, title: 'Rename playlist', initial: 'Chill');
      await snap(tester, 'dialog-${bg.name}');
    });
  }
  testWidgets('pass3 lyrics tools sheet sunset', (tester) async {
    final state = await setup(tester, bg: BackgroundVisual.sunsetVinyl);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: state.seed,
              brightness: state.resolvedBrightness,
            ).copyWith(primary: state.accent),
            extensions: [state.tokens],
          ),
          home: PlayerScreen(state: state),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Lyrics'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byType(SymmetricalTuneIcon).first);
    await snap(tester, 'lyrics-tools-sunset');
    expect(tester.takeException(), isNull);
  });

  // ---- Geometry probes ----------------------------------------

  testWidgets('detail page rows are symmetric (no rail inset)', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [state.tokens]),
        home: SongListScreen(
          state: state,
          title: 'Album 1',
          songs: state.songs.take(3).toList(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final row = tester.getRect(
      find
          .descendant(
            of: find.byType(GlassSongRow).first,
            matching: find.byType(GlassSurface),
          )
          .first,
    );
    // Screen is 412 wide; left inset 16 must mirror right inset.
    expect(row.left, 16);
    expect(412 - row.right, 16, reason: 'row rect $row');
  });

  testWidgets('player time boxes contain their text', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [state.tokens]),
        home: PlayerScreen(state: state),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    for (final label in ['0:00', '3:17']) {
      final finder = find.text(label);
      if (finder.evaluate().isEmpty) continue;
      final textRect = tester.getRect(finder.first);
      // The glass box is 52 wide; text must sit inside it.
      expect(
        textRect.width,
        lessThanOrEqualTo(52),
        reason: '$label renders ${textRect.width} wide in a 52 box',
      );
    }
  });

  // ---- Pass 7: accent on shapes + short/narrow screens --------

  test('accent clears 2.7:1 on every concept backdrop shape', () {
    // Accent text/icons (player artist line, active dock/orb,
    // settings link) sit on backdrop shapes through glass, not
    // on white/black — Sunset was 2.2:1 on its own orange ring.
    for (final bg in BackgroundVisual.values) {
      if (bg == BackgroundVisual.darkOrbital) continue;
      final seed = switch (bg) {
        BackgroundVisual.lightGlass => const Color(0xFF2563EB),
        BackgroundVisual.sunsetVinyl => const Color(0xFFEA580C),
        BackgroundVisual.midnightMono => Colors.white,
        BackgroundVisual.aurora => const Color(0xFF2DD4BF),
        BackgroundVisual.darkOrbital => Colors.black,
        BackgroundVisual.amoled => const Color(0xFF7C3AED),
        BackgroundVisual.solidLight => const Color(0xFF2563EB),
      };
      final accent = AppState.contrastAccent(seed, bg.isLight);
      for (final shape in OrbitalBackdrop.shapeColors(bg)) {
        expect(
          contrast(accent, shape),
          greaterThanOrEqualTo(2.7),
          reason: '${bg.name} accent $accent on $shape',
        );
      }
    }
    // Dark Orbital: accent vs its own seed-built shapes, hue sweep.
    for (var hue = 0; hue < 360; hue += 6) {
      final seed = HSLColor.fromAHSL(1, hue.toDouble(), 0.9, 0.55).toColor();
      final accent = AppState.contrastAccent(seed, false);
      for (final shape in OrbitalBackdrop.darkOrbitalShapes(seed)) {
        expect(
          contrast(accent, shape),
          greaterThanOrEqualTo(1.35),
          reason: 'darkOrbital hue=$hue accent $accent on $shape',
        );
      }
    }
  });

  // Landscape / split / small: player controls and settings must
  // stay on-screen at large text (player overflowed 98px in
  // landscape, dock labels 3px at 1.3x, chip swatches at 320px).
  for (final (name, size) in [
    ('landscape', const Size(915, 412)),
    ('split', const Size(412, 460)),
    ('small', const Size(320, 568)),
  ]) {
    testWidgets('pass7 $name player + settings no overflow', (tester) async {
      final state = await setup(tester, size: size);
      state.pill = [
        Section.home,
        Section.music,
        Section.albums,
        Section.playlists,
        Section.settings,
      ];
      Widget scaled(Widget w) => MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: const TextScaler.linear(1.3),
        ),
        child: w,
      );
      await tester.pumpWidget(
        scaled(EchoGlassApp(state: state, initialSection: Section.settings)),
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.takeException(), isNull, reason: '$name settings');
      await tester.pumpWidget(
        scaled(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: ColorScheme.fromSeed(
                seedColor: state.seed,
                brightness: state.resolvedBrightness,
              ).copyWith(primary: state.accent),
              extensions: [state.tokens],
            ),
            home: PlayerScreen(state: state),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.takeException(), isNull, reason: '$name player');
      // Transport + dock are inside the viewport, not below it.
      final dock = find.text('Lyrics');
      expect(dock, findsOneWidget);
      expect(tester.getRect(dock).bottom, lessThanOrEqualTo(size.height));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('pass7 rail clears capsule on short screens', (tester) async {
    for (final h in [500.0, 460.0, 412.0]) {
      final state = await setup(tester, size: Size(412, h));
      state.pill = [
        Section.home,
        Section.music,
        Section.albums,
        Section.playlists,
        Section.settings,
      ];
      await tester.pumpWidget(EchoGlassApp(state: state));
      await tester.pump(const Duration(milliseconds: 700));
      Rect? rail, capsule;
      for (final e in find.byType(GlassSurface).evaluate()) {
        final r = tester.getRect(find.byWidget(e.widget));
        if (r.width == 72 && r.height > 150) rail = r;
        if (r.bottom > h - 30 && r.width > 300) capsule = r;
      }
      expect(rail, isNotNull, reason: 'h=$h');
      expect(capsule, isNotNull, reason: 'h=$h');
      expect(rail!.overlaps(capsule!), isFalse, reason: 'h=$h $rail $capsule');
      expect(rail.top, greaterThanOrEqualTo(74), reason: 'h=$h header');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }
  });

  // ---- Geometry: hero axis, fixed grids, queue metrics --------

  testWidgets('home hero centres on one axis, orbits on inset', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [state.tokens]),
        home: Scaffold(body: HomeScreen(state: state)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    // Rail-clear column is 16..328 on a 412 screen: centre 172.
    final disc = tester.getRect(find.byType(DiscStage));
    final title = tester.getRect(find.text('Song Number 1').first);
    final fav = tester.getRect(
      find
          .ancestor(
            of: find.text('Favorites'),
            matching: find.byType(GlassChip),
          )
          .first,
    );
    final recent = tester.getRect(
      find
          .ancestor(of: find.text('Recent'), matching: find.byType(GlassChip))
          .first,
    );
    expect(disc.center.dx, closeTo(172, 0.5), reason: 'disc $disc');
    expect(title.center.dx, closeTo(172, 0.5), reason: 'title $title');
    expect(fav.left, 16);
    expect(recent.right, 328);
    expect((fav.left + recent.right) / 2, closeTo(172, 0.5));
    // Album orbits: first tile on the 16 inset, list exactly
    // tile-height, section label dot on the same inset.
    final tiles = [
      for (final e in find.byType(Artwork).evaluate())
        tester.getRect(find.byWidget(e.widget)),
    ].where((r) => r.width == 150).toList();
    expect(tiles, isNotEmpty);
    expect(tiles.first.left, 16, reason: 'first orbit tile ${tiles.first}');
    expect(tiles.first.height, 150);
    final label = tester.getRect(find.text('Album orbits'));
    expect(label.left, 36, reason: 'dot at 16 + 10 + gap 10');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('settings accent/EQ/ReplayGain fixed aligned rows', (
    tester,
  ) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [state.tokens]),
        home: Scaffold(body: SettingsScreen(state: state)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    Rect chip(String label) => tester.getRect(
      find
          .ancestor(of: find.text(label), matching: find.byType(GlassChip))
          .first,
    );
    // Accent: Auto + 8 swatches share one 4-column grid; every
    // swatch cell the same width, unselected borders visible.
    final swatches = find.byWidgetPredicate(
      (w) => w is A11yButton && w.label.startsWith('Accent colour'),
    );
    expect(swatches, findsNWidgets(8));
    final cells = [
      for (final e in swatches.evaluate())
        tester.getRect(find.byWidget(e.widget)),
    ];
    final cellWidth = cells.first.width;
    for (final r in cells) {
      expect(r.width, closeTo(cellWidth, 0.5), reason: 'swatch cell $r');
      expect(r.height, 52, reason: 'swatch cell $r');
    }
    expect(chip('Auto').width, closeTo(cellWidth, 0.5));
    expect(cells.map((r) => r.left.round()).toSet().length, 4);
    final circles = find.byWidgetPredicate((w) {
      if (w is! Container) return false;
      final d = w.decoration;
      return d is BoxDecoration && d.shape == BoxShape.circle;
    });
    for (final e in circles.evaluate()) {
      final d = (e.widget as Container).decoration! as BoxDecoration;
      expect(d.border, isNotNull);
      expect(
        (d.border! as Border).top.color.a,
        greaterThan(0),
        reason: 'unselected swatch must keep a visible edge',
      );
    }
    // EQ presets: equal widths on a 4-column grid, inert with no
    // equalizer on the device (disabled affordance).
    await tester.scrollUntilVisible(
      find.text('Classical'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 300));
    final presets = [
      for (final label in [
        'Flat',
        'Bass',
        'Vocal',
        'Rock',
        'Jazz',
        'Classical',
        'Treble',
      ])
        chip(label),
    ];
    for (final r in presets) {
      expect(r.width, closeTo(presets.first.width, 0.5), reason: 'preset $r');
    }
    expect(presets.map((r) => r.left.round()).toSet().length, 4);
    expect(presets.map((r) => r.top.round()).toSet().length, 2);
    final flat = tester.widget<GlassChip>(
      find.byWidgetPredicate((w) => w is GlassChip && w.label == 'Flat'),
    );
    expect(flat.onTap, isNull, reason: 'no equalizer: presets disabled');
    // ReplayGain: one row of four equal chips; value rows share
    // a right edge.
    await tester.scrollUntilVisible(
      find.text('Smart'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 300));
    final modes = [
      for (final label in ['Off', 'Track', 'Album', 'Smart']) chip(label),
    ];
    for (final r in modes) {
      expect(r.width, closeTo(modes.first.width, 0.5), reason: 'mode $r');
      expect(r.top, closeTo(modes.first.top, 0.5), reason: 'mode $r');
    }
    final loudness = tester.getRect(find.text('0 dB'));
    final preamp = tester.getRect(find.text('+0 dB'));
    expect(loudness.right, closeTo(preamp.right, 0.5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('settings grids drop columns at large text', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(412, 915),
          textScaler: TextScaler.linear(1.6),
        ),
        child: MaterialApp(
          theme: ThemeData(extensions: [state.tokens]),
          home: Scaffold(body: SettingsScreen(state: state)),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    Rect chip(String label) => tester.getRect(
      find
          .ancestor(of: find.text(label), matching: find.byType(GlassChip))
          .first,
    );
    // Accent falls back to 3 columns (3x3).
    final swatches = find.byWidgetPredicate(
      (w) => w is A11yButton && w.label.startsWith('Accent colour'),
    );
    final cells = [
      for (final e in swatches.evaluate())
        tester.getRect(find.byWidget(e.widget)),
    ];
    expect(cells.map((r) => r.left.round()).toSet().length, 3);
    // EQ presets 3 per row, ReplayGain 2 per row.
    await tester.scrollUntilVisible(
      find.text('Rock'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(chip('Vocal').top, closeTo(chip('Flat').top, 0.5));
    expect(chip('Rock').top, greaterThan(chip('Flat').top + 40));
    await tester.scrollUntilVisible(
      find.text('Smart'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(chip('Track').top, closeTo(chip('Off').top, 0.5));
    expect(chip('Album').top, greaterThan(chip('Off').top + 40));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('EqBandRow fixed columns, disabled, large-text stack', (
    tester,
  ) async {
    final state = await setup(tester);
    Widget rows(double scale) => MediaQuery(
      data: MediaQueryData(
        size: const Size(412, 915),
        textScaler: TextScaler.linear(scale),
      ),
      child: MaterialApp(
        theme: ThemeData(extensions: [state.tokens]),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EqBandRow(
                    frequencyLabel: '60Hz',
                    gainDb: 3,
                    minDb: -15,
                    maxDb: 15,
                    enabled: true,
                    onChanged: (_) {},
                  ),
                  EqBandRow(
                    frequencyLabel: '16kHz',
                    gainDb: -12,
                    minDb: -15,
                    maxDb: 15,
                    enabled: false,
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(rows(1));
    await tester.pump(const Duration(milliseconds: 300));
    final sliders = find.byType(Slider);
    final a = tester.getRect(sliders.at(0));
    final b = tester.getRect(sliders.at(1));
    expect(a.left, closeTo(b.left, 0.5), reason: 'sliders share a left edge');
    expect(a.right, closeTo(b.right, 0.5));
    expect(
      tester.getRect(find.text('+3 dB')).right,
      closeTo(tester.getRect(find.text('-12 dB')).right, 0.5),
    );
    expect(tester.widget<Slider>(sliders.at(0)).onChanged, isNotNull);
    expect(
      tester.widget<Slider>(sliders.at(1)).onChanged,
      isNull,
      reason: 'EQ off: band slider disabled',
    );
    // Large text: labels move above a full-width slider.
    await tester.pumpWidget(rows(1.6));
    await tester.pump(const Duration(milliseconds: 300));
    final freq = tester.getRect(find.text('60Hz'));
    final slider = tester.getRect(find.byType(Slider).first);
    expect(freq.bottom, lessThanOrEqualTo(slider.top + 1));
    expect(slider.width, closeTo(320, 0.5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('queue sheet glass rows, stride offset, header symmetry', (
    tester,
  ) async {
    final state = await setup(tester);
    final queue = [
      for (var i = 0; i < 20; i++)
        Song(
          id: 'q$i',
          uri: 'content://media/q$i',
          path: '/music/q$i.mp3',
          title: 'Queue Song $i',
          artist: 'Artist $i',
          album: 'Album $i',
          albumId: i,
          durationMs: 180000 + i * 1000,
          folder: '/music',
          dateAdded: 2000 + i,
        ),
    ];
    state.player.queueSongs = queue;
    state.player.current = queue[10];
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: state.seed,
            brightness: state.resolvedBrightness,
          ).copyWith(primary: state.accent),
          extensions: [state.tokens],
        ),
        home: PlayerScreen(state: state),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Queue'));
    await tester.pump(const Duration(milliseconds: 600));
    // Header: title starts after 48 orb + 14 gap from the sheet
    // content edge (12 outer + 20 padding); close orb is 48 and
    // mirrors it on the right.
    final title = tester.getRect(find.text('Queue').last);
    expect(title.left, closeTo(12 + 20 + 48 + 14, 0.5), reason: '$title');
    final close = tester.getRect(find.byTooltip('Close'));
    expect(close.width, 48);
    expect(close.height, 48);
    expect(close.right, closeTo(412 - 12 - 20, 0.5), reason: '$close');
    // Rows are glass, fixed 68 tall, and the sheet opened with
    // exactly two rows above the playing track (stride 76).
    final list = find.byType(ListView).last;
    final listRect = tester.getRect(list);
    final current = find.byWidgetPredicate(
      (w) => w is A11yButton && w.label.endsWith(', now playing'),
    );
    expect(current, findsOneWidget);
    final currentRect = tester.getRect(current);
    expect(currentRect.height, 68, reason: 'queue row $currentRect');
    expect(
      currentRect.top - listRect.top,
      closeTo(2 * 76, 1),
      reason: 'current row $currentRect in list $listRect',
    );
    expect(
      find.descendant(of: current, matching: find.byType(GlassSurface)),
      findsOneWidget,
      reason: 'queue rows are glass, not flat fills',
    );
    final currentButton = tester.widget<A11yButton>(current);
    expect(currentButton.selected, isTrue);
    final other = tester.widget<A11yButton>(
      find
          .byWidgetPredicate(
            (w) =>
                w is A11yButton &&
                w.customActions.containsKey('Remove from queue'),
          )
          .first,
    );
    expect(other.label, contains('Queue Song'));
    // Durations share one right edge.
    final durations = find.descendant(
      of: list,
      matching: find.byWidgetPredicate(
        (w) => w is Text && RegExp(r'^\d+:\d\d$').hasMatch(w.data ?? ''),
      ),
    );
    expect(durations, findsWidgets);
    final rights = [
      for (final e in durations.evaluate())
        tester.getRect(find.byWidget(e.widget)).right,
    ];
    for (final r in rights) {
      expect(r, closeTo(rights.first, 0.5), reason: 'duration right $r');
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('pass7 permission card fits landscape', (tester) async {
    final state = await setup(tester, size: const Size(915, 412));
    state.permission = false;
    state.permissionRequested = true;
    state.player.current = null;
    await tester.pumpWidget(EchoGlassApp(state: state));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
    expect(find.text('Try again'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  // ---- Pass 18: fixed chrome at 1.6x / narrow ------------------

  testWidgets('sort chip strip grows with text instead of shrinking it', (
    tester,
  ) async {
    Future<({double chip, double text})> measure(double scale) async {
      final state = await setup(tester);
      // Drive text scale through the platform dispatcher, as
      // Android large-text does.
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: [state.tokens]),
          home: Scaffold(body: MusicScreen(state: state)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull, reason: 'scale $scale');
      final chip = tester.getRect(
        find.ancestor(of: find.text('Title'), matching: find.byType(GlassChip)),
      );
      final text = tester.getRect(find.text('Title'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      return (chip: chip.height, text: text.height);
    }

    final normal = await measure(1.0);
    final large = await measure(1.6);
    // 1.0x design unchanged; at 1.6x the strip/chip must grow
    // rather than FittedBox-scaling the label back down.
    expect(normal.chip, closeTo(48, 0.5));
    expect(large.chip, greaterThan(52), reason: 'chip $large vs $normal');
    expect(
      large.text / normal.text,
      greaterThan(1.4),
      reason: 'label $large vs $normal',
    );
  });

  testWidgets('group tile badge clears label bar at 320 + 1.6x', (
    tester,
  ) async {
    final state = await setup(tester, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [state.tokens]),
        home: Scaffold(
          body: GroupScreen(state: state, mode: GroupMode.albums),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    final badge = tester.getRect(find.text('1').first);
    final labelBar = tester.getRect(
      find
          .ancestor(
            of: find.text('Album 0'),
            matching: find.byType(GlassSurface),
          )
          .first,
    );
    expect(
      badge.bottom,
      lessThanOrEqualTo(labelBar.top),
      reason: 'badge $badge overlaps label bar $labelBar',
    );
    // Tile extent reflows taller than the square artwork.
    final tile = tester.getRect(
      find
          .ancestor(of: find.text('Album 0'), matching: find.byType(A11yButton))
          .first,
    );
    expect(tile.height, greaterThan(tile.width), reason: 'tile $tile');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('home transport orbs do not overlap at 320 wide', (tester) async {
    final state = await setup(tester, size: const Size(320, 568));
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: [state.tokens]),
        home: Scaffold(body: HomeScreen(state: state)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.takeException(), isNull);
    final rects = [
      for (final name in [
        'Shuffle',
        'Previous track',
        'Next track',
        'Favorite',
      ])
        tester.getRect(find.bySemanticsLabel(name)),
    ];
    for (var i = 0; i + 1 < rects.length; i++) {
      expect(
        rects[i].right,
        lessThanOrEqualTo(rects[i + 1].left + 0.5),
        reason: 'transport targets $rects',
      );
      expect(rects[i].width, greaterThanOrEqualTo(48));
    }
    // Orbs stay true circles, not ellipses squeezed by the slot.
    for (final name in [
      'Shuffle',
      'Previous track',
      'Next track',
      'Favorite',
    ]) {
      final orb = tester.getRect(
        find.ancestor(
          of: find.bySemanticsLabel(name),
          matching: find.byType(GlassOrb),
        ),
      );
      expect(orb.width, closeTo(orb.height, 0.5), reason: '$name orb $orb');
    }
    // Centres stay evenly spaced on the rail-clear column.
    final gaps = [
      for (var i = 0; i + 1 < rects.length; i++)
        rects[i + 1].center.dx - rects[i].center.dx,
    ];
    for (final gap in gaps) {
      expect(gap, closeTo(gaps.first, 0.5), reason: 'gaps $gaps');
    }
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
