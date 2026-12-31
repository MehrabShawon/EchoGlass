import 'package:echoglass/app.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/main.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:echoglass/player_screen.dart';
import 'package:echoglass/screens.dart'
    show DuplicatesScreen, ListeningStatsScreen, SmartPlaylistEditor, songMenu;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Accessibility + responsive pass: semantics labels/roles,
/// 48dp targets, keyboard focus, text scaling, and
/// small/landscape/split layouts with sheets open.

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

/// Labels in accessibility traversal order: siblings with an
/// OrdinalSortKey are visited in key order (as TalkBack does),
/// everything else in tree order.
List<String> semanticsLabels(WidgetTester tester) {
  final labels = <String>[];
  void walk(SemanticsNode node) {
    if (node.label.isNotEmpty) labels.add(node.label);
    final children = <SemanticsNode>[];
    node.visitChildren((child) {
      children.add(child);
      return true;
    });
    final indexed = children.indexed.toList()
      ..sort((a, b) {
        final ka = a.$2.sortKey;
        final kb = b.$2.sortKey;
        if (ka is OrdinalSortKey && kb is OrdinalSortKey) {
          final byOrder = ka.order.compareTo(kb.order);
          if (byOrder != 0) return byOrder;
        }
        return a.$1.compareTo(b.$1);
      });
    for (final (_, child) in indexed) {
      walk(child);
    }
  }

  walk(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
  return labels;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> setup(
    WidgetTester tester, {
    Size size = const Size(412, 915),
  }) async {
    SharedPreferences.setMockInitialValues({});
    await preloadGlass();
    tester.view.physicalSize = Size(size.width * 2, size.height * 2);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = PlayerController(EchoAudioHandler(AudioPlayer()));
    final state = AppState(controller);
    await state.init(demoSongs: demoSongs());
    controller.current = state.songs[1];
    controller.seed = const Color(0xFFEC4899);
    controller.queueSongs = state.songs;
    return state;
  }

  Widget harness(AppState state, Widget child) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: state.seed,
        brightness: state.resolvedBrightness,
      ).copyWith(primary: state.accent),
      extensions: [state.tokens],
    ),
    home: Scaffold(body: child),
  );

  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> teardownApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  testWidgets('orb/chip: single label, button role, 48dp target, keyboard', (
    tester,
  ) async {
    final state = await setup(tester);
    var orbTaps = 0;
    var chipTaps = 0;
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      harness(
        state,
        Column(
          children: [
            GlassOrb(
              state: state,
              icon: Icons.tune_rounded,
              size: 40,
              tooltip: 'Lyrics tools',
              onTap: () => orbTaps++,
            ),
            GlassChip(
              state: state,
              label: 'Sort by title',
              onTap: () => chipTaps++,
            ),
            GlassChip(
              state: state,
              label: '8 songs match',
              info: true,
              onTap: null,
            ),
            GlassOrb(
              state: state,
              icon: Icons.blur_circular_rounded,
              size: 58,
              onTap: null,
            ),
          ],
        ),
      ),
    );
    await settle(tester);

    // 40px visual orb, 48px target.
    final orb = find.bySemanticsLabel('Lyrics tools');
    expect(orb, findsOneWidget);
    expect(tester.getSize(orb).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(orb).height, greaterThanOrEqualTo(48));
    expect(
      tester.getSemantics(orb),
      matchesSemantics(
        label: 'Lyrics tools',
        isButton: true,
        hasTapAction: true,
      ),
    );
    // Chip label announced once, not 'Sort by title\nSort by title'.
    final chip = find.bySemanticsLabel('Sort by title');
    expect(chip, findsOneWidget);
    expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
    expect(
      tester.getSemantics(chip),
      matchesSemantics(
        label: 'Sort by title',
        isButton: true,
        hasTapAction: true,
      ),
    );
    // Disabled/info chip is text, not a dead button; decorative
    // orb creates no node at all.
    expect(
      tester.getSemantics(find.bySemanticsLabel('8 songs match')),
      matchesSemantics(label: '8 songs match', isButton: false),
    );
    expect(semanticsLabels(tester).where((l) => l.isEmpty), isEmpty);

    // Keyboard: Tab reaches the orb, Enter activates; Tab again
    // reaches the chip, Space activates.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(orbTaps, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(chipTaps, 1);
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('song row: one button node, options as custom action', (
    tester,
  ) async {
    final state = await setup(tester);
    state.player.favorites.add('2');
    var more = 0;
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      harness(
        state,
        Align(
          alignment: Alignment.topCenter,
          child: GlassSongRow(
            state: state,
            song: state.songs[2],
            playing: false,
            railInset: false,
            onTap: () {},
            onMore: () => more++,
          ),
        ),
      ),
    );
    await settle(tester);
    final label = semanticsLabels(tester)
        .singleWhere((l) => l.contains('Song Number 2'));
    expect(label, contains('by Artist 2'));
    expect(label, contains('favorite'));
    final node = tester.getSemantics(find.bySemanticsLabel(label));
    expect(
      node,
      matchesSemantics(
        label: label,
        isButton: true,
        hasTapAction: true,
        hasLongPressAction: true,
      ),
    );
    final actionIds = node.getSemanticsData().customSemanticsActionIds!;
    final actionLabels = [
      for (final id in actionIds) CustomSemanticsAction.getAction(id)!.label,
    ];
    expect(actionLabels, contains('Song options'));
    tester.binding.pipelineOwner.semanticsOwner!.performAction(
      node.id,
      SemanticsAction.customAction,
      actionIds[actionLabels.indexOf('Song options')],
    );
    expect(more, 1);
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('shell: labels, rail selection, order, tap-target guidelines', (
    tester,
  ) async {
    final state = await setup(tester);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(EchoGlassApp(state: state));
    await settle(tester);
    expect(tester.takeException(), isNull);

    final labels = semanticsLabels(tester);
    // Decorative backdrop word is not read aloud.
    expect(labels, isNot(contains('ARTIST 1')));
    // Rail items are labelled buttons with selection, capsule
    // transport is labelled, title opens the player.
    for (final name in ['Songs', 'Albums']) {
      expect(
        tester.getSemantics(find.bySemanticsLabel(name)),
        matchesSemantics(
          label: name,
          isButton: true,
          hasTapAction: true,
          hasSelectedState: true,
        ),
        reason: name,
      );
    }
    expect(
      tester.getSemantics(find.bySemanticsLabel('Orbit')),
      matchesSemantics(
        label: 'Orbit',
        isButton: true,
        hasTapAction: true,
        hasSelectedState: true,
        isSelected: true,
      ),
    );
    expect(
      labels.any((l) => l.startsWith('Now playing: Song Number 1')),
      isTrue,
    );
    for (final name in ['Previous track', 'Next track']) {
      expect(find.bySemanticsLabel(name), findsWidgets, reason: name);
    }
    expect(
      labels.any((l) => l == 'Play' || l == 'Pause'),
      isTrue,
      reason: 'capsule play/pause labelled: $labels',
    );
    // Adjacent chips / header orb are separate stops, not one
    // merged node; capsule prev/next survive as their own stops
    // (home transport + capsule = 2 each).
    expect(labels, containsAll(['Favorites', 'Recent', 'Orbital']));
    expect(labels.where((l) => l == 'Previous track').length, 2);
    expect(labels.where((l) => l == 'Next track').length, 2);
    expect(labels, contains('Playback progress'));
    // Focus order: header (Studio) before content, rail and
    // capsule after it.
    expect(labels.indexOf('Studio'), lessThan(labels.indexOf('Orbit')));
    expect(labels.lastIndexOf('Studio'), greaterThan(labels.indexOf('Orbit')));
    expect(
      labels.indexWhere((l) => l.startsWith('Now playing:')),
      greaterThan(labels.lastIndexOf('Studio')),
    );

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('player: transport/dock/seek semantics', (tester) async {
    final state = await setup(tester);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(harness(state, PlayerScreen(state: state)));
    await settle(tester);
    expect(tester.takeException(), isNull);
    for (final name in [
      'Close player',
      'Favorite',
      'Shuffle',
      'Previous track',
      'Next track',
      'Repeat off',
      'Lyrics',
      'Queue',
      'Sleep timer',
    ]) {
      expect(find.bySemanticsLabel(name), findsOneWidget, reason: name);
    }
    expect(
      semanticsLabels(tester).any((l) => l.startsWith('Speed and pitch')),
      isTrue,
    );
    final seek = tester.getSemantics(find.bySemanticsLabel('Seek'));
    expect(seek.getSemanticsData().flagsCollection.isSlider, isTrue);
    expect(seek.value, contains('of'));
    expect(seek.getSemanticsData().hasAction(SemanticsAction.increase), isTrue);
    expect(seek.getSemanticsData().hasAction(SemanticsAction.decrease), isTrue);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('lyric line is one seek button, not spelled letters', (
    tester,
  ) async {
    final state = await setup(tester);
    state.editedLyrics[state.songs[1].id] =
        '[00:01.00]Hello brave new world\n[00:05.00]Second line here';
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(harness(state, PlayerScreen(state: state)));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Lyrics'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    final labels = semanticsLabels(tester);
    expect(
      labels.any((l) => l.startsWith('Hello brave new world, seek to')),
      isTrue,
      reason: '$labels',
    );
    expect(labels, isNot(contains('H')));
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('settings: named accents, slider values, switch limits', (
    tester,
  ) async {
    final state = await setup(tester);
    state.pill = [
      Section.home,
      Section.music,
      Section.albums,
      Section.artists,
      Section.playlists,
    ];
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      EchoGlassApp(state: state, initialSection: Section.settings),
    );
    await settle(tester);
    expect(tester.takeException(), isNull);
    for (final name in ['Purple', 'Blue', 'Teal', 'Pink']) {
      expect(
        find.bySemanticsLabel('Accent colour: $name'),
        findsOneWidget,
        reason: name,
      );
      expect(
        tester.getSize(find.bySemanticsLabel('Accent colour: $name')).width,
        greaterThanOrEqualTo(48),
      );
    }
    // Slider announces what it controls, not a bare percent.
    final values = <String>[];
    void walk(SemanticsNode node) {
      if (node.value.isNotEmpty) values.add(node.value);
      node.visitChildren((c) {
        walk(c);
        return true;
      });
    }

    walk(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
    expect(values.any((v) => v.startsWith('Glass intensity')), isTrue);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    // Rail chooser at the 5-section limit: unselected switches
    // are disabled, not silently ignoring taps.
    await tester.scrollUntilVisible(
      find.text('Genres'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Genres')),
      matchesSemantics(
        label: 'Genres',
        hasEnabledState: true,
        isEnabled: false,
        hasSelectedState: true,
        hasToggledState: true,
      ),
    );
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('music: search field and clear button labelled', (tester) async {
    final state = await setup(tester);
    state.query = 'Song';
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      EchoGlassApp(state: state, initialSection: Section.music),
    );
    await settle(tester);
    expect(tester.takeException(), isNull);
    final labels = semanticsLabels(tester);
    expect(
      labels.any((l) => l.contains('Search title, artist, album, genre')),
      isTrue,
      reason: '$labels',
    );
    expect(find.bySemanticsLabel('Clear search'), findsOneWidget);
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('text scaling honoured to 1.6x, capped beyond', (tester) async {
    final state = await setup(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    await tester.pumpWidget(EchoGlassApp(state: state));
    await settle(tester);
    final context = tester.element(find.byType(Shell));
    expect(MediaQuery.textScalerOf(context).scale(10), 16);
    expect(tester.takeException(), isNull);
    await teardownApp(tester);
  });

  for (final (name, size) in [
    ('small', const Size(320, 568)),
    ('landscape', const Size(915, 412)),
    ('split', const Size(412, 460)),
  ]) {
    testWidgets('$name + 1.6x text: shell sections and player fit', (
      tester,
    ) async {
      final state = await setup(tester, size: size);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      for (final section in [
        Section.home,
        Section.music,
        Section.albums,
        Section.playlists,
        Section.settings,
      ]) {
        state.pill = [Section.home, section];
        await tester.pumpWidget(
          EchoGlassApp(state: state, initialSection: section),
        );
        await settle(tester);
        expect(tester.takeException(), isNull, reason: '$name $section');
      }
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: const TextScaler.linear(1.6),
          ),
          child: harness(state, PlayerScreen(state: state)),
        ),
      );
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$name player');
      await teardownApp(tester);
    });
  }

  testWidgets('landscape sheets scroll instead of overflowing', (tester) async {
    final state = await setup(tester, size: const Size(915, 412));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await tester.pumpWidget(EchoGlassApp(state: state));
    await settle(tester);
    // Song menu: 7 rows in a 412px-tall window.
    songMenu(tester.element(find.byType(Shell)), state, state.songs[2]);
    await settle(tester);
    expect(tester.takeException(), isNull, reason: 'song menu');
    // Sheet is capped/centred on wide screens, not full-width.
    expect(
      tester.getRect(find.byType(ListTile).first).width,
      lessThanOrEqualTo(640),
    );
    await tester.scrollUntilVisible(
      find.text('Song details'),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Song details'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);

    // Player sheets: sleep + speed.
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(915, 412),
          textScaler: TextScaler.linear(1.6),
        ),
        child: harness(state, PlayerScreen(state: state)),
      ),
    );
    await settle(tester);
    final handle = tester.ensureSemantics();
    await tester.tap(find.bySemanticsLabel('Sleep timer'));
    await settle(tester);
    expect(tester.takeException(), isNull, reason: 'sleep sheet');
    expect(find.text('Sleep timer'), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Close'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Queue'));
    await settle(tester);
    expect(tester.takeException(), isNull, reason: 'queue sheet');
    expect(
      semanticsLabels(tester)
          .any((l) => l.startsWith('Song Number 2 by Artist 2')),
      isTrue,
    );
    await tester.tap(find.bySemanticsLabel('Close'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel(RegExp('Speed and pitch.*')));
    await settle(tester);
    expect(tester.takeException(), isNull, reason: 'speed sheet');
    expect(find.text('Speed & pitch'), findsOneWidget);
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('group grid grows columns in landscape, 2-up in portrait', (
    tester,
  ) async {
    Future<int> firstRowTiles(Size size) async {
      final state = await setup(tester, size: size);
      state.pill = [Section.home, Section.albums];
      await tester.pumpWidget(
        EchoGlassApp(state: state, initialSection: Section.albums),
      );
      await settle(tester);
      expect(tester.takeException(), isNull);
      final rects = [
        for (final e in find.byType(A11yButton).evaluate())
          tester.getRect(find.byWidget(e.widget)),
      ].where((r) => r.width > 80 && r.height > 80).toList();
      final top = rects.map((r) => r.top).reduce((a, b) => a < b ? a : b);
      final count = rects.where((r) => (r.top - top).abs() < 2).length;
      await teardownApp(tester);
      return count;
    }

    expect(await firstRowTiles(const Size(412, 915)), 2);
    expect(await firstRowTiles(const Size(915, 412)), greaterThan(2));
  });

  testWidgets('rail labels survive when rail text hides (short screen)', (
    tester,
  ) async {
    final state = await setup(tester, size: const Size(915, 412));
    state.pill = [
      Section.home,
      Section.music,
      Section.albums,
      Section.playlists,
      Section.settings,
    ];
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(EchoGlassApp(state: state));
    await settle(tester);
    expect(tester.takeException(), isNull);
    for (final name in ['Orbit', 'Songs', 'Albums', 'Lists']) {
      expect(find.bySemanticsLabel(name), findsOneWidget, reason: name);
    }
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('rail items take keyboard focus with a visible ring', (
    tester,
  ) async {
    final state = await setup(tester);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(EchoGlassApp(state: state));
    await settle(tester);
    // Tab through the shell until a focus ring (2.5px border)
    // appears inside the rail zone on the right edge; rail
    // items used to be InkWell-only with no ring and no
    // Enter/Space activation.
    var ringInRail = false;
    for (var i = 0; i < 40 && !ringInRail; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final rings = find.byWidgetPredicate((w) {
        if (w is! DecoratedBox) return false;
        final d = w.decoration;
        return d is BoxDecoration &&
            d.border != null &&
            d.border!.top.width == 2.5;
      });
      for (final e in rings.evaluate()) {
        final center = tester.getCenter(find.byWidget(e.widget));
        if (center.dx > 412 - 90) ringInRail = true;
      }
    }
    expect(ringInRail, isTrue, reason: 'no focus ring reached the rail');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(tester.takeException(), isNull);
    handle.dispose();
    await teardownApp(tester);
  });

  testWidgets('pushed pages fit small screen at 1.6x text', (tester) async {
    final state = await setup(tester, size: const Size(320, 568));
    for (final page in [
      SmartPlaylistEditor(state: state),
      ListeningStatsScreen(state: state),
      DuplicatesScreen(state: state),
    ]) {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 568),
            textScaler: TextScaler.linear(1.6),
          ),
          child: harness(state, page),
        ),
      );
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '${page.runtimeType}');
    }
    await teardownApp(tester);
  });

  testWidgets('reduced motion zeroes durations; toggles announce toggled', (
    tester,
  ) async {
    late Duration reduced;
    late Duration normal;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(
          builder: (context) {
            reduced = motionDuration(
              context,
              const Duration(milliseconds: 900),
            );
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          normal = motionDuration(context, const Duration(milliseconds: 900));
          return const SizedBox();
        },
      ),
    );
    expect(reduced, Duration.zero);
    expect(normal, const Duration(milliseconds: 900));

    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: A11yButton(
            label: 'Shuffle',
            toggled: true,
            onTap: () {},
            child: const Icon(Icons.shuffle_rounded),
          ),
        ),
      ),
    );
    final node = tester.getSemantics(find.bySemanticsLabel('Shuffle'));
    expect(node.hasFlag(SemanticsFlag.hasToggledState), isTrue);
    expect(node.hasFlag(SemanticsFlag.isToggled), isTrue);
    handle.dispose();
  });

  // ---- Pass 18: fixed chrome at 1.6x / short heights ----------

  testWidgets('player dock grows with text instead of shrinking it', (
    tester,
  ) async {
    Future<({double dock, double text})> measure(double scale) async {
      // Wide: dock quarters are roomy, so only the dock height
      // (not label width) can FittedBox-shrink the label.
      final state = await setup(tester, size: const Size(915, 915));
      // Drive text scale through the platform dispatcher, as
      // Android large-text does.
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpWidget(harness(state, PlayerScreen(state: state)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'scale $scale');
      final dock = tester.getRect(
        find
            .ancestor(
              of: find.text('Lyrics'),
              matching: find.byType(GlassSurface),
            )
            .first,
      );
      final text = tester.getRect(find.text('Lyrics'));
      await teardownApp(tester);
      return (dock: dock.height, text: text.height);
    }

    final normal = await measure(1.0);
    final large = await measure(1.6);
    expect(normal.dock, closeTo(58, 0.5));
    expect(large.dock, greaterThan(62), reason: 'dock $large vs $normal');
    expect(
      large.text / normal.text,
      greaterThan(1.4),
      reason: 'dock label $large vs $normal',
    );
  });

  for (final (name, size) in [
    ('landscape', const Size(915, 412)),
    ('tiny split', const Size(412, 360)),
  ]) {
    testWidgets('player + lyrics fit $name at 1.6x text', (tester) async {
      final state = await setup(tester, size: size);
      state.editedLyrics[state.songs[1].id] =
          '[00:01.00]Hello brave new world\n[00:05.00]Second line here';
      final handle = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      await tester.pumpWidget(harness(state, PlayerScreen(state: state)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$name disc');
      // Dock fully inside the viewport, targets still >=48dp.
      final dock = tester.getRect(find.bySemanticsLabel('Lyrics'));
      expect(dock.bottom, lessThanOrEqualTo(size.height), reason: '$dock');
      expect(dock.height, greaterThanOrEqualTo(48));
      // Lyrics panel must not overflow its Expanded slot.
      await tester.tap(find.bySemanticsLabel('Lyrics'));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$name lyrics');
      expect(
        semanticsLabels(tester)
            .any((l) => l.startsWith('Hello brave new world, seek to')),
        isTrue,
      );
      expect(
        tester.getRect(find.bySemanticsLabel('Queue')).bottom,
        lessThanOrEqualTo(size.height),
      );
      handle.dispose();
      await teardownApp(tester);
    });
  }

  testWidgets('player transport targets do not overlap at 320 wide', (
    tester,
  ) async {
    // 915 tall: non-compact transport (58px prev/next in a 56px slot).
    final state = await setup(tester, size: const Size(320, 915));
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(harness(state, PlayerScreen(state: state)));
    await settle(tester);
    expect(tester.takeException(), isNull);
    final rects = [
      for (final name in [
        'Shuffle',
        'Previous track',
        'Play',
        'Next track',
        'Repeat off',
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
      expect(rects[i].height, greaterThanOrEqualTo(48));
    }
    // Orbs stay true circles, not ellipses squeezed by the slot.
    for (final name in ['Previous track', 'Play', 'Next track']) {
      final orb = tester.getRect(
        find.ancestor(
          of: find.bySemanticsLabel(name),
          matching: find.byType(GlassOrb),
        ),
      );
      expect(orb.width, closeTo(orb.height, 0.5), reason: '$name orb $orb');
    }
    handle.dispose();
    await teardownApp(tester);
  });

  for (final (name, size) in [
    ('landscape', const Size(915, 412)),
    ('tiny split', const Size(412, 360)),
  ]) {
    testWidgets('empty lyrics fit $name at 1.6x text', (tester) async {
      final state = await setup(tester, size: size);
      // No sidecar/embedded lyrics on the native channel.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('echoglass/media'),
        (call) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('echoglass/media'),
          null,
        ),
      );
      final handle = tester.ensureSemantics();
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      await tester.pumpWidget(harness(state, PlayerScreen(state: state)));
      await settle(tester);
      await tester.tap(find.bySemanticsLabel('Lyrics'));
      await settle(tester);
      // Sidecar/embedded channel lookups resolve on real async.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$name empty lyrics');
      expect(find.text('No lyrics found for this song'), findsOneWidget);
      handle.dispose();
      await teardownApp(tester);
    });
  }

  testWidgets('disabled chip announces disabled button', (tester) async {
    final state = await setup(tester);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      harness(state, GlassChip(state: state, label: 'Bass', onTap: null)),
    );
    await settle(tester);
    final node = tester.getSemantics(find.bySemanticsLabel('Bass'));
    expect(node.hasFlag(SemanticsFlag.isButton), isTrue);
    expect(node.hasFlag(SemanticsFlag.hasEnabledState), isTrue);
    expect(node.hasFlag(SemanticsFlag.isEnabled), isFalse);
    handle.dispose();
    await teardownApp(tester);
  });
}
