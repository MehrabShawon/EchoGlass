import 'dart:io';
import 'dart:ui' as ui;

import 'package:echoglass/app.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/main.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:echoglass/player_screen.dart';
import 'package:echoglass/screens.dart'
    show DuplicatesScreen, ListeningStatsScreen, SmartPlaylistEditor, editTags;
import 'package:echoglass/smart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<Song> demoSongs() {
  const data = [
    ('Midnight City Lights', 'Neon Coast', 'Afterglow'),
    ('R U Mine?', 'Arctic Monkeys', 'AM'),
    ('Golden Hour Drive', 'Solar Fields', 'Daybreak'),
    ('Velvet Static', 'Mira Sol', 'Night Radio'),
    ('Paper Planes', 'The Wanderers', 'Atlas'),
    ('Crimson Tide', 'Luna Wave', 'Deep Blue'),
    ('Electric Bloom', 'KAIRO', 'Spectrum'),
    ('Slow Motion Heart', 'Ava Rivers', 'Tender'),
    ('Ultraviolet', 'Glass Animals', 'Dreamland'),
    ('Northern Sky', 'Fjord', 'Aurora'),
  ];
  return [
    for (var i = 0; i < data.length; i++)
      Song(
        id: '$i',
        uri: 'content://media/$i',
        path: '/music/${data[i].$1}.mp3',
        title: data[i].$1,
        artist: data[i].$2,
        album: data[i].$3,
        albumId: i,
        durationMs: 180000 + i * 17000,
        folder: '/music',
        dateAdded: 1000 + i,
      ),
  ];
}

Future<void> snap(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
  // A backdrop-capture batch paint-hides glass inside a post-frame
  // callback and restores it; one more frame presents the restored
  // glass before the snapshot (static screens otherwise capture the
  // hidden state).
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
    '${Platform.environment['HOME']}/workspace/your_files/echoglass-v2-previews',
  )..createSync(recursive: true);
  File('${dir.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('playlist roundtrip', () {
    final ps = [
      Playlist(name: 'Chill', songIds: ['1', '2']),
    ];
    expect(Playlist.decodeAll(Playlist.encodeAll(ps)).first.songIds, [
      '1',
      '2',
    ]);
  });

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
    controller.seed = const Color(0xFFEC4899);
    controller.queueSongs = state.songs;

    return state;
  }

  for (final (name, section) in [
    ('home', Section.home),
    ('music', Section.music),
    ('albums', Section.albums),
    ('settings', Section.settings),
  ]) {
    testWidgets('preview $name', (tester) async {
      final state = await setup(tester);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: EchoGlassApp(state: state, initialSection: section),
        ),
      );
      await snap(tester, name);
    });
  }

  // Visual pass: sections/sheets the suite never rendered.
  for (final (name, section) in [
    ('artists', Section.artists),
    ('folders', Section.folders),
    ('genres', Section.genres),
  ]) {
    testWidgets('preview $name', (tester) async {
      final state = await setup(tester);
      // Shell resets sections not on the rail to home.
      state.pill = [Section.home, section];
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: EchoGlassApp(state: state, initialSection: section),
        ),
      );
      await snap(tester, name);
    });
  }
  for (final bg in [
    BackgroundVisual.lightGlass,
    BackgroundVisual.sunsetVinyl,
  ]) {
    testWidgets('preview sheet queue ${bg.name}', (tester) async {
      final state = await setup(tester);
      state.appearanceMode = AppearanceMode.light;
      state.setBackground(bg);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              colorScheme: ColorScheme.fromSeed(
                seedColor: state.seed,
                brightness: Brightness.light,
              ).copyWith(primary: AppState.contrastAccent(state.seed, true)),
              extensions: [state.tokens],
            ),
            home: PlayerScreen(state: state),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Queue'));
      await tester.pump(const Duration(milliseconds: 500));
      await snap(tester, 'sheet-queue-${bg.name}');
    });
  }

  // 1.0.4: frosted glass at 100% must be clean — no ghost text
  // trails/smearing inside Studio panels.
  testWidgets('preview settings frost100', (tester) async {
    final state = await setup(tester);
    state.glassIntensity = 1.0;
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: EchoGlassApp(state: state, initialSection: Section.settings),
      ),
    );
    await snap(tester, 'settings-frost100');
  });

  testWidgets('preview home rail overlay', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: EchoGlassApp(state: state),
      ),
    );
    // 1.0.3: rail never collapses — after idle it still floats on
    // the right over full-width content.
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('Orbit'), findsWidgets);
    await snap(tester, 'home-rail-overlay');
  });

  testWidgets('preview player', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: state.player.seed,
              brightness: Brightness.dark,
            ),
          ),
          home: PlayerScreen(state: state),
        ),
      ),
    );
    await snap(tester, 'player');
  });

  testWidgets('preview player lyrics', (tester) async {
    final state = await setup(tester);
    const channel = MethodChannel('echoglass/media');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'sidecarLyrics'
          ? '[ti:Demo]\n[00:00.50]Welcome to Orbital tonight\n'
                '[00:04.50]<00:04.50>Every <00:05.50>letter <00:06.50>lights '
                '<00:07.50>in <00:08.00>time\n'
                '[00:09.50]Liquid glass is in the air\n'
                '[00:13.50]Tap a word and jump right there\n'
                '[00:17.50]Sing along and watch it glow'
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: state.player.seed,
              brightness: Brightness.dark,
            ),
          ),
          home: PlayerScreen(state: state),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Lyrics'));
    await snap(tester, 'player-lyrics');
  });

  Future<void> pumpPlayer(WidgetTester tester, AppState state) async {
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: state.player.seed,
              brightness: Brightness.dark,
            ),
          ),
          home: PlayerScreen(state: state),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
  }

  // 1.0.3 sheets: own themed backdrop + frosted glass (no bleed),
  // speed/pitch sliders instead of dull chips.
  for (final (name, tile) in [
    ('sheet-queue', 'Queue'),
    ('sheet-sleep', 'Sleep'),
    ('sheet-speed', '1.00×'),
  ]) {
    testWidgets('preview $name', (tester) async {
      final state = await setup(tester);
      await pumpPlayer(tester, state);
      await tester.tap(find.text(tile));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.byType(Slider),
        name == 'sheet-speed' ? findsNWidgets(2) : findsNothing,
      );
      await snap(tester, name);
    });
  }

  testWidgets('speed slider applies live and snaps to 1.00x', (tester) async {
    final state = await setup(tester);
    await pumpPlayer(tester, state);
    await tester.tap(find.text('1.00×'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));
    final slider = find.byType(Slider).first;
    await tester.drag(slider, const Offset(90, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.player.speed, greaterThan(1.1));
    expect(find.textContaining('×'), findsWidgets);
    // Reset orb returns to exactly 1.00x.
    await tester.tap(find.byIcon(Icons.restart_alt_rounded).first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(state.player.speed, 1.0);
    await tester.pump(const Duration(seconds: 3));
  });

  // 1.0.7 Appearance: every greenlit background renders; light
  // mode foreground must be dark/readable.
  for (final bg in BackgroundVisual.values) {
    testWidgets('preview appearance ${bg.name}', (tester) async {
      final state = await setup(tester);
      state.appearanceMode = bg.isLight
          ? AppearanceMode.light
          : AppearanceMode.dark;
      state.setBackground(bg);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: EchoGlassApp(state: state, initialSection: Section.settings),
        ),
      );
      await snap(tester, 'appearance-${bg.name}');
      expect(state.background, bg);
      expect(
        state.tokens.brightness,
        bg.isLight ? Brightness.light : Brightness.dark,
      );
    });
  }
  // 1.0.10: player glass must read as glass in EVERY background —
  // no flat white/black title/waveform/dock panels.
  for (final bg in BackgroundVisual.values) {
    testWidgets('preview player ${bg.name}', (tester) async {
      final state = await setup(tester);
      state.appearanceMode = bg.isLight
          ? AppearanceMode.light
          : AppearanceMode.dark;
      state.setBackground(bg);
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('preview-root'),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              colorScheme:
                  ColorScheme.fromSeed(
                    seedColor: state.seed,
                    brightness: state.resolvedBrightness,
                  ).copyWith(
                    primary: AppState.contrastAccent(state.seed, state.isLight),
                  ),
              extensions: [state.tokens],
            ),
            home: PlayerScreen(state: state),
          ),
        ),
      );
      await snap(tester, 'player-${bg.name}');
    });
  }
  testWidgets('appearance picker: Light / Dark / Liquid Glass', (
    tester,
  ) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: EchoGlassApp(state: state, initialSection: Section.settings),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    // Top level three options; glass variants expanded.
    expect(find.text('Light'), findsWidgets);
    expect(find.text('Dark'), findsWidgets);
    expect(find.text('Liquid Glass'), findsWidgets);
    expect(find.text('Light Glass'), findsWidgets);
    expect(find.text('Aurora'), findsWidgets);
    await tester.tap(find.text('Dark'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(state.background, BackgroundVisual.amoled);
    expect(find.text('Aurora'), findsNothing);
    await tester.tap(find.text('Liquid Glass'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(state.background.isSolid, isFalse);
    expect(find.text('Aurora'), findsWidgets);
    await snap(tester, 'appearance-picker-dark');
    await tester.pump(const Duration(milliseconds: 2600));
  });
  // Saved queues + playlist management live on Lists.
  testWidgets('preview lists saved queues', (tester) async {
    final state = await setup(tester);
    state.savedQueues = [
      SavedQueue(
        name: 'Night drive',
        songIds: ['1', '2', '3'],
        index: 1,
        positionMs: 52000,
      ),
    ];
    state.playlists = [
      Playlist(name: 'Chill', songIds: ['0', '4', '5']),
    ];
    state.pill = [Section.home, Section.music, Section.playlists];
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: EchoGlassApp(state: state, initialSection: Section.playlists),
      ),
    );
    await snap(tester, 'lists');
    // Saved-queue section sits below the smart lists; scroll to it.
    await tester.drag(find.byType(ListView), const Offset(0, -700));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Save current queue'), findsWidgets);
    expect(find.text('Night drive'), findsWidgets);
    await snap(tester, 'lists-saved-queues');
  });
  testWidgets('library caches invalidate on rescan', (tester) async {
    final state = await setup(tester);
    state.query = 'mine';
    final first = state.filtered;
    expect(identical(first, state.filtered), isTrue);
    expect(first.map((s) => s.title), ['R U Mine?']);
    final albums = state.groupBy((s) => s.album, cacheKey: 'album');
    expect(
      identical(albums, state.groupBy((s) => s.album, cacheKey: 'album')),
      isTrue,
    );
    expect(identical(state.byId, state.byId), isTrue);
    // Rescan replaces the list: every cache must rebuild.
    state.songs = demoSongs().take(2).toList();
    expect(state.filtered.length, 1);
    expect(state.byId.length, 2);
    expect(state.groupBy((s) => s.album, cacheKey: 'album').length, 2);
    state.query = 'zzz-no-match';
    expect(state.filtered, isEmpty);
  });

  testWidgets('preview home empty library + permission', (tester) async {
    final state = await setup(tester);
    state.songs = [];
    state.player.current = null;
    state.player.queueSongs = [];
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: EchoGlassApp(state: state, initialSection: Section.home),
      ),
    );
    await snap(tester, 'home-empty');
    expect(find.text('No music found yet'), findsOneWidget);
    state.permission = false;
    state.permissionRequested = true;
    state.notifyListeners();
    await snap(tester, 'permission-denied');
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('preview edit tags sheet', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: EchoGlassApp(state: state, initialSection: Section.music),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final ctx = tester.element(find.text('Songs').first);
    editTags(ctx, state, state.songs[1]);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Edit tags'), findsOneWidget);
    expect(find.text('Save tagged copy'), findsOneWidget);
    await snap(tester, 'edit-tags');
    // Empty edits: inline error, sheet stays usable (no busy wedge).
    for (final field in find.byType(TextField).evaluate()) {
      await tester.enterText(find.byWidget(field.widget), '');
    }
    await tester.ensureVisible(find.text('Save tagged copy'));
    await tester.tap(find.text('Save tagged copy'));
    await tester.pump();
    expect(find.text('Add at least one tag to save.'), findsOneWidget);
    expect(find.text('Save tagged copy'), findsOneWidget);
    expect(find.text('Preparing…'), findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('preview smart stats duplicates', (tester) async {
    final state = await setup(tester);
    state.player.playCounts.addAll({'0': 42, '1': 73, '2': 12, '4': 5});
    state.player.favorites.addAll({'1', '2'});
    state.smartPlaylists = [
      SmartPlaylist(
        name: 'Heavy rotation',
        rules: [SmartRule(field: SmartField.minPlays, number: 10)],
        sort: SmartSort.mostPlayed,
      ),
    ];
    // A duplicate copy of R U Mine? for the finder preview.
    final orig = state.songs[1];
    state.songs = [
      ...state.songs,
      Song(
        id: 'dup1',
        uri: 'content://dup1',
        path: '/Download/R U Mine.mp3',
        title: orig.title,
        artist: orig.artist,
        album: orig.album,
        albumId: orig.albumId,
        durationMs: orig.durationMs + 800,
        folder: '/Download',
        dateAdded: 9999,
      ),
    ];
    state.pill = [Section.home, Section.playlists];
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview-root'),
        child: EchoGlassApp(state: state, initialSection: Section.playlists),
      ),
    );
    await snap(tester, 'lists-smart');
    expect(find.text('Heavy rotation'), findsOneWidget);
    expect(find.text('New smart playlist'), findsOneWidget);

    Widget page(Widget child) => RepaintBoundary(
      key: const ValueKey('preview-root'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: state.seed,
            brightness: Brightness.dark,
          ).copyWith(primary: AppState.contrastAccent(state.seed, false)),
          extensions: [state.tokens],
        ),
        home: child,
      ),
    );
    await tester.pumpWidget(page(ListeningStatsScreen(state: state)));
    await snap(tester, 'listening-stats');
    expect(find.text('Total plays'), findsOneWidget);
    await tester.pumpWidget(page(DuplicatesScreen(state: state)));
    await snap(tester, 'duplicates');
    expect(find.text('Suggested keep'), findsOneWidget);
    await tester.pumpWidget(page(SmartPlaylistEditor(state: state)));
    await snap(tester, 'smart-editor');
    expect(find.text('Match all rules'), findsOneWidget);
  });

  test('light accent contrast-dark, dark accent light (1.0.8)', () {
    expect(
      AppState.contrastAccent(const Color(0xFFB9D6FE), true).computeLuminance(),
      lessThan(0.20),
    );
    expect(
      AppState.contrastAccent(
        const Color(0xFF1E3A8A),
        false,
      ).computeLuminance(),
      greaterThan(0.28),
    );
  });
}
