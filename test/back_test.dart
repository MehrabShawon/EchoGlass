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

  Future<AppState> setup(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await preloadGlass();
    tester.view.physicalSize = const Size(412 * 2, 915 * 2);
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
}
