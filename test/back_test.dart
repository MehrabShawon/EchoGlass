import 'package:echoglass/app.dart';
import 'package:echoglass/glass.dart';
import 'package:echoglass/main.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:echoglass/screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 1.0.5: Android back from a non-home tab goes home instead of
// closing the app; first back on home shows the glass toast;
// back with the player open closes the player route first.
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
    final controller = PlayerController(EchoAudioHandler(AudioPlayer()));
    final state = AppState(controller);
    final songs = [
      Song(
        id: '1',
        uri: 'content://media/1',
        path: '/music/R U Mine.mp3',
        title: 'R U Mine?',
        artist: 'Arctic Monkeys',
        album: 'AM',
        albumId: 1,
        durationMs: 201000,
        folder: '/music',
        dateAdded: 1000,
      ),
    ];
    await state.init(demoSongs: songs);
    controller.current = songs.first;
    controller.queueSongs = songs;
    return state;
  }

  testWidgets('back from Songs goes home, then toast on home', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      EchoGlassApp(state: state, initialSection: Section.music),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Songs'), findsWidgets);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('NOW ORBITING'), findsOneWidget);
    expect(find.text('Press back again to close'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Press back again to close'), findsOneWidget);
    // Let the 2s toast timer expire so no timer is left pending.
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Press back again to close'), findsNothing);
  });

  testWidgets('back closes the player route before section handling', (
    tester,
  ) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      EchoGlassApp(state: state, initialSection: Section.music),
    );
    await tester.pump(const Duration(milliseconds: 600));

    // Open the full player route (same call the capsule makes).
    openPlayer(tester.element(find.byType(Shell)), state);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('PLAYING FROM AM'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('PLAYING FROM AM'), findsNothing);
    // (Kicker uppercases 'Playing from AM' in the player.)
    // Still on Songs — the section back handling did not also run.
    expect(find.text('Songs'), findsWidgets);
  });

  testWidgets('Studio tips panel is discoverable', (tester) async {
    final state = await setup(tester);
    await tester.pumpWidget(
      EchoGlassApp(state: state, initialSection: Section.settings),
    );
    await tester.pump(const Duration(milliseconds: 600));
    for (
      var i = 0;
      i < 12 && find.text('TIPS & GESTURES').evaluate().isEmpty;
      i++
    ) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -500));
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('TIPS & GESTURES'), findsOneWidget);
    expect(find.textContaining('Swipe a song right'), findsOneWidget);
  });

  // Pass 19: 3-button navigation overlays the bottom of the
  // screen (viewPadding.bottom > 0); the capsule sat at
  // bottom: 18 underneath it. Capsule/toast/snackbar/rail
  // must all rise by the inset, and gesture nav (inset 0)
  // must keep the exact old geometry.
  testWidgets('capsule, toast, snackbar clear the system nav bar', (
    tester,
  ) async {
    final state = await setup(tester);
    await tester.pumpWidget(EchoGlassApp(state: state));
    await tester.pump(const Duration(milliseconds: 600));

    Rect capsuleRect() => tester.getRect(
      find
          .ancestor(
            of: find.text('R U Mine?').last,
            matching: find.byType(GlassSurface),
          )
          .first,
    );
    // Gesture nav: capsule bottom margin is exactly 18.
    expect(capsuleRect().bottom, closeTo(915 - 18, 0.01));

    Future<double> snackTextBottom() async {
      final ctx = tester.element(find.byType(Shell));
      ScaffoldMessenger.of(ctx)
          .showSnackBar(const SnackBar(content: Text('Nav check')));
      await tester.pump(const Duration(milliseconds: 600));
      final bottom = tester.getRect(find.text('Nav check')).bottom;
      ScaffoldMessenger.of(ctx).hideCurrentSnackBar();
      await tester.pump(const Duration(milliseconds: 600));
      return bottom;
    }

    final snackBottom0 = await snackTextBottom();

    // 3-button nav: 96 physical px at DPR 2 = 48 logical.
    tester.view.viewPadding = const FakeViewPadding(bottom: 96);
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      capsuleRect().bottom,
      closeTo(915 - 18 - 48, 0.01),
      reason: 'capsule floats above the nav bar',
    );
    final snackBottom48 = await snackTextBottom();
    expect(
      snackBottom0 - snackBottom48,
      closeTo(48, 0.01),
      reason: 'snackbar rises with the capsule it clears',
    );
    expect(
      snackBottom48,
      lessThan(capsuleRect().top),
      reason: 'snackbar still clears the raised capsule',
    );

    // Exit toast sits above the raised capsule too.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    final toast = tester.getRect(find.text('Press back again to close'));
    expect(toast.bottom, lessThan(capsuleRect().top));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('rail reserve rises with the nav inset on short screens', (
    tester,
  ) async {
    final state = await setup(tester, size: const Size(412, 460));
    await tester.pumpWidget(EchoGlassApp(state: state));
    await tester.pump(const Duration(milliseconds: 600));

    // Rail settings icon (the header Studio orb shares the
    // icon and comes first in the tree; labels hide when the
    // rail shrinks, the icon does not).
    Rect railRect() => tester.getRect(
      find
          .ancestor(
            of: find.byType(SymmetricalTuneIcon).last,
            matching: find.byType(GlassSurface),
          )
          .first,
    );
    Rect capsuleRect() => tester.getRect(
      find
          .ancestor(
            of: find.text('R U Mine?').last,
            matching: find.byType(GlassSurface),
          )
          .first,
    );

    expect(capsuleRect().bottom, closeTo(460 - 18, 0.01));
    expect(
      railRect().bottom,
      lessThanOrEqualTo(capsuleRect().top + 0.01),
      reason: 'rail clears the capsule at inset 0',
    );
    final railBottom0 = railRect().bottom;

    tester.view.viewPadding = const FakeViewPadding(bottom: 96);
    await tester.pump(const Duration(milliseconds: 600));
    expect(capsuleRect().bottom, closeTo(460 - 18 - 48, 0.01));
    expect(
      railBottom0 - railRect().bottom,
      closeTo(48, 0.01),
      reason: 'rail bottom edge rises by the full inset',
    );
    expect(
      railRect().bottom,
      lessThanOrEqualTo(capsuleRect().top + 0.01),
      reason: 'rail still clears the raised capsule',
    );
    expect(tester.takeException(), isNull);
  });
}
