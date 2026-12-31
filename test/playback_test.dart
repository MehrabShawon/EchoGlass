import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:echoglass/app.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song mkSong(int i, {int durationMs = 180000}) => Song(
  id: '$i',
  uri: 'content://media/$i',
  path: '/music/track $i.mp3',
  title: 'Track $i',
  artist: 'Artist',
  album: 'Album',
  albumId: 1,
  durationMs: durationMs,
  folder: '/music',
  dateAdded: 1700000000 + i,
  genre: '',
  year: 2020,
);

PlayerController mkController() =>
    PlayerController(EchoAudioHandler(AudioPlayer()))..listenIndex();

/// Default just_audio main-channel mock: init is a no-op and
/// per-player calls fail as load errors (the corrupt-file
/// path most tests exercise).
void installDefaultJustAudioMock(TestDefaultBinaryMessenger messenger) {
  messenger.setMockMethodCallHandler(
    const MethodChannel('com.ryanheise.just_audio.methods'),
    (call) async =>
        call.method.startsWith('dispose') ? <String, dynamic>{} : null,
  );
}

/// Opt-in fake just_audio platform on the same method-channel
/// seam: per-player channels (named by the id in the init
/// call) answer load/seek/play/etc. and emit ready playback
/// events, like a device would. Tests that need activation of
/// a pending restore to actually succeed (seek landing,
/// queue mutation, error recovery) install this; the rest
/// keep the failing-platform default above.
class FakePlayerPlatform {
  FakePlayerPlatform(this.messenger);
  final TestDefaultBinaryMessenger messenger;

  Duration loadDelay = Duration.zero;
  Duration pauseDelay = Duration.zero;
  Duration mutationDelay = Duration.zero;
  bool failNextMutation = false;
  bool failSetVolume = false;
  int loadCount = 0;
  int _errorCode = 4000;
  MockStreamHandlerEventSink? _events;
  int _index = 0;
  int _positionUs = 0;

  void install() {
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          final id = (call.arguments as Map)['id'] as String;
          _registerPlayer(id);
          return null;
        }
        return call.method.startsWith('dispose') ? <String, dynamic>{} : null;
      },
    );
  }

  void restore() => installDefaultJustAudioMock(messenger);

  void _registerPlayer(String id) {
    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.events.$id'),
      MockStreamHandler.inline(
        onListen: (args, sink) => _events = sink,
        onCancel: (args) {},
      ),
    );
    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.data.$id'),
      MockStreamHandler.inline(onListen: (args, sink) {}, onCancel: (args) {}),
    );
    messenger.setMockMethodCallHandler(
      MethodChannel('com.ryanheise.just_audio.methods.$id'),
      (call) async {
        final args = (call.arguments as Map?) ?? const {};
        switch (call.method) {
          case 'load':
            loadCount++;
            if (loadDelay > Duration.zero) {
              await Future<void>.delayed(loadDelay);
            }
            _index = (args['initialIndex'] as int?) ?? 0;
            _positionUs = (args['initialPosition'] as int?) ?? 0;
            _emitReady();
            return {'duration': 180000000};
          case 'seek':
            _index = (args['index'] as int?) ?? _index;
            _positionUs = (args['position'] as int?) ?? 0;
            _emitReady();
            return <String, dynamic>{};
          case 'pause':
            if (pauseDelay > Duration.zero) {
              await Future<void>.delayed(pauseDelay);
            }
            return <String, dynamic>{};
          case 'concatenatingInsertAll':
          case 'concatenatingRemoveRange':
            if (mutationDelay > Duration.zero) {
              await Future<void>.delayed(mutationDelay);
            }
            if (failNextMutation) {
              failNextMutation = false;
              throw PlatformException(code: 'mut', message: 'mutation failed');
            }
            return <String, dynamic>{};
          case 'setVolume':
            if (failSetVolume) {
              throw PlatformException(code: 'vol', message: 'no volume');
            }
            return <String, dynamic>{};
          default:
            return <String, dynamic>{};
        }
      },
    );
  }

  Map<String, dynamic> _event({required int processingState, int? errorCode}) =>
      {
        'processingState': processingState,
        'updateTime': DateTime.now().millisecondsSinceEpoch,
        'updatePosition': _positionUs,
        'bufferedPosition': _positionUs,
        'duration': 180000000,
        'icyMetadata': null,
        'currentIndex': _index,
        'androidAudioSessionId': null,
        'errorCode': errorCode,
        'errorMessage': errorCode == null ? null : 'fake decoder error',
      };

  void _emitReady() => _events?.success(_event(processingState: 3));

  /// Decoder error on the current track (idle + error code,
  /// as ExoPlayer reports it). Codes vary: just_audio
  /// distinct()s identical error tuples.
  void emitError(int index) {
    _index = index;
    _events?.success(_event(processingState: 0, errorCode: ++_errorCode));
  }
}

/// Equalizer whose parameters future the test completes by
/// hand, counting how often the controller touches it (each
/// touch in eqParameters() used to attach another activation
/// listener to the same pending future).
class FakeEqualizer extends AndroidEqualizer {
  final completer = Completer<AndroidEqualizerParameters>();
  int parameterAccesses = 0;
  int setEnabledCalls = 0;

  @override
  Future<AndroidEqualizerParameters> get parameters {
    parameterAccesses++;
    return completer.future;
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    setEnabledCalls++;
  }
}

/// Poll until [cond] holds or [timeout] passes (async platform
/// recovery has no single future to await from a test).
Future<void> waitFor(
  bool Function() cond, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!cond() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Native media channel + just_audio main channel: no device
  // in tests, so permission is denied, artwork is absent, and
  // platform player init is a no-op (per-player calls then fail
  // as load errors, which is the corrupt-file path).
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('echoglass/media'),
    (call) async => switch (call.method) {
      'hasPermission' || 'requestPermission' => false,
      'updateWidget' || 'requestNotificationPermission' => true,
      _ => null,
    },
  );
  installDefaultJustAudioMock(messenger);

  group('OrbitalShuffleOrder', () {
    test('play-next insert lands right after current in play order', () {
      final order = OrbitalShuffleOrder(random: Random(7))
        ..insert(0, 6)
        ..shuffle(initialIndex: 2);
      final before = List.of(order.indices);
      // Insert a new list item at position 3 (after current 2).
      order.insertAfterCurrent(2);
      order.insert(3, 1);
      final pos = order.indices.indexOf(2);
      expect(order.indices[pos + 1], 3, reason: 'plays next under shuffle');
      expect(order.indices.toSet(), {0, 1, 2, 3, 4, 5, 6});
      // Relative order of the old tracks is preserved.
      final oldRelative = order.indices
          .where((i) => i != 3)
          .map((i) => i > 3 ? i - 1 : i)
          .toList();
      expect(oldRelative, before);
    });

    test('plain insert appends to play order, never random/before', () {
      final order = OrbitalShuffleOrder(random: Random(7))
        ..insert(0, 5)
        ..shuffle(initialIndex: 0);
      order.appendNext();
      order.insert(5, 1);
      expect(order.indices.last, 5);
      // Even without the hint, inserts append (add-to-queue).
      order.insert(6, 1);
      expect(order.indices.last, 6);
    });

    test('removeRange keeps a valid permutation', () {
      final order = OrbitalShuffleOrder(random: Random(3))
        ..insert(0, 8)
        ..shuffle(initialIndex: 4);
      order.removeRange(2, 5);
      expect(order.indices.length, 5);
      expect(order.indices.toSet(), {0, 1, 2, 3, 4});
    });

    test('restoreOrder only accepts exact permutations', () {
      final order = OrbitalShuffleOrder()..insert(0, 4);
      order.restoreOrder([2, 0, 3, 1]);
      expect(order.indices, [2, 0, 3, 1]);
      order.restoreOrder([2, 0, 3, 3]);
      expect(order.indices, [2, 0, 3, 1], reason: 'duplicate rejected');
      order.restoreOrder([0, 1]);
      expect(order.indices, [2, 0, 3, 1], reason: 'wrong length rejected');
    });

    test('shuffle puts the initial index first', () {
      final order = OrbitalShuffleOrder(random: Random(11))..insert(0, 10);
      order.shuffle(initialIndex: 6);
      expect(order.indices.first, 6);
      expect(order.indices.toSet().length, 10);
    });
  });

  group('crossfade window', () {
    test('scales with speed so wall-clock fade is constant', () {
      const dur = Duration(minutes: 3);
      expect(
        PlayerController.crossfadeWindow(
          duration: dur,
          crossfadeSecs: 6,
          speed: 1,
        ),
        const Duration(seconds: 6),
      );
      expect(
        PlayerController.crossfadeWindow(
          duration: dur,
          crossfadeSecs: 6,
          speed: 2,
        ),
        const Duration(seconds: 12),
      );
      expect(
        PlayerController.crossfadeWindow(
          duration: dur,
          crossfadeSecs: 6,
          speed: 0.5,
        ),
        const Duration(seconds: 3),
      );
    });

    test('capped at half the track; off stays off', () {
      expect(
        PlayerController.crossfadeWindow(
          duration: const Duration(seconds: 5),
          crossfadeSecs: 12,
          speed: 1,
        ),
        const Duration(milliseconds: 2500),
      );
      expect(
        PlayerController.crossfadeWindow(
          duration: const Duration(minutes: 3),
          crossfadeSecs: 0,
          speed: 1,
        ),
        Duration.zero,
      );
      expect(
        PlayerController.crossfadeWindow(
          duration: Duration.zero,
          crossfadeSecs: 6,
          speed: 1,
        ),
        Duration.zero,
      );
    });
  });

  group('sleep timer schedule', () {
    test('short timers fade for their whole length', () {
      final (delay, fade) = PlayerController.sleepFadeSchedule(
        const Duration(seconds: 5),
      );
      expect(delay, Duration.zero);
      expect(fade, const Duration(seconds: 5));
    });
    test('long timers fade only in the last 10 seconds', () {
      final (delay, fade) = PlayerController.sleepFadeSchedule(
        const Duration(minutes: 30),
      );
      expect(fade, const Duration(seconds: 10));
      expect(delay, const Duration(minutes: 29, seconds: 50));
    });
  });

  group('controller transport routing', () {
    test(
      'handler pause/seek restore faded volume (notification route)',
      () async {
        // Seek after a pending restore activates the load;
        // that needs a platform that can actually load.
        final fake = FakePlayerPlatform(messenger)..install();
        addTearDown(fake.restore);
        final c = mkController();
        await c.restoreQueue(List.generate(4, mkSong), 1, Duration.zero);
        // Simulate a crossfade/sleep fade leaving volume at 0
        // while paused: the old handler drove the raw player
        // and the next notification play was silent.
        await c.player.setVolume(0);
        expect(c.player.volume, 0);
        await c.handler.pause();
        expect(c.player.volume, 1.0, reason: 'pause restores volume');

        await c.player.setVolume(0);
        await c.handler.seek(const Duration(seconds: 30));
        expect(c.player.volume, 1.0, reason: 'seek restores volume');
        expect(c.player.position, const Duration(seconds: 30));

        // Seek clamps to the track duration.
        await c.handler.seek(const Duration(hours: 2));
        expect(c.player.position.inSeconds, lessThanOrEqualTo(180));
      },
    );

    test('sleep timer expiry clears state and restores volume', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.setSleepTimer(const Duration(milliseconds: 250));
      expect(c.sleepEndsAt, isNotNull);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(c.sleepEndsAt, isNull);
      expect(c.sleepMinutes, isNull);
      expect(c.player.volume, 1.0);
      expect(c.player.playing, isFalse);
    });

    test('cancelling sleep timer before fade keeps volume', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.setSleepTimer(const Duration(minutes: 30));
      c.setSleepTimer(null);
      expect(c.sleepEndsAt, isNull);
      expect(c.player.volume, 1.0);
    });

    test('fade-on-toggle play returns promptly and fades in', () async {
      // just_audio's play() future only completes on pause/end;
      // awaiting it before the fade-in left volume at 0 for the
      // whole track (watchdog rescued it ~1.75s later). No
      // platform player in tests, so the fade steps abort on
      // the first platform volume call after activation; what
      // is observable here is that play() returns and volume
      // has started rising from 0 instead of sitting silent.
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.fadeOnToggle = true;
      await c.play().timeout(const Duration(seconds: 5));
      expect(c.player.volume, greaterThan(0));
    });

    test('volume above base is clamped back (duck-end doubling)', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.baseVolume = 0.5; // ReplayGain-reduced
      await c.player.setVolume(1.0); // duck-end doubles it
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.player.volume, 0.5);
    });

    test('next with empty queue restores the saved queue', () async {
      // Widget/headset next after process death did nothing:
      // only play restored the saved queue. (The skip itself
      // needs a platform player; the restore is the part that
      // was missing.)
      final c = mkController();
      var prepared = 0;
      c.onPrepareEmpty = () async {
        prepared++;
        await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      };
      await c.handler.skipToNext();
      expect(prepared, 1);
      expect(c.queueSongs.length, 3);
      expect(c.current, isNotNull);
    });

    test('playQueue load failure does not throw, shows tapped song', () async {
      // No platform player in tests: every load fails, which is
      // exactly the corrupt-file path. It must not throw into
      // the tap handler or leave a stale track current.
      final c = mkController();
      final songs = List.generate(4, mkSong);
      await c.playQueue(songs, 2);
      expect(c.current?.id, '2');
      expect(c.queueSongs.length, 4);
      expect(c.handler.queue.value.length, 4);
      expect(c.player.playing, isFalse);
    });
  });

  group('shuffle queue behaviour', () {
    test('restored shuffle queue is shuffled with current first', () async {
      final c = mkController();
      await c.setShuffle(true);
      await c.restoreQueue(List.generate(12, mkSong), 5, Duration.zero);
      final eff = c.player.effectiveIndices;
      expect(eff.length, 12);
      expect(eff.toSet().length, 12);
      expect(eff.first, 5, reason: 'current track heads the shuffle');
      expect(c.playOrderIndices, eff);
      expect(c.upNextIndices.length, 11);
      expect(c.upNextIndices.contains(5), isFalse);
    });

    test('playNext under shuffle really plays next', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.setShuffle(true);
      await c.restoreQueue(List.generate(8, mkSong), 3, Duration.zero);
      await c.playNext(mkSong(99));
      // Platform currentIndex is stale before first load, so
      // assert on play order relative to the controller's
      // current track (what the user will hear next).
      expect(
        c.queueSongs[c.upNextIndices.first].id,
        '99',
        reason: 'inserted track is next in play order',
      );
    });

    test('addToQueue under shuffle plays last', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.setShuffle(true);
      await c.restoreQueue(List.generate(8, mkSong), 3, Duration.zero);
      await c.addToQueue(mkSong(99));
      expect(c.queueSongs[c.playOrderIndices.last].id, '99');
    });

    test('clearUpNext under shuffle keeps played + current only', () async {
      final c = mkController();
      await c.setShuffle(true);
      await c.restoreQueue(List.generate(10, mkSong), 4, Duration.zero);
      // Advance two tracks in play order to have "played" ones.
      final orderBefore = c.playOrderIndices;
      await c.seekTo(Duration.zero, index: orderBefore[2]);
      // Controller tracked index follows currentIndexStream;
      // give it a tick, then sync via a queue op if needed.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final cur = c.currentIndex;
      final posInOrder = c.playOrderIndices.indexOf(cur);
      await c.clearUpNext();
      expect(c.queueSongs.length, posInOrder + 1);
      expect(c.currentIndex, lessThan(c.queueSongs.length));
      expect(c.upNextIndices, isEmpty);
      expect(c.queueSongs.length, c.player.audioSources.length);
    });

    test('upNext wraps under repeat-all, not under repeat-off', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 3, Duration.zero);
      expect(c.upNextIndices, isEmpty);
      c.loop = LoopMode.all;
      expect(c.upNextIndices, [0, 1, 2]);
      c.loop = LoopMode.one;
      expect(c.upNextIndices, isEmpty);
    });
  });

  group('pass 16 queue mutation serialization', () {
    void expectQueueInvariant(PlayerController c) {
      expect(
        c.queueSongs.length,
        c.player.audioSources.length,
        reason: 'local queue and playlist lengths agree',
      );
      final order = c.playOrderIndices;
      expect(order.length, c.queueSongs.length);
      expect(
        order.toSet().length,
        order.length,
        reason: 'order is a permutation',
      );
      expect(
        c.handler.queue.value.map((i) => i.id).toList(),
        c.queueSongs.map((s) => s.id).toList(),
        reason: 'handler queue matches local queue',
      );
    }

    test('concurrent playNext/add/playNext keep shuffle intent', () async {
      final fake = FakePlayerPlatform(messenger)
        ..install()
        ..mutationDelay = const Duration(milliseconds: 30);
      addTearDown(fake.restore);
      final c = mkController();
      await c.setShuffle(true);
      await c.restoreQueue(List.generate(8, mkSong), 3, Duration.zero);
      // Unawaited rapid taps: hints are single-slot, so without
      // serialization the add would steal playNext's slot.
      final ops = [
        c.playNext(mkSong(90)),
        c.addToQueue(mkSong(91)),
        c.playNext(mkSong(92)),
      ];
      await Future.wait(ops);
      expectQueueInvariant(c);
      final upNextIds = [for (final i in c.upNextIndices) c.queueSongs[i].id];
      // Last playNext is heard first, first playNext second,
      // the add is last in play order.
      expect(upNextIds.first, '92');
      expect(upNextIds[1], '90');
      expect(c.queueSongs[c.playOrderIndices.last].id, '91');
    });

    test('add then remove its tail concurrently does not desync', () async {
      final fake = FakePlayerPlatform(messenger)
        ..install()
        ..mutationDelay = const Duration(milliseconds: 30);
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      final add = c.addToQueue(mkSong(90));
      // Tail index of the song being added; before serialization
      // the audioSources length guard skipped the platform
      // remove and the playlist kept playing it.
      final remove = c.removeFromQueue(4, expectedId: '90');
      await Future.wait([add, remove]);
      expect(c.queueSongs.map((s) => s.id), ['0', '1', '2', '3']);
      expectQueueInvariant(c);
    });

    test('double remove of same row: second is a no-op', () async {
      final fake = FakePlayerPlatform(messenger)
        ..install()
        ..mutationDelay = const Duration(milliseconds: 20);
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(5, mkSong), 0, Duration.zero);
      await Future.wait([
        c.removeFromQueue(2, expectedId: '2'),
        c.removeFromQueue(2, expectedId: '2'),
      ]);
      expect(c.queueSongs.map((s) => s.id), ['0', '1', '3', '4']);
      expectQueueInvariant(c);
    });

    test('clear racing playNext removes snapshot targets only', () async {
      final fake = FakePlayerPlatform(messenger)
        ..install()
        ..mutationDelay = const Duration(milliseconds: 20);
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(6, mkSong), 1, Duration.zero);
      final clear = c.clearUpNext();
      final next = c.playNext(mkSong(90));
      await Future.wait([clear, next]);
      // Clear ran first (FIFO): played+current kept, then the
      // playNext landed after current.
      expect(c.queueSongs.map((s) => s.id), ['0', '1', '90']);
      expect(c.current?.id, '1');
      expectQueueInvariant(c);
    });

    test('mutation superseded by playQueue does not touch new queue', () async {
      final fake = FakePlayerPlatform(messenger)
        ..install()
        ..mutationDelay = const Duration(milliseconds: 40);
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(5, mkSong), 0, Duration.zero);
      final stale = c.playNext(mkSong(90));
      // Replacement lands while the insert is in flight.
      await c.playQueue([mkSong(20), mkSong(21)], 0);
      await stale;
      expect(c.queueSongs.map((s) => s.id), ['20', '21']);
      expect(c.current?.id, '20');
      expectQueueInvariant(c);
    });

    test('failed insert rolls back and resyncs playlist', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 1, Duration.zero);
      fake.failNextMutation = true;
      // Must not throw into fire-and-forget callers.
      await c.playNext(mkSong(90));
      expect(c.queueSongs.map((s) => s.id), ['0', '1', '2', '3']);
      expect(c.current?.id, '1');
      expectQueueInvariant(c);
      // Chain survives the failure: later edits still work.
      await c.playNext(mkSong(91));
      expect(c.queueSongs.map((s) => s.id), ['0', '1', '91', '2', '3']);
      expectQueueInvariant(c);
    });

    test('failed remove stands locally and resyncs playlist', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      fake.failNextMutation = true;
      await c.removeFromQueue(2, expectedId: '2');
      expect(c.queueSongs.map((s) => s.id), ['0', '1', '3']);
      expectQueueInvariant(c);
    });
  });

  group('media session browse/prepare', () {
    test('getChildren returns the queue; prepare restores empty', () async {
      final c = mkController();
      var prepared = 0;
      c.onPrepareEmpty = () async {
        prepared++;
        await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      };
      final children = await c.handler.getChildren('root');
      expect(prepared, 1);
      expect(children.map((i) => i.id).toList(), ['0', '1', '2']);
      expect(await c.handler.getChildren('nope'), isEmpty);
      // Prepare with a queue already loaded is a no-op.
      await c.handler.prepare();
      expect(prepared, 1);
    });
  });

  group('seek cap', () {
    test('in-track seeks land just before the end', () {
      const dur = Duration(minutes: 3);
      expect(
        cappedSeekTarget(const Duration(minutes: 3), dur),
        const Duration(minutes: 2, seconds: 59, milliseconds: 500),
      );
      expect(
        cappedSeekTarget(const Duration(seconds: 90), dur),
        const Duration(seconds: 90),
      );
      expect(cappedSeekTarget(const Duration(seconds: -5), dur), Duration.zero);
      // Unknown duration: leave the target for seekTo to clamp.
      expect(
        cappedSeekTarget(const Duration(seconds: 90), Duration.zero),
        const Duration(seconds: 90),
      );
    });
  });

  group('pass 11 playback fixes', () {
    test('clearUpNext under repeat-all clears wrapped tracks too', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 2, Duration.zero);
      await c.setLoopMode(LoopMode.all);
      expect(c.upNextIndices, [3, 0, 1]);
      await c.clearUpNext();
      expect(c.queueSongs.map((s) => s.id).toList(), ['2']);
      expect(c.upNextIndices, isEmpty);
      expect(c.queueSongs.length, c.player.audioSources.length);
    });

    test('restoreQueue over a playing queue pauses and un-fades', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      await c.play();
      expect(c.player.playing, isTrue);
      await c.player.setVolume(0); // live fade volume
      await c.restoreQueue(
        List.generate(3, (i) => mkSong(10 + i)),
        1,
        const Duration(seconds: 30),
      );
      expect(c.player.playing, isFalse, reason: 'restored paused');
      expect(c.player.volume, 1.0);
      expect(c.current?.id, '11');
    });

    test('toggle during the pause fade cancels the pause', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.fadeOnToggle = true;
      await c.play();
      expect(c.player.playing, isTrue);
      // Let the fade-in finish, then pause and immediately
      // toggle back inside the 280ms pause fade.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final pausing = c.pause();
      await c.toggle();
      await pausing;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(c.player.playing, isTrue, reason: 'second toggle wins');
      expect(c.player.volume, 1.0);
    });

    test('sleep expiry suppresses interruption auto-resume', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      await c.play();
      expect(c.player.playing, isTrue);
      c.setSleepTimer(const Duration(milliseconds: 250));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(c.player.playing, isFalse, reason: 'timer paused playback');
      // just_audio's interruption auto-resume bypasses the
      // controller and calls the raw player directly.
      await c.player.play();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.player.playing, isFalse, reason: 'auto-resume suppressed');
      // An explicit play still works afterwards.
      await c.play();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.player.playing, isTrue);
    });

    test('system shuffle/repeat route through the controller', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(8, mkSong), 5, Duration.zero);
      await c.handler.setShuffleMode(AudioServiceShuffleMode.all);
      expect(c.shuffle, isTrue);
      expect(
        c.player.effectiveIndices.first,
        5,
        reason: 'current track heads the shuffle',
      );
      await c.handler.setRepeatMode(AudioServiceRepeatMode.one);
      expect(c.loop, LoopMode.one);
      await c.handler.setShuffleMode(AudioServiceShuffleMode.none);
      expect(c.shuffle, isFalse);
    });

    test('broadcast queueIndex respects the restore guard', () async {
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 2, Duration.zero);
      c.handler.indexGuard = 2;
      // Speed changes rebroadcast with the platform index,
      // which is stale after a paused restore.
      await c.player.setSpeed(1.5);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(c.handler.playbackState.value.queueIndex, 2);
    });

    test('saved queue: deleted track position is not reused', () async {
      final c = mkController();
      final state = AppState(c);
      state.songs = [mkSong(1), mkSong(2)];
      final ok = await state.restoreSavedQueue(
        SavedQueue(
          name: 'q',
          songIds: ['gone', '1', '2'],
          index: 0,
          positionMs: 90000,
          savedAtMs: 0,
        ),
      );
      expect(ok, isTrue);
      expect(c.current?.id, '1', reason: 'first survivor after saved track');
      expect(c.resumePositionMs, 0);
    });
  });

  group('resume restore', () {
    test(
      'deleted saved track: position is not applied to another song',
      () async {
        SharedPreferences.setMockInitialValues({
          'resumeQueue': ['gone', '1', '2'],
          'resumeIndex': 0,
          'resumePosMs': 90000,
        });
        final c = mkController();
        final state = AppState(c);
        state.songs = [mkSong(1), mkSong(2)];
        await state.init();
        expect(c.current?.id, '1', reason: 'first survivor after saved track');
        expect(c.resumePositionMs, 0);
      },
    );

    test('hide-short filter does not amputate the resume queue', () async {
      SharedPreferences.setMockInitialValues({
        'hideShortTracks': true,
        'resumeQueue': ['1'],
        'resumeIndex': 0,
        'resumePosMs': 5000,
      });
      final c = mkController();
      final state = AppState(c);
      state.songs = [mkSong(1, durationMs: 10000)]; // 10s: hidden
      await state.init();
      expect(state.songs, isEmpty, reason: 'hidden from lists');
      expect(c.current?.id, '1', reason: 'but resume still restores it');
    });

    test('rescan after permission revoked keeps the library', () async {
      // MediaStore returns an empty cursor (not an error) once
      // permission is revoked; an unguarded rescan blanked the
      // library. The mock channel denies permission.
      final c = mkController();
      final state = AppState(c);
      state.songs = [mkSong(1)];
      state.permission = true;
      await state.rescan();
      expect(state.permission, isFalse);
      expect(state.songs.length, 1, reason: 'library kept in memory');
    });

    test('surviving saved track restores and keeps saved position', () async {
      SharedPreferences.setMockInitialValues({
        'resumeQueue': ['1', '2'],
        'resumeIndex': 1,
        'resumePosMs': 60000,
      });
      final c = mkController();
      final state = AppState(c);
      state.songs = [mkSong(1), mkSong(2)];
      await state.init();
      expect(c.current?.id, '2');
      // Restoring must not overwrite the saved position with
      // the not-yet-loaded platform position.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('resumePosMs'), 60000);
    });
  });

  group('transport generation fixes', () {
    FakePlayerPlatform fakePlatform() {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      return fake;
    }

    test('empty restore stops playback and clears state', () async {
      fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 1, Duration.zero);
      await c.play();
      expect(c.player.playing, isTrue);
      await c.restoreQueue(const [], 0, Duration.zero);
      expect(c.queueSongs, isEmpty);
      expect(c.current, isNull);
      expect(c.player.playing, isFalse, reason: 'no orphan playback');
      expect(c.handler.queue.value, isEmpty);
      expect(c.handler.mediaItem.valueOrNull, isNull);
      // Flags are generation-owned: a later restore/play is
      // not stuck behind the cleared queue's state.
      await c.restoreQueue(List.generate(3, mkSong), 2, Duration.zero);
      await c.play();
      expect(c.player.playing, isTrue);
      expect(c.current?.id, '2');
    });

    test('seek during the pause fade cancels the pause', () async {
      fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.fadeOnToggle = true;
      await c.play();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      final pausing = c.pause();
      await c.seekTo(const Duration(seconds: 30));
      await pausing;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(c.player.playing, isTrue, reason: 'seek wins over pause fade');
      expect(c.player.volume, closeTo(1.0, 0.01));
      expect(c.player.position.inSeconds, inInclusiveRange(30, 32));
    });

    test('sleep fade starting during pause fade does not steal it', () async {
      fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.fadeOnToggle = true;
      await c.play();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      final pausing = c.pause();
      // Short timer: its fade would start immediately, inside
      // the 280ms pause fade.
      c.setSleepTimer(const Duration(milliseconds: 900));
      await pausing;
      expect(c.player.playing, isFalse, reason: 'explicit pause lands');
      expect(c.player.volume, 1.0);
      c.setSleepTimer(null);
      await c.play();
      expect(c.player.playing, isTrue);
    });

    test('decoder error during pause fade does not restart', () async {
      final fake = fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.fadeOnToggle = true;
      await c.play();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      final pausing = c.pause();
      fake.emitError(0);
      await pausing;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(c.player.playing, isFalse, reason: 'pause wins over recovery');
      expect(c.player.volume, 1.0);
      expect(c.current?.id, '0');
    });

    test(
      'error reloads once, repeat skips, queue change resets repeat',
      () async {
        final fake = fakePlatform();
        final c = mkController();
        final songs = List.generate(4, mkSong);
        await c.restoreQueue(songs, 0, Duration.zero);
        await c.play();
        // Activation is async; the error must come from the
        // live platform, not before it exists.
        await waitFor(() => fake.loadCount >= 1);
        fake.emitError(0);
        await waitFor(() => fake.loadCount >= 2);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(c.current?.id, '0', reason: 'first error reloads in place');
        expect(c.player.playing, isTrue);
        fake.emitError(0);
        await waitFor(() => c.current?.id == '1');
        expect(c.current?.id, '1', reason: 'repeat error skips forward');
        // Same song at the same index in a fresh queue is not
        // a repeat: it reloads instead of skipping.
        await c.playQueue(songs, 0);
        expect(c.current?.id, '0');
        final loadsBefore = fake.loadCount;
        fake.emitError(0);
        await waitFor(() => fake.loadCount > loadsBefore);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(c.current?.id, '0', reason: 'repeat state reset on queue');
        expect(c.player.playing, isTrue);
      },
    );

    test('error skip cap engages despite ready on each reload', () async {
      final fake = fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(8, mkSong), 0, Duration.zero);
      await c.setLoopMode(LoopMode.all);
      await c.play();
      await waitFor(() => fake.loadCount >= 1);
      // Every track: first error reloads (fake emits ready),
      // second is a repeat and skips. Ready must not reset
      // the budget, or this loops forever (Pass 17).
      for (var i = 0; i < 30 && c.player.playing; i++) {
        fake.emitError(c.currentIndex);
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
      expect(c.player.playing, isFalse, reason: 'cap pauses dead queue');
      expect(c.current?.id, '5', reason: 'exactly 5 skips spent');
    });

    test('previous deep in a pending restore restarts the track', () async {
      fakePlatform();
      final c = mkController();
      await c.restoreQueue(
        List.generate(4, mkSong),
        2,
        const Duration(seconds: 60),
      );
      await c.previous();
      // Activate-before-decide: the restored position (60s)
      // makes previous a restart, not a jump to track 1.
      expect(c.current?.id, '2');
      expect(c.player.position, Duration.zero);
      await c.previous();
      expect(c.current?.id, '1', reason: 'at start, previous jumps back');
    });

    test('stop during a load is not a corrupt-track skip', () async {
      fakePlatform().loadDelay = const Duration(milliseconds: 500);
      final c = mkController();
      final loading = c.playQueue(List.generate(4, mkSong), 0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await c.handler.stop();
      await loading;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.player.playing, isFalse, reason: 'stop wins over load');
      expect(c.current?.id, '0', reason: 'interrupted, not skipped to 1');
    });

    test('replacing sleep timer cancels the old expiry', () async {
      fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      await c.play();
      c.setSleepTimer(const Duration(milliseconds: 300));
      c.setSleepTimer(const Duration(minutes: 30));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(c.player.playing, isTrue);
      expect(c.sleepEndsAt, isNotNull);
      c.setSleepTimer(null);
    });

    test('failed pause fade still lands the pause', () async {
      final fake = fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      c.fadeOnToggle = true;
      await c.play();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      fake.failSetVolume = true;
      await c.pause();
      expect(c.player.playing, isFalse);
      expect(
        c.player.volume,
        closeTo(1.0, 0.01),
        reason: 'volume state restored',
      );
    });

    test('watchdog restores silent low volume while playing', () async {
      fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      await c.play();
      await c.player.setVolume(0);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.player.volume, 1.0);
      expect(c.player.playing, isTrue);
    });

    test('seek during a slow load applies when loading finishes', () async {
      fakePlatform().loadDelay = const Duration(milliseconds: 3400);
      final c = mkController();
      final loading = c.playQueue(List.generate(3, mkSong), 0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // seekTo waits out its loading window, then pends the
      // seek instead of letting just_audio drop it.
      await c.seekTo(const Duration(seconds: 30));
      await loading;
      await waitFor(
        () => c.player.position >= const Duration(seconds: 30),
        timeout: const Duration(seconds: 2),
      );
      // Playing, so position keeps advancing past the seek.
      expect(c.player.position.inSeconds, inInclusiveRange(30, 35));
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('artwork gate bounds concurrency and drops stale queue', () async {
      var running = 0;
      var maxRunning = 0;
      final release = Completer<void>();
      messenger.setMockMethodCallHandler(
        const MethodChannel('echoglass/media'),
        (call) async {
          if (call.method != 'artwork') return null;
          running++;
          maxRunning = max(maxRunning, running);
          await release.future;
          running--;
          return Uint8List.fromList([1, 2, 3]);
        },
      );
      final songs = List.generate(80, (i) => mkSong(9000 + i));
      final futures = songs.map(fetchArtwork).toList();
      await pumpEventQueue();
      expect(maxRunning, lessThanOrEqualTo(3));
      release.complete();
      await Future.wait(futures);
      expect(maxRunning, lessThanOrEqualTo(3));
      // Overflow waiters were dropped as retryable, not marked
      // as missing covers.
      expect(songs.where((s) => !s.artworkTried).length, greaterThan(0));
      expect(songs.where((s) => s.artwork != null).length, greaterThan(60));
    });
  });

  group('deferred playback items (Pass 17 follow-up)', () {
    test('playNext during a playQueue load lands after tapped track', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      fake.loadDelay = const Duration(milliseconds: 300);
      // Tap a new queue at index 2, then Play Next while it is
      // still loading. queueSongs already holds the new queue
      // but current/platform still described the old one, so
      // the insert used to land after the stale position and
      // _onIndex then crowned the wrong song current.
      final loading = c.playQueue(List.generate(4, (i) => mkSong(10 + i)), 2);
      expect(c.current?.id, '12', reason: 'tapped song current from tap');
      final inserting = c.playNext(mkSong(99));
      await Future.wait([loading, inserting]);
      expect(c.queueSongs.map((s) => s.id), ['10', '11', '12', '99', '13']);
      expect(c.current?.id, '12');
      expect(c.queueSongs.length, c.player.audioSources.length);
      expect(
        c.handler.queue.value.map((i) => i.id).toList(),
        c.queueSongs.map((s) => s.id).toList(),
      );
    });

    test('remove during a playQueue load cannot remove tapped track', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      fake.loadDelay = const Duration(milliseconds: 300);
      final loading = c.playQueue(List.generate(4, (i) => mkSong(10 + i)), 2);
      // The playing-track guard compared against the stale
      // current, so this used to delete the tapped track
      // mid-load and land on its neighbour.
      final removing = c.removeFromQueue(2, expectedId: '12');
      await Future.wait([loading, removing]);
      expect(c.queueSongs.map((s) => s.id), ['10', '11', '12', '13']);
      expect(c.current?.id, '12');
      expect(c.queueSongs.length, c.player.audioSources.length);
    });

    test('applyEqSettings refits imported gains to band count', () async {
      final eq = FakeEqualizer();
      final c = PlayerController(EchoAudioHandler(AudioPlayer()), equalizer: eq)
        ..listenIndex();
      eq.completer.complete(
        AndroidEqualizerParameters(
          minDecibels: -15,
          maxDecibels: 15,
          bands: const [],
        ),
      );
      await c.eqParameters();
      // Backup import from another device: wrong-length gains.
      c.eqGains = [6, 3];
      c.eqPreset = 'Custom';
      await c.applyEqSettings();
      expect(c.eqGains, isEmpty, reason: 'refitted to 0 device bands');
    });

    test('pause during a playQueue load lands paused', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      fake.loadDelay = const Duration(milliseconds: 300);
      final loading = c.playQueue(List.generate(4, (i) => mkSong(10 + i)), 2);
      await c.pause();
      await loading;
      await pumpEventQueue();
      expect(c.current?.id, '12');
      expect(c.player.playing, isFalse);
    });

    test('toggle during a playQueue load pauses, again plays', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      fake.loadDelay = const Duration(milliseconds: 300);
      final loading = c.playQueue(List.generate(4, (i) => mkSong(10 + i)), 1);
      await c.toggle();
      await c.toggle();
      await loading;
      await pumpEventQueue();
      expect(c.current?.id, '11');
      expect(c.player.playing, isTrue);
    });

    test('play during a restore lands playing on restored track', () async {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      final c = mkController();
      await c.playQueue(List.generate(4, mkSong), 0);
      await pumpEventQueue();
      expect(c.player.playing, isTrue);
      fake.loadDelay = const Duration(milliseconds: 300);
      final restoring = c.restoreQueue(
        List.generate(4, (i) => mkSong(20 + i)),
        2,
        Duration.zero,
      );
      await c.play();
      await restoring;
      await pumpEventQueue();
      expect(c.current?.id, '22');
      expect(c.player.playing, isTrue);
    });

    test(
      'EQ activation hook attaches once, still applies on activation',
      () async {
        final eq = FakeEqualizer();
        final c = PlayerController(
          EchoAudioHandler(AudioPlayer()),
          equalizer: eq,
        )..listenIndex();
        // Sound panel rebuilds call eqParameters() repeatedly
        // before first playback activates the effect; each call
        // used to stack another listener on the pending future.
        final pending = [for (var i = 0; i < 5; i++) c.eqParameters()];
        expect(
          eq.parameterAccesses,
          lessThanOrEqualTo(2),
          reason: 'one activation hook + one cached parameters read',
        );
        eq.completer.complete(
          AndroidEqualizerParameters(
            minDecibels: -15,
            maxDecibels: 15,
            bands: const [],
          ),
        );
        await Future.wait(pending);
        await pumpEventQueue();
        expect(eq.setEnabledCalls, 1, reason: 'gains applied on activation');
        // Later calls stay hooked-once too.
        await c.eqParameters();
        expect(eq.parameterAccesses, lessThanOrEqualTo(2));
      },
    );
  });

  group('pass 19 bootstrap + restore-load waits', () {
    FakePlayerPlatform fakePlatform() {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      return fake;
    }

    void expectInvariant(PlayerController c) {
      expect(c.queueSongs.length, c.player.audioSources.length);
      expect(
        c.handler.queue.value.map((i) => i.id).toList(),
        c.queueSongs.map((s) => s.id).toList(),
      );
    }

    // Playing queue A, then a restore of queue B held in its
    // pause phase: queueSongs still describes A while B's
    // generation already owns the queue. That window is where
    // mutations/transport used to act on A and be overwritten.
    Future<(PlayerController, Future<void>)> restoringOverPlaying(
      FakePlayerPlatform fake, {
      int restoreIndex = 1,
      Duration restorePosition = Duration.zero,
    }) async {
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      await c.play();
      expect(c.player.playing, isTrue);
      fake.pauseDelay = const Duration(milliseconds: 300);
      final restoring = c.restoreQueue(
        List.generate(4, (i) => mkSong(10 + i)),
        restoreIndex,
        restorePosition,
      );
      return (c, restoring);
    }

    test('second mutation during empty-queue bootstrap is kept', () async {
      fakePlatform().loadDelay = const Duration(milliseconds: 100);
      final c = mkController();
      // All three tapped in the same breath on an empty queue:
      // the first bootstraps via playQueue (bumping the queue
      // generation), the others captured the pre-bootstrap
      // generation and used to drop silently as superseded.
      final ops = [
        c.playNext(mkSong(90)),
        c.addToQueue(mkSong(91)),
        c.playNext(mkSong(92)),
      ];
      await Future.wait(ops);
      expect(c.queueSongs.map((s) => s.id), ['90', '92', '91']);
      expect(c.current?.id, '90');
      expectInvariant(c);
    });

    test('addToQueue bootstrap adopts a queued playNext', () async {
      fakePlatform().loadDelay = const Duration(milliseconds: 100);
      final c = mkController();
      final ops = [c.addToQueue(mkSong(90)), c.playNext(mkSong(91))];
      await Future.wait(ops);
      expect(c.queueSongs.map((s) => s.id), ['90', '91']);
      expect(c.current?.id, '90');
      expectInvariant(c);
    });

    test('bootstrap adoption does not survive a real replacement', () async {
      fakePlatform().loadDelay = const Duration(milliseconds: 300);
      final c = mkController();
      final ops = [c.playNext(mkSong(90)), c.addToQueue(mkSong(91))];
      // Let the bootstrap load get in flight, then tap a
      // different queue: tap-B-wins, the queued add must not
      // be adopted into the replacement queue.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final replacing = c.playQueue([mkSong(20), mkSong(21)], 0);
      await Future.wait([...ops, replacing]);
      expect(c.queueSongs.map((s) => s.id), ['20', '21']);
      expect(c.current?.id, '20');
      expectInvariant(c);
    });

    test('mutation during a restore lands in the restored queue', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      final inserting = c.playNext(mkSong(99));
      await Future.wait([restoring, inserting]);
      expect(c.queueSongs.map((s) => s.id), ['10', '11', '99', '12', '13']);
      expect(c.current?.id, '11');
      expectInvariant(c);
    });

    test('next during a restore skips within the restored queue', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      final nexting = c.next();
      await Future.wait([restoring, nexting]);
      expect(c.current?.id, '12');
      expect(c.queueSongs.map((s) => s.id), ['10', '11', '12', '13']);
    });

    test('previous during a restore reads the restored position', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(
        fake,
        restoreIndex: 2,
        restorePosition: const Duration(seconds: 60),
      );
      final previousing = c.previous();
      await Future.wait([restoring, previousing]);
      // 60s into the restored track: previous restarts it
      // instead of jumping back (or restarting the old queue
      // and then being overwritten by the restore at 60s).
      expect(c.current?.id, '12');
      expect(c.player.position, Duration.zero);
    });

    test('seek during a restore lands on the restored track', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      final seeking = c.seekTo(const Duration(seconds: 30));
      await Future.wait([restoring, seeking]);
      expect(c.current?.id, '11');
      expect(c.player.position, const Duration(seconds: 30));
    });

    test('playQueueItem during a restore judges the restored rows', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      final jumping = c.playQueueItem(3, expectedId: '13');
      await Future.wait([restoring, jumping]);
      // seekTo(index:) lands current via the index stream.
      await waitFor(() => c.current?.id == '13');
      expect(c.current?.id, '13');
      expect(c.player.playing, isTrue);
    });

    test('next superseded during its restore wait does not skip '
        'the replacement', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      final nexting = c.next();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final replacing = c.playQueue([mkSong(20), mkSong(21)], 0);
      await Future.wait([restoring, nexting, replacing]);
      expect(c.queueSongs.map((s) => s.id), ['20', '21']);
      expect(c.current?.id, '20', reason: 'stale next must not skip 20');
    });

    test('mutation superseded during its restore wait drops, '
        'no deadlock', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      final inserting = c.playNext(mkSong(99));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final replacing = c.playQueue([mkSong(20), mkSong(21)], 0);
      await Future.wait([restoring, inserting, replacing]);
      expect(c.queueSongs.map((s) => s.id), ['20', '21']);
      expectInvariant(c);
    });

    test('next from empty still prepares the saved queue', () async {
      fakePlatform();
      final c = mkController();
      c.onPrepareEmpty = () async {
        await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      };
      // The prepare restore publishes a load future; next must
      // not wait on its own prepare (deadlock) or re-prepare.
      await c.next().timeout(const Duration(seconds: 5));
      expect(c.current?.id, '1');
    });

    test('next during a playQueue load skips the tapped queue', () async {
      final fake = fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      fake.loadDelay = const Duration(milliseconds: 300);
      final loading = c.playQueue(List.generate(4, (i) => mkSong(10 + i)), 1);
      final nexting = c.next();
      await Future.wait([loading, nexting]);
      expect(c.current?.id, '12');
    });
  });

  group('playback audit fixes', () {
    FakePlayerPlatform fakePlatform() {
      final fake = FakePlayerPlatform(messenger)..install();
      addTearDown(fake.restore);
      return fake;
    }

    // Playing queue A, restore of queue B held in its pause
    // phase (queueSongs still describes A, B's generation owns
    // the load) — the window the audit items live in.
    Future<(PlayerController, Future<void>)> restoringOverPlaying(
      FakePlayerPlatform fake,
    ) async {
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      await c.play();
      expect(c.player.playing, isTrue);
      fake.pauseDelay = const Duration(milliseconds: 300);
      final restoring = c.restoreQueue(
        List.generate(4, (i) => mkSong(10 + i)),
        1,
        Duration.zero,
      );
      return (c, restoring);
    }

    test('playQueueItem superseded by pause during its load wait '
        'does not jump or play', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      final jumping = c.playQueueItem(3, expectedId: '13');
      // Newer transport intent while the tap waits out the
      // load: the tap must abort instead of seeking to 13 and
      // playing over the pause when the restore lands.
      await c.pause();
      await Future.wait([restoring, jumping]);
      await pumpEventQueue();
      expect(c.current?.id, '11', reason: 'restored track, no jump');
      expect(c.player.playing, isFalse, reason: 'pause wins');
    });

    test('play during a load restores faded volume immediately', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      // Live fade volume while the restore is held in its
      // pause phase: explicit play must cancel the fade now.
      // restoreQueue starts playback on landing without a
      // second volume restore, so without this the restored
      // track lands playing silent.
      await c.player.setVolume(0);
      await c.play();
      expect(c.player.volume, 1.0, reason: 'restored before load lands');
      await restoring;
      await pumpEventQueue();
      expect(c.current?.id, '11');
      expect(c.player.playing, isTrue);
      expect(c.player.volume, 1.0);
    });

    test('toggle during a restore restores faded volume and '
        'lands playing', () async {
      final fake = fakePlatform();
      final (c, restoring) = await restoringOverPlaying(fake);
      await c.player.setVolume(0); // live fade volume
      // Restore intent is paused, so toggle flips to play.
      await c.toggle();
      expect(c.player.volume, 1.0, reason: 'restored before load lands');
      await restoring;
      await pumpEventQueue();
      expect(c.current?.id, '11');
      expect(c.player.playing, isTrue);
      expect(c.player.volume, 1.0);
    });

    test('stop during a load drops waiters captured under it', () async {
      final fake = fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(4, mkSong), 0, Duration.zero);
      fake.loadDelay = const Duration(milliseconds: 300);
      final loading = c.playQueue(List.generate(4, (i) => mkSong(10 + i)), 1);
      // Mutation waiting out the load; stop supersedes the
      // load generation, so it must not insert into the
      // stopped queue when the load settles.
      final inserting = c.playNext(mkSong(99));
      await c.handler.stop();
      await Future.wait([loading, inserting]);
      await pumpEventQueue();
      expect(c.queueSongs.map((s) => s.id), ['10', '11', '12', '13']);
      expect(c.current?.id, '11');
      expect(c.player.playing, isFalse, reason: 'stop wins');
    });
    test('replacing sleep timer mid-fade restores volume', () async {
      fakePlatform();
      final c = mkController();
      await c.restoreQueue(List.generate(3, mkSong), 0, Duration.zero);
      await c.play();
      // 400ms timer: fade starts immediately (fade = duration).
      c.setSleepTimer(const Duration(milliseconds: 400));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(c.player.volume, lessThan(0.9), reason: 'fade in flight');
      c.setSleepTimer(const Duration(minutes: 30));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        c.player.volume,
        closeTo(1.0, 0.01),
        reason: 'replace un-mutes like cancel',
      );
      expect(c.player.playing, isTrue);
      c.setSleepTimer(null);
    });
  });
}
