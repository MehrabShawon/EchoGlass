// Screenshot previews generated on every build (CI uploads them as the
// `echoglass-screenshots` workflow artifact).
//
// These are NOT golden comparisons: nothing here fails when pixels change,
// so CI never goes red over a deliberate visual tweak. The PNGs land in
// `build/screenshots/` for a human/agent to eyeball before a release is
// judged on-device — ash-grey glass, missing surfaces and unreadable text
// should be caught here first.
//
// Coverage: the real LibraryScreen home (header, search lens, cards,
// song rows) with the floating navigation pill + now-playing circle
// over it (default 4 items, plus a 2-item customized pill), and the player
// controls composition (top pill/buttons, artwork, controls bar, bottom
// buttons) built from the same real Glass lens surfaces — each at glass
// 5% (clear liquid) and 100% (frosted).
//
// Limits of the test renderer, stated plainly:
//  * The refraction fragment shader is not supported in flutter_test, so
//    lens surfaces fall back to backdrop blur exactly as they do on a
//    device without shader-filter support. Rim/fill/frost still render.
//  * BackdropFilter blur renders in the software test renderer, but its
//    exact softness can differ slightly from Impeller on a phone.
//  * NowPlayingScreen reads live just_audio streams, which have no
//    platform player in tests; the player preview therefore composes
//    the identical Glass surfaces/layout instead of pumping it. The
//    home screen is the real LibraryScreen — nav pill and now-playing
//    circle included (the circle renders its static state when the
//    player is not initialised).
//  * Fonts: Roboto/MaterialIcons are loaded from the Flutter SDK cache
//    when found; otherwise text falls back to the test font and layout
//    widths differ from a phone.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:echoglass/controller.dart';
import 'package:echoglass/detail_header.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/library_screen.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/more_screens.dart';
import 'package:echoglass/nav_pill.dart';
import 'package:echoglass/theme.dart';
import 'package:echoglass/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _outDir = 'build/screenshots';

Song _song(int i) => Song(
  id: 'preview-$i',
  uri: 'preview://$i',
  path: '',
  title: 'Preview Track Number $i',
  artist: 'Artist ${i % 3 + 1}',
  album: 'Album ${i % 4 + 1}',
  folder: 'Music/Folder ${i % 2 + 1}',
  durationMs: 180000 + i * 17000,
  dateAdded: 1000 + i,
  genre: 'Preview',
  year: 2026,
);

AppController _controller(double percent) {
  final c = AppController();
  c.glass.percent = percent;
  c.loadingLibrary = false;
  c.permissionGranted = true;
  c.songs = [demoSong, for (var i = 1; i <= 8; i++) _song(i)];
  c.recentIds = [for (var i = 1; i <= 5; i++) 'preview-$i'];
  c.playCounts = {'preview-1': 12, 'preview-2': 7, 'preview-3': 3};
  c.favorites = {'preview-4', 'preview-5', 'preview-6'};
  // v1.1.7 playlist identity previews: descriptions + cover colours.
  c.playlists = [
    Playlist(
      'Night Drive',
      ['preview-1', 'preview-2', 'preview-3', 'preview-4'],
      description: 'Late roads, loud colours.',
      coverIndex: 0,
    ),
    Playlist(
      'Morning Focus',
      ['preview-5', 'preview-6'],
      description: 'Calm start, clear head.',
      coverIndex: 2,
    ),
    Playlist('Old Favourites', ['preview-7']),
  ];
  // A currently-playing row so previews show frosted-vs-liquid rows.
  c.queue = [c.songs[2]];
  c.queueIndex = 0;
  return c;
}

Future<void> _loadSdkFonts() async {
  // flutter_tester lives at <sdk>/bin/cache/artifacts/engine/<platform>/,
  // material fonts at <sdk>/bin/cache/artifacts/material_fonts/.
  final exe = File(Platform.resolvedExecutable);
  final candidates = <String>[
    '${exe.parent.path}/../../material_fonts',
    '${exe.parent.path}/../../../artifacts/material_fonts',
  ];
  for (final dir in candidates) {
    final roboto = File('$dir/Roboto-Regular.ttf');
    final icons = File('$dir/MaterialIcons-Regular.otf');
    try {
      if (roboto.existsSync()) {
        final loader = FontLoader('Roboto')
          ..addFont(roboto.readAsBytes().then((b) => ByteData.sublistView(b)));
        await loader.load();
      }
      if (icons.existsSync()) {
        final loader = FontLoader('MaterialIcons')
          ..addFont(icons.readAsBytes().then((b) => ByteData.sublistView(b)));
        await loader.load();
      }
    } catch (_) {
      // Best effort only; Ahem fallback still produces a usable preview.
    }
  }
}

Widget _app(AppController c, Widget home) {
  final scheme = schemeFromSeed(paletteSeeds.first.color);
  return GlassScope(
    settings: c.glass,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: Colors.black,
        fontFamily: 'Roboto',
      ),
      home: home,
    ),
  );
}

Widget _home(AppController c, {String section = 'home'}) {
  return Stack(
    children: [
      Positioned.fill(
        child: GlowBackdrop(song: demoSong, accent: accentOf(c)),
      ),
      LibraryScreen(c, showBackdrop: false, initialSection: section),
    ],
  );
}

/// Player controls composition from the real Glass lens surfaces, mirroring
/// NowPlayingScreen (top pill/buttons, artwork, controls bar, bottom row).
Widget _player(AppController c) {
  Widget lensButton(IconData icon, {double radius = 18}) => Glass(
    lens: true,
    radius: radius,
    child: IconButton(
      icon: Icon(icon, color: Colors.white),
      onPressed: () {},
    ),
  );
  return Scaffold(
    backgroundColor: Colors.black,
    body: Stack(
      fit: StackFit.expand,
      children: [
        GlowBackdrop(song: demoSong, accent: accentOf(c)),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              children: [
                Row(
                  children: [
                    lensButton(Icons.keyboard_arrow_down_rounded),
                    const Spacer(),
                    const Glass(
                      lens: true,
                      radius: 999,
                      padding: EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      child: Text(
                        'DEMO TRACK',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    const Spacer(),
                    lensButton(Icons.queue_music_rounded),
                  ],
                ),
                const SizedBox(height: 20),
                // Solid artwork-colour block offset behind the art,
                // mirroring NowPlayingScreen (v1.1.1).
                Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Positioned(
                      left: -48,
                      top: 24,
                      child: Container(
                        width: 156,
                        height: 156,
                        decoration: BoxDecoration(
                          color: HSLColor.fromColor(artworkAccentOf(c))
                              .withHue(
                                (HSLColor.fromColor(artworkAccentOf(c)).hue +
                                        42) %
                                    360,
                              )
                              .withSaturation(0.74)
                              .withLightness(0.42)
                              .toColor(),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Positioned(
                      right: -48,
                      bottom: 24,
                      child: Container(
                        width: 156,
                        height: 156,
                        decoration: BoxDecoration(
                          color: HSLColor.fromColor(artworkAccentOf(c))
                              .withHue(
                                (HSLColor.fromColor(artworkAccentOf(c)).hue -
                                        42) %
                                    360,
                              )
                              .withSaturation(0.74)
                              .withLightness(0.42)
                              .toColor(),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Artwork(c, demoSong, size: 300, radius: 32),
                  ],
                ),
                const SizedBox(height: 24),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'EchoGlass Demo — Letter Sync',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'EchoGlass • Built-in Demo',
                    style: TextStyle(color: Colors.white70, fontSize: 15),
                  ),
                ),
                const SizedBox(height: 18),
                WaveformSeekBar(
                  position: const Duration(seconds: 20),
                  duration: demoSong.duration,
                  accent: artworkAccentOf(c),
                  seedKey: '${demoSong.id}:${demoSong.durationMs}',
                  onSeek: (_) {},
                ),
                const SizedBox(height: 18),
                Glass(
                  lens: true,
                  radius: 36,
                  reflectionStrength: 1.2,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      const Icon(Icons.shuffle_rounded, color: Colors.white70),
                      const Icon(
                        Icons.skip_previous_rounded,
                        color: Colors.white,
                        size: 34,
                      ),
                      Icon(
                        Icons.pause_circle_filled_rounded,
                        color: c.scheme.primary,
                        size: 72,
                      ),
                      const Icon(
                        Icons.skip_next_rounded,
                        color: Colors.white,
                        size: 34,
                      ),
                      const Icon(Icons.repeat_rounded, color: Colors.white70),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    for (final (icon, label) in const [
                      (Icons.lyrics_rounded, 'Lyrics'),
                      (Icons.queue_music_rounded, 'Queue'),
                      (Icons.equalizer_rounded, 'Equalizer'),
                      (Icons.bedtime_outlined, 'Sleep'),
                      (Icons.more_horiz_rounded, 'More'),
                    ]) ...[
                      Expanded(
                        child: Glass(
                          lens: true,
                          radius: 20,
                          reflectionStrength: 1.1,
                          // Mirror of real _optionTile (v1.1.5 centred).
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 10,
                          ),
                          child: SizedBox(
                            width: double.infinity,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Icon(icon, color: Colors.white, size: 21),
                                const SizedBox(height: 3),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (label != 'More') const SizedBox(width: 8),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(_outDir);
    await dir.create(recursive: true);
    final file = File('$_outDir/$name.png');
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    // ignore: avoid_print
    print('screenshot: ${file.path} (${await file.length()} bytes)');
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(_loadSdkFonts);

  for (final percent in [5.0, 100.0]) {
    final tag = percent.toInt().toString().padLeft(3, '0');
    testWidgets('screenshot home glass $tag%', (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final c = _controller(percent);
      await tester.pumpWidget(
        RepaintBoundary(key: key, child: _app(c, _home(c))),
      );
      // Let staggered entrances finish; no pumpAndSettle (streams/timers).
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      final ex = tester.takeException();
      if (ex != null) {
        // Preview generation must not fail the build over a layout warning
        // in the test font; the PNG is the deliverable, judged by eye.
        // ignore: avoid_print
        print('screenshot home $tag% layout exception (ignored): $ex');
      }
      await _capture(tester, key, 'home-glass-$tag');
      expect(File('$_outDir/home-glass-$tag.png').existsSync(), isTrue);
    });

    testWidgets('screenshot player glass $tag%', (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final c = _controller(percent);
      await tester.pumpWidget(
        RepaintBoundary(key: key, child: _app(c, _player(c))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final ex = tester.takeException();
      if (ex != null) {
        // ignore: avoid_print
        print('screenshot player $tag% layout exception (ignored): $ex');
      }
      await _capture(tester, key, 'player-glass-$tag');
      expect(File('$_outDir/player-glass-$tag.png').existsSync(), isTrue);
    });

    testWidgets('screenshot music glass $tag%', (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final c = _controller(percent);
      c.navElements = ['home', 'songs', 'settings'];
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: _app(c, _home(c, section: 'songs')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      final ex = tester.takeException();
      if (ex != null) {
        // ignore: avoid_print
        print('screenshot music $tag% layout exception (ignored): $ex');
      }
      await _capture(tester, key, 'music-glass-$tag');
      expect(File('$_outDir/music-glass-$tag.png').existsSync(), isTrue);
    });
  }
  // v1.1.4: songs list with summary strip + letter fast-scroll rail
  // (40 songs so the rail shows), and the queue clarity screen.
  testWidgets('screenshot songs-rail glass 005%', (tester) async {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = _controller(5);
    c.navElements = ['home', 'songs', 'settings'];
    c.songs = [
      for (var i = 0; i < 40; i++)
        Song(
          id: 'rail-$i',
          uri: 'preview://rail-$i',
          path: '',
          title: '${String.fromCharCode(65 + (i % 26))} Preview Track $i',
          artist: 'Artist ${i % 5 + 1}',
          album: 'Album ${i % 4 + 1}',
          folder: 'Music',
          durationMs: 180000 + i * 9000,
          dateAdded: 1000 + i,
        ),
    ];
    c.queue = [c.songs[2]];
    c.queueIndex = 0;
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: _app(c, _home(c, section: 'songs')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 300));
    final ex = tester.takeException();
    if (ex != null) {
      // ignore: avoid_print
      print('screenshot songs-rail layout exception (ignored): $ex');
    }
    await _capture(tester, key, 'songs-rail-glass-005');
    expect(File('$_outDir/songs-rail-glass-005.png').existsSync(), isTrue);
  });

  testWidgets('screenshot queue glass 005%', (tester) async {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = _controller(5);
    c.queue = [for (var i = 1; i <= 7; i++) _song(i)];
    c.queueIndex = 2;
    await tester.pumpWidget(
      RepaintBoundary(key: key, child: _app(c, QueueScreen(c))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final ex = tester.takeException();
    if (ex != null) {
      // ignore: avoid_print
      print('screenshot queue layout exception (ignored): $ex');
    }
    await _capture(tester, key, 'queue-glass-005');
    expect(File('$_outDir/queue-glass-005.png').existsSync(), isTrue);
  });

  testWidgets('screenshot home 2-item nav pill glass 005%', (tester) async {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = _controller(5);
    c.navElements = ['home', 'settings'];
    await tester.pumpWidget(
      RepaintBoundary(key: key, child: _app(c, _home(c))),
    );
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 300));
    final ex = tester.takeException();
    if (ex != null) {
      // ignore: avoid_print
      print('screenshot nav2 layout exception (ignored): $ex');
    }
    await _capture(tester, key, 'home-nav2-glass-005');
    expect(File('$_outDir/home-nav2-glass-005.png').existsSync(), isTrue);
  });

  // v1.1.7: playlists tab with mosaic covers + descriptions.
  testWidgets('screenshot playlists glass 005%', (tester) async {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = _controller(5);
    c.navElements = ['home', 'playlists', 'settings'];
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: _app(c, _home(c, section: 'playlists')),
      ),
    );
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 300));
    final ex = tester.takeException();
    if (ex != null) {
      // ignore: avoid_print
      print('screenshot playlists layout exception (ignored): $ex');
    }
    await _capture(tester, key, 'playlists-glass-005');
    expect(File('$_outDir/playlists-glass-005.png').existsSync(), isTrue);
  });

  testWidgets('screenshot pill compact glass 005%', (tester) async {
    tester.view.physicalSize = const Size(824, 500);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = _controller(5);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: _app(
          c,
          Scaffold(
            backgroundColor: const Color(0xFF101018),
            body: Center(
              child: GlassNavPill(
                elements: c.navElements,
                selectedId: 'home',
                compact: true,
                onSelect: (_) {},
                onLongPress: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await _capture(tester, key, 'pill-compact-glass-005');
    expect(File('$_outDir/pill-compact-glass-005.png').existsSync(), isTrue);
  });

  testWidgets('screenshot pill compact centered', (tester) async {
    tester.view.physicalSize = const Size(824, 440);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = _controller(5);
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: _app(
          c,
          Scaffold(
            backgroundColor: const Color(0xFF141428),
            body: Stack(
              children: [
                // Centre guide + equal-margin proof.
                const Center(
                  child: SizedBox(
                    width: 1,
                    height: double.infinity,
                    child: ColoredBox(color: Color(0x55FFFFFF)),
                  ),
                ),
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 24,
                  child: GlassNavPill(
                    elements: c.navElements,
                    selectedId: 'home',
                    compact: true,
                    onSelect: (_) {},
                    onLongPress: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await _capture(tester, key, 'pill-compact-centered');
    expect(File('$_outDir/pill-compact-centered.png').existsSync(), isTrue);
  });

  // v1.1.8: Phonograph-style colour-header detail pages — album at
  // 5% + 100% glass, artist at 5%. Real GroupScreen, solid band,
  // floating glass Play all / Shuffle overlapping the band edge.
  for (final percent in [5.0, 100.0]) {
    final tag = percent.toInt().toString().padLeft(3, '0');
    testWidgets('screenshot album detail glass $tag%', (tester) async {
      tester.view.physicalSize = const Size(824, 1830);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      final c = _controller(percent);
      final songs = [
        for (var i = 1; i <= 8; i++)
          Song(
            id: 'album-$i',
            uri: 'preview://album-$i',
            path: '',
            title: 'Solid State Track $i',
            artist: 'The Colourists',
            album: 'Solid State',
            folder: 'Music/Solid State',
            durationMs: 190000 + i * 11000,
            dateAdded: 3000 + i,
            year: 2024,
          ),
      ];
      c.songs = songs;
      c.queue = [songs[1]];
      c.queueIndex = 0;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: _app(
            c,
            GroupScreen(
              c,
              title: 'Solid State',
              songs: songs,
              kind: GroupKind.album,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final ex = tester.takeException();
      if (ex != null) {
        // ignore: avoid_print
        print('screenshot album detail $tag% exception (ignored): $ex');
      }
      await _capture(tester, key, 'album-detail-glass-$tag');
      expect(File('$_outDir/album-detail-glass-$tag.png').existsSync(), isTrue);
    });
  }

  testWidgets('screenshot artist detail glass 005%', (tester) async {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = _controller(5);
    final songs = [
      for (var i = 1; i <= 8; i++)
        Song(
          id: 'artist-$i',
          uri: 'preview://artist-$i',
          path: '',
          title: 'Colourist Song $i',
          artist: 'The Colourists',
          album: i <= 4 ? 'Solid State' : 'Second Record',
          folder: 'Music/The Colourists',
          durationMs: 200000 + i * 9000,
          dateAdded: 4000 + i,
          year: 2024,
        ),
    ];
    c.songs = songs;
    c.queue = [songs[0]];
    c.queueIndex = 0;
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: _app(
          c,
          GroupScreen(
            c,
            title: 'The Colourists',
            songs: songs,
            kind: GroupKind.artist,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    final ex = tester.takeException();
    if (ex != null) {
      // ignore: avoid_print
      print('screenshot artist detail exception (ignored): $ex');
    }
    await _capture(tester, key, 'artist-detail-glass-005');
    expect(File('$_outDir/artist-detail-glass-005.png').existsSync(), isTrue);
  });
}
