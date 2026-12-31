import 'dart:io';

import 'package:echoglass/app.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pass 5 native audit contracts. The Kotlin/Gradle/manifest
/// side has no unit-test harness here, so these pin the
/// invariants that were real bugs (or would silently regress)
/// as source contracts, plus the Dart-visible behaviour.
String read(String path) => File(path).readAsStringSync();

void main() {
  final manifest = read('android/app/src/main/AndroidManifest.xml');
  final mainActivity = read(
    'android/app/src/main/kotlin/com/shawon/echoglass/MainActivity.kt',
  );
  final gradle = read('android/app/build.gradle.kts');
  final workflow = read('.github/workflows/build-apk.yml');

  group('manifest', () {
    test('offline: no INTERNET in the main manifest', () {
      expect(manifest, isNot(contains('android.permission.INTERNET')));
    });

    test('media + playback permissions, legacy storage capped', () {
      expect(manifest, contains('READ_MEDIA_AUDIO'));
      expect(manifest, contains('FOREGROUND_SERVICE_MEDIA_PLAYBACK'));
      expect(manifest, contains('POST_NOTIFICATIONS'));
      expect(manifest, contains('WAKE_LOCK'));
      final legacy = RegExp(
        r'READ_EXTERNAL_STORAGE"\s*\n?\s*android:maxSdkVersion="32"',
      );
      expect(legacy.hasMatch(manifest), isTrue);
    });

    test('audio service is mediaPlayback typed and exported', () {
      expect(manifest, contains('foregroundServiceType="mediaPlayback"'));
      expect(manifest, contains('MediaBrowserService'));
      expect(manifest, contains('APPWIDGET_UPDATE'));
    });
  });

  group('method channel', () {
    test('notification permission has its own request code', () {
      // 7105 is saveTaggedCopy's activity-result code; the
      // notification prompt must not reuse it.
      expect(mainActivity, contains('POST_NOTIFICATIONS), 7106'));
      expect(
        mainActivity,
        isNot(
          contains(
            'POST_NOTIFICATIONS),\n                                7105',
          ),
        ),
      );
    });

    test('concurrent permission callers all complete', () {
      expect(mainActivity, contains('permissionResults'));
      expect(mainActivity, isNot(contains('permissionResult = result')));
    });

    test('background work is bounded and always replies', () {
      expect(mainActivity, contains('newFixedThreadPool(4)'));
      expect(mainActivity, isNot(contains('}.start()')));
    });

    test('backup json is pickable and saved as json', () {
      expect(mainActivity, contains('"application/json"'));
      expect(mainActivity, contains('endsWith(".json", true)'));
    });

    test('concurrent SAF pickers/saves are refused, not stacked', () {
      // Stacking a second picker completed the first future as
      // cancelled, then the stale picker reappeared and could
      // write an empty file.
      for (final field in [
        'pickLrcResult',
        'pickTextResult',
        'saveTextResult',
        'saveTaggedResult',
      ]) {
        expect(mainActivity, contains('if ($field != null)'));
        expect(mainActivity, isNot(contains('$field?.success')));
      }
    });

    test('openUrl is http(s) only, settings route exists', () {
      expect(mainActivity, contains('uri.scheme == "https"'));
      expect(mainActivity, contains('ACTION_APPLICATION_DETAILS_SETTINGS'));
    });

    test('sidecar lyrics use the song URI, not just DATA path', () {
      expect(
        mainActivity,
        contains('sidecarLyrics(path: String, uri: String)'),
      );
    });

    test('embedded lyrics read the whole tag, not a 2 MB prefix', () {
      expect(mainActivity, isNot(contains('readUpTo(it, 2 * 1024 * 1024)')));
      expect(mainActivity, contains('32 * 1024 * 1024 - 10'));
    });
  });

  group('signing', () {
    test('CI cannot silently fall back to debug signing', () {
      expect(gradle, contains('System.getenv("CI") == "true"'));
      expect(gradle, contains('Release signing env is incomplete'));
    });

    test('explicit transport ignores repeat-one trap', () {
      final player = read('lib/player.dart');
      expect(player, contains('_explicitNextIndex'));
      expect(player, contains('_activatePendingRestore'));
      // Only the handler's no-controller fallback may use the
      // raw platform next/previous (repeat-one trap).
      expect('seekToNext()'.allMatches(player).length, 1);
      expect('seekToPrevious()'.allMatches(player).length, 1);
    });

    test('workflow fails a debug-signed release', () {
      expect(workflow, contains('Android Debug'));
      expect(workflow, contains('exit 1'));
    });

    test('no keystore material in the tree', () {
      // Whole tree, not just android/: a decrypted keystore
      // dropped at the root or under .github/ is the same
      // leak. build/.dart_tool/.git are generated/VCS
      // internals. The one intentional exception is the
      // encrypted keystore CI decrypts, only at its known
      // path — a copy anywhere else fails too.
      const skip = {'build', '.dart_tool', '.git'};
      final pending = [Directory('.')];
      while (pending.isNotEmpty) {
        for (final entity in pending.removeLast().listSync(
          followLinks: false,
        )) {
          final name = entity.path.split('/').last.toLowerCase();
          if (entity is Directory) {
            if (!skip.contains(name)) pending.add(entity);
            continue;
          }
          if (name.endsWith('.jks.enc')) {
            expect(
              entity.path,
              contains('.github/signing/'),
              reason: entity.path,
            );
            continue;
          }
          expect(
            name.endsWith('.jks') ||
                name.endsWith('.keystore') ||
                name.endsWith('.p12') ||
                name.endsWith('.pfx') ||
                name == 'key.properties',
            isFalse,
            reason: entity.path,
          );
        }
      }
    });

    test('root gitignore blocks keystores, not the encrypted one', () {
      final lines = read('.gitignore')
          .split('\n')
          .map((line) => line.trim())
          .toSet();
      for (final pattern in [
        '*.jks',
        '*.keystore',
        '*.p12',
        '*.pfx',
        'key.properties',
      ]) {
        expect(lines, contains(pattern), reason: pattern);
      }
      // Ignoring the .enc would break CI signing on a fresh
      // clone that never commits it.
      expect(lines, isNot(contains('*.jks.enc')));
      expect(lines, isNot(contains('*.enc')));
    });

    test('workflow fails if the release tag ref already exists', () {
      // Checking only the release misses a tag with no
      // release, which gh release create would reuse,
      // pointing the release at the old commit. Checked
      // before the build and again at publish (race), and
      // only a 404 counts as "no such tag".
      expect('git/ref/tags/'.allMatches(workflow).length, 2);
      expect('HTTP 404'.allMatches(workflow).length, 2);
      expect(
        workflow.indexOf('git/ref/tags/'),
        lessThan(workflow.indexOf('flutter test')),
      );
      expect(
        workflow.lastIndexOf('git/ref/tags/'),
        greaterThan(workflow.indexOf('Publish release')),
      );
      // A draft release has no tag ref yet, so the release
      // check stays as well.
      expect(workflow, contains('gh release view'));
    });

    test('keystore decrypts after tests and is deleted after build', () {
      // Analyze/test never invoke Gradle signing, so the
      // decrypted key must not exist while repo code runs;
      // the build is its only consumer, and verify/publish
      // need only the APK.
      final decrypt = workflow.indexOf('Decrypt release keystore');
      expect(decrypt, greaterThan(workflow.indexOf('flutter test')));
      expect(decrypt, lessThan(workflow.indexOf('Build release APK')));
      // Password via env, not argv (process-list visible).
      expect(workflow, contains('-pass env:KEYSTORE_PASSWORD'));
      expect(workflow, isNot(contains('-pass pass:')));
      final delete = workflow.indexOf('Delete decrypted keystore');
      expect(delete, greaterThan(workflow.indexOf('Build release APK')));
      expect(delete, lessThan(workflow.indexOf('Verify signing')));
      // always(): also cleans a partial decrypt/failed build.
      expect(workflow, contains('if: always()'));
      expect(workflow, contains(r'rm -f "$RUNNER_TEMP/echoglass-release.jks"'));
    });
  });

  group('notification artwork route', () {
    Song song({
      int albumId = 7,
      String uri = 'content://media/external/audio/media/42',
    }) => Song(
      id: '42',
      uri: uri,
      path: '/storage/emulated/0/Music/a.mp3',
      title: 'A',
      artist: 'B',
      album: 'C',
      albumId: albumId,
      durationMs: 1000,
      folder: '/storage/emulated/0/Music',
      dateAdded: 1,
    );

    test('API 29+ uses loadThumbnail on the song URI', () {
      final item = mediaItemFor(song(), sdkInt: 34);
      expect(item.artUri.toString(), 'content://media/external/audio/media/42');
      expect(item.extras?['loadThumbnailUri'], item.artUri.toString());
    });

    test('API 29+ keeps art for songs with no album id', () {
      final item = mediaItemFor(song(albumId: 0), sdkInt: 34);
      expect(item.artUri, isNotNull);
    });

    test('pre-29 and unknown SDK fall back to album-art provider', () {
      for (final sdk in [28, null]) {
        final item = mediaItemFor(song(), sdkInt: sdk);
        expect(
          item.artUri.toString(),
          'content://media/external/audio/albumart/7',
        );
        expect(item.extras?['loadThumbnailUri'], isNull);
      }
    });

    test('notification small icon is a real drawable resource', () {
      final icon = File(
        'android/app/src/main/res/drawable/ic_notification.xml',
      );
      expect(icon.existsSync(), isTrue);
      expect(read('lib/main.dart'), contains('drawable/ic_notification'));
    });
  });

  group('pass 12 native audit', () {
    final player = read('lib/player.dart');
    final widgetLayout = read(
      'android/app/src/main/res/layout/orbital_widget.xml',
    );
    final widgetInfo = read(
      'android/app/src/main/res/xml/orbital_widget_info.xml',
    );

    test('Dart and Kotlin channel methods are in exact parity', () {
      final dartMethods = RegExp(
        r"invokeMethod<[^;]*?'([A-Za-z]+)'",
        dotAll: true,
      ).allMatches(player).map((m) => m.group(1)).toSet();
      final kotlinMethods = RegExp(r'"([A-Za-z]+)" ->')
          .allMatches(mainActivity)
          .map((m) => m.group(1))
          .toSet();
      expect(dartMethods, isNotEmpty);
      expect(kotlinMethods, dartMethods);
    });

    test('activity-result and permission request codes are unique', () {
      // SAF launches go through launchSaf (liveness + Throwable
      // guard); the request codes still live at the call sites.
      final codes = RegExp(r'launchSaf\(intent, (\d+)\)')
          .allMatches(mainActivity)
          .map((m) => m.group(1))
          .toList();
      expect(codes.toSet(), {'7102', '7103', '7104', '7105'});
      expect(codes.toSet(), hasLength(codes.length));
      final all = RegExp(r'\b(710[1-6])\b')
          .allMatches(mainActivity)
          .map((m) => m.group(1))
          .toSet();
      expect(all, {'7101', '7102', '7103', '7104', '7105', '7106'});
    });

    test('pending SAF/permission state survives activity recreation', () {
      // audio_service caches the engine; the activity behind the
      // SAF picker can be destroyed and recreated, so pending
      // results must be process-wide and replies must not depend
      // on the originating activity instance.
      expect(mainActivity, contains('companion object'));
      expect(mainActivity, contains('Handler(Looper.getMainLooper())'));
      expect(mainActivity, isNot(contains('runOnUiThread {')));
    });

    test('background failures always complete the Dart future', () {
      // Throwable, not just Exception: OOM/linkage errors used
      // to kill the pool thread and hang the future forever.
      expect(
        RegExp(r'catch \(_: Throwable\)').allMatches(mainActivity).length,
        greaterThanOrEqualTo(5),
      );
      expect(mainActivity, contains('catch (e: Throwable)'));
    });

    test('null MediaStore cursor errors instead of blanking library', () {
      expect(mainActivity, contains('MediaStore query returned no cursor'));
    });

    test('tag-edit prefix stops at the header, not 32 MB of audio', () {
      expect(mainActivity, contains('readHeaderPrefix(it, max)'));
      expect(mainActivity, isNot(contains('readUpTo(it, max)')));
    });

    test('empty sidecars and USLT frames do not shadow real ones', () {
      expect(mainActivity, contains('if (text.isNotBlank()) return text'));
      expect(mainActivity, contains('if (!text.isNullOrBlank()) return text'));
      expect(mainActivity, contains('if (text.isNotEmpty()) return text'));
      expect(mainActivity, isNot(contains('if (frame.size < 5) return null')));
    });

    test('document names keep their extension when truncated', () {
      expect(mainActivity, contains('180 - ext.length'));
    });

    test('BOM-less UTF-16 text files are detected', () {
      expect(mainActivity, contains('oddNul > pairs / 4'));
      expect(mainActivity, contains('evenNul > pairs / 4'));
    });

    test('audioInfo size does not depend on the retriever', () {
      expect(
        mainActivity.indexOf('out["sizeBytes"]'),
        lessThan(mainActivity.indexOf('retriever.setDataSource')),
      );
    });

    test('widget fits its buttons at minimum resize', () {
      int dp(String src, String attr) =>
          int.parse(RegExp('$attr="(\\d+)dp"').firstMatch(src)!.group(1)!);
      final padTop = dp(widgetLayout, 'android:paddingTop');
      final padBottom = dp(widgetLayout, 'android:paddingBottom');
      // 52dp play button + vertical padding must fit the
      // minimum resize height (was 56dp with 14dp padding:
      // buttons clipped).
      expect(
        dp(widgetInfo, 'android:minResizeHeight'),
        greaterThanOrEqualTo(52 + padTop + padBottom),
      );
      // Buttons (48+52+48) + side padding + a readable title.
      expect(
        dp(widgetInfo, 'android:minResizeWidth'),
        greaterThanOrEqualTo(148 + 28 + 40),
      );
      expect(widgetInfo, contains('android:previewLayout'));
    });

    test('workflow validates the release tag and cannot race publish', () {
      expect(workflow, contains('concurrency:'));
      expect(workflow, contains('cancel-in-progress: false'));
      expect(workflow, contains(r"grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$'"));
      expect(workflow, isNot(contains(r'orbital-${{ inputs.release_tag }}')));
      // CI toolchain is pinned to the locally tested Flutter and
      // the committed lockfile; drift must be a deliberate bump.
      expect(workflow, contains('flutter-version: "3.50.4"'));
      expect(workflow, contains('flutter pub get --enforce-lockfile'));
      expect(workflow, contains('runs-on: ubuntu-24.04'));
      // Signing uses the proven route: decrypt the in-repo
      // encrypted keystore with the password secret. A base64
      // keystore secret was never created; referencing one
      // would fail every CI run at the decode step.
      expect(
        workflow,
        contains(
          'openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 '
          '-in .github/signing/echoglass-release.jks.enc',
        ),
      );
      expect(workflow, isNot(contains('ECHOGLASS_KEYSTORE_BASE64')));
      // Tag points at the built commit, not wherever main
      // moved to by publish time.
      expect(workflow, contains(r'--target "${{ github.sha }}"'));
    });
  });

  group('widget freshness + launch hardening', () {
    final app = read('lib/app.dart');
    final provider = read(
      'android/app/src/main/kotlin/com/shawon/echoglass/'
      'OrbitalWidgetProvider.kt',
    );
    final widgetInfo = read(
      'android/app/src/main/res/xml/orbital_widget_info.xml',
    );

    test('widget state is committed with a freshness stamp', () {
      // apply() could lose the last pause/track change when the
      // process was killed right after it; updatedAt drives
      // the provider stale-playing check.
      expect(
        mainActivity,
        contains('.putLong(\n                                    "updatedAt"'),
      );
      expect(mainActivity, contains('System.currentTimeMillis()'));
      expect(mainActivity, contains('.commit()'));
      expect(mainActivity, isNot(contains('.apply()')));
    });

    test('refresh guards each widget id like onUpdate', () {
      // refresh() used to loop unguarded: one widget throwing
      // (removed mid-refresh, bad RemoteViews) skipped every
      // later widget. Both loops now catch per id.
      expect('catch (_: Exception)'.allMatches(provider).length, 2);
      expect(
        provider,
        contains(
          'for (id in ids) {\n'
          '                try {\n'
          '                    manager.updateAppWidget(id, '
          'buildViews(context))',
        ),
      );
    });

    test('provider flips a stale playing icon, period is 30 min', () {
      expect(widgetInfo, contains('android:updatePeriodMillis="1800000"'));
      expect(provider, contains('getLong("updatedAt", 0L)'));
      expect(provider, contains('STALE_PLAYING_MS'));
      expect(provider, contains('playing && !stalePlaying'));
      // Threshold must comfortably exceed the Dart heartbeat,
      // or live playback would flip its own icon to play.
      final staleMin = int.parse(
        RegExp(r'STALE_PLAYING_MS = (\d+)L').firstMatch(provider)!.group(1)!,
      );
      final heartbeatMin = int.parse(
        RegExp(r'_widgetHeartbeat = Duration\(minutes: (\d+)\)')
            .firstMatch(app)!
            .group(1)!,
      );
      expect(staleMin, greaterThan(heartbeatMin * 2));
    });

    test('app forces widget sync after restore/resume/empty', () {
      // updateHomeWidget swallows channel errors, so the
      // dedupe alone could suppress a lost push forever.
      expect(
        '_syncWidget(force: true)'.allMatches(app).length,
        greaterThanOrEqualTo(5),
      );
      expect(app, contains('_scheduleWidgetRetry'));
      expect(app, contains('_restoreSettled'));
      expect(app, contains('heartbeatDue'));
    });

    test('launches check liveness and catch Throwable', () {
      expect(mainActivity, contains('!isFinishing && !isDestroyed'));
      expect(
        'activityAlive()'.allMatches(mainActivity).length,
        greaterThanOrEqualTo(4),
      );
      expect(mainActivity, contains('private fun launchSaf'));
      // Permission + notification launches are guarded too.
      expect(mainActivity, contains('private fun launchAudioPermission'));
      expect(
        'catch (_: Throwable)'.allMatches(mainActivity).length,
        greaterThanOrEqualTo(10),
      );
    });

    test('failed permission launch drains every waiter', () {
      expect(mainActivity, contains('private fun drainPermissionResults'));
      expect(
        'drainPermissionResults()'.allMatches(mainActivity).length,
        greaterThanOrEqualTo(3),
      );
      // Notification pending must reset when its launch throws
      // or the activity is dead, and deferred asks retry on
      // resume instead of being lost for the process.
      expect(
        'notificationRequestPending = false'.allMatches(mainActivity).length,
        greaterThanOrEqualTo(3),
      );
      expect(mainActivity, contains('override fun onResume()'));
      expect(mainActivity, contains('notificationRequestDeferred = true'));
    });

    test('cancel paths reply via reply(), never direct success', () {
      // A direct success on a detached engine throws inside
      // onActivityResult; reply() posts and swallows that.
      expect(mainActivity, isNot(contains('result?.success')));
      expect(mainActivity, contains('reply(result, false)'));
      expect(mainActivity, contains('reply(result, null)'));
    });

    test('every pending SAF field is cleared on all paths', () {
      for (final clear in [
        'pendingSaveContent = null',
        'pendingTaggedHeader = null',
        'pendingTaggedOffset = 0',
        'pendingTaggedUri = ""',
        'pendingTaggedPath = ""',
      ]) {
        // Launch-failure path + activity-result path.
        expect(
          clear.allMatches(mainActivity).length,
          greaterThanOrEqualTo(2),
          reason: clear,
        );
      }
    });

    test('empty created doc is deleted when pending is lost', () {
      expect(mainActivity, contains('private fun deleteCreatedDocument'));
      // saveText cancel + lost, saveTagged cancel + lost.
      expect(
        'deleteCreatedDocument(uri)'.allMatches(mainActivity).length,
        greaterThanOrEqualTo(4),
      );
      expect(mainActivity, contains('content == null'));
      expect(mainActivity, contains('header == null'));
    });

    group('widget sync behaviour', () {
      TestWidgetsFlutterBinding.ensureInitialized();
      final widgetCalls = <Map<dynamic, dynamic>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('echoglass/media'),
        (call) async {
          if (call.method == 'updateWidget') {
            widgetCalls.add(call.arguments as Map<dynamic, dynamic>);
            return true;
          }
          return switch (call.method) {
            'hasPermission' || 'requestPermission' => false,
            _ => true,
          };
        },
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.just_audio.methods'),
        (call) async =>
            call.method.startsWith('dispose') ? <String, dynamic>{} : null,
      );

      Song mkSong(int i) => Song(
        id: '$i',
        uri: 'content://media/$i',
        path: '/music/track $i.mp3',
        title: 'Track $i',
        artist: 'Artist',
        album: 'Album',
        albumId: 1,
        durationMs: 180000,
        folder: '/music',
        dateAdded: 1700000000 + i,
        genre: '',
        year: 2020,
      );

      AppState mkState() {
        final c = PlayerController(EchoAudioHandler(AudioPlayer()))
          ..listenIndex();
        return AppState(c);
      }

      test('restore pushes the track, never the placeholder first', () async {
        SharedPreferences.setMockInitialValues({
          'resumeQueue': ['1', '2'],
          'resumeIndex': 1,
          'resumePosMs': 60000,
        });
        widgetCalls.clear();
        final state = mkState();
        state.songs = [mkSong(1), mkSong(2)];
        await state.init();
        // The playing listener fires before the restore with
        // no current song; that placeholder push used to
        // clobber the widget and nothing pushed the restored
        // paused track back over it.
        expect(widgetCalls, isNotEmpty);
        expect(widgetCalls.map((c) => c['title']), everyElement('Track 2'));
        expect(widgetCalls.last['playing'], isFalse);

        // Resume forces past the dedupe, then the bounded
        // retry re-pushes the identical state once more.
        widgetCalls.clear();
        await state.onResumed();
        expect(widgetCalls.map((c) => c['title']), ['Track 2']);
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        expect(widgetCalls.map((c) => c['title']), [
          'Track 2',
          'Track 2',
        ], reason: 'forced push + one blind retry');
        state.dispose();
      });

      test('genuinely empty restore may push the placeholder', () async {
        SharedPreferences.setMockInitialValues({});
        widgetCalls.clear();
        final state = mkState();
        state.songs = [mkSong(1)];
        await state.init();
        expect(widgetCalls, isNotEmpty);
        expect(widgetCalls.last['title'], 'Orbital');
        expect(widgetCalls.last['artist'], 'Tap to open');
        state.dispose();
      });
    });
  });
}
