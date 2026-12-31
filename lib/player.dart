import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'cue.dart';
import 'models.dart';
import 'replay_gain.dart';
import 'tag_edit.dart';

const _channel = MethodChannel('echoglass/media');

// The media channel is registered by MainActivity; a headless
// engine (widget/headset after process death) has no handler,
// and an uncaught MissingPluginException here used to abort
// init before runApp — blank screen when the app was opened.
Future<bool> hasAudioPermission() async {
  try {
    return await _channel.invokeMethod<bool>('hasPermission') ?? false;
  } catch (_) {
    return false;
  }
}

Future<bool> requestAudioPermission() async {
  try {
    return await _channel.invokeMethod<bool>('requestPermission') ?? false;
  } catch (_) {
    return false;
  }
}

/// Android 13+ runtime notification permission. Without it the
/// playback notification (and its controls) never appears in the
/// shade, even though the media session itself is running.
Future<void> requestNotificationPermission() async {
  try {
    await _channel.invokeMethod<void>('requestNotificationPermission');
  } catch (_) {}
}

/// Refresh the home-screen widget (title/artist/play state).
/// Native side stores these and re-renders every widget instance;
/// buttons route back through the media session.
Future<void> updateHomeWidget({
  required String title,
  required String artist,
  required bool playing,
}) async {
  try {
    await _channel.invokeMethod<void>('updateWidget', {
      'title': title,
      'artist': artist,
      'playing': playing,
    });
  } catch (_) {}
}

/// Open Orbital's system Settings page (permanently-denied
/// permission escape hatch).
Future<void> openAppSettings() async {
  try {
    await _channel.invokeMethod<void>('openAppSettings');
  } catch (_) {}
}

/// Android API level, fetched once at startup. Drives the
/// artwork route in [mediaItemFor]: loadThumbnail (API 29+)
/// vs the legacy album-art provider.
int? _androidSdkInt;

Future<void> loadAndroidSdkInt() async {
  try {
    _androidSdkInt = await _channel.invokeMethod<int>('sdkInt');
  } catch (_) {}
}

/// Open a web link in the browser (Studio About → GitHub).
Future<void> openExternalUrl(String url) async {
  try {
    await _channel.invokeMethod<void>('openUrl', {'url': url});
  } catch (_) {}
}

Future<List<Song>> queryLibrary() async {
  final raw = await _channel.invokeMethod<List<dynamic>>('querySongs');
  final songs = <Song>[];
  for (final e in raw ?? []) {
    if (e is! Map) continue;
    final s = Song.fromMap(e);
    if (s.uri.isEmpty && s.path.isEmpty) continue;
    songs.add(s);
  }
  // Multi-volume MediaStore returns the same file under
  // different ids/path aliases; collapse to one library entry.
  return expandCueLibrary(dedupeLibrarySongs(songs));
}

/// Replace songs that have a sibling .cue with their virtual
/// tracks (one batched native call). Any failure keeps the
/// original library exactly as MediaStore reported it.
Future<List<Song>> expandCueLibrary(List<Song> songs) async {
  try {
    final paths = songs.map((s) => s.path).where((p) => p.isNotEmpty).toList();
    if (paths.isEmpty) return songs;
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'sidecarCues',
      {'paths': paths},
    );
    if (raw == null || raw.isEmpty) return songs;
    final cues = raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    final out = <Song>[];
    for (final s in songs) {
      final text = cues[s.path];
      final sheet = text == null ? null : parseCue(text);
      final expanded = sheet == null ? null : expandCue(s, sheet);
      if (expanded != null) {
        out.addAll(expanded);
      } else {
        out.add(s);
      }
    }
    return out;
  } catch (_) {
    return songs;
  }
}

final _artworkInFlight = <String, Future<_ArtworkResult>>{};

/// Completed artwork by file identity, so a rescan (which
/// rebuilds every Song) and CUE tracks of one file do not
/// refetch/redecode the same cover. Keyed with size+dateAdded
/// so a replaced/retagged file is not stuck with stale art.
/// Bounded and LRU-refreshed: covers are tens of KB each.
final _artworkCache = <String, Uint8List>{};

/// Missing-cover answers, briefly: without this every rescan
/// refetched every absent cover, but a cover can appear once
/// MediaStore finishes scanning, so negatives expire.
final _artworkMissingAt = <String, DateTime>{};
const _artworkMissingTtl = Duration(seconds: 60);

/// Artwork gate: rows instantiate faster than native thumbnails
/// complete during a fast scroll. At most 3 channel calls run
/// (leaving native pool capacity for library/lyrics/SAF) and at
/// most 64 wait; overflow drops the oldest waiter as "retry
/// later" rather than queueing stale rows unboundedly. The
/// current song's seed fetch jumps the queue.
const _artworkMaxConcurrent = 3;
const _artworkMaxQueued = 64;
var _artworkRunning = 0;
final _artworkQueue = <_ArtworkJob>[];

class _ArtworkResult {
  const _ArtworkResult(this.bytes, {this.retryable = false});
  final Uint8List? bytes;

  /// Dropped by the gate or channel failed: not a missing
  /// cover, so the song must not be marked tried.
  final bool retryable;
}

class _ArtworkJob {
  _ArtworkJob(this.run, {required this.priority});
  final Future<_ArtworkResult> Function() run;
  final bool priority;
  final completer = Completer<_ArtworkResult>();
}

void _pumpArtworkQueue() {
  while (_artworkRunning < _artworkMaxConcurrent && _artworkQueue.isNotEmpty) {
    final i = _artworkQueue.indexWhere((j) => j.priority);
    final job = _artworkQueue.removeAt(i < 0 ? 0 : i);
    _artworkRunning++;
    job
        .run()
        .then(
          job.completer.complete,
          onError: (_) => job.completer.complete(
            const _ArtworkResult(null, retryable: true),
          ),
        )
        .whenComplete(() {
          _artworkRunning--;
          _pumpArtworkQueue();
        });
  }
}

Future<_ArtworkResult> _gatedArtwork(
  Future<_ArtworkResult> Function() run, {
  required bool priority,
}) {
  if (_artworkRunning >= _artworkMaxConcurrent &&
      _artworkQueue.length >= _artworkMaxQueued) {
    // Drop the oldest non-priority waiter (a scrolled-past row).
    final i = _artworkQueue.indexWhere((j) => !j.priority);
    if (i >= 0) {
      _artworkQueue
          .removeAt(i)
          .completer
          .complete(const _ArtworkResult(null, retryable: true));
    } else if (!priority) {
      return Future.value(const _ArtworkResult(null, retryable: true));
    }
  }
  final job = _ArtworkJob(run, priority: priority);
  _artworkQueue.add(job);
  _pumpArtworkQueue();
  return job.completer.future;
}

String _artworkKey(Song s) {
  // CUE virtual ids are "<mediaId>#cue<n>"; every slice of the
  // file shares its cover.
  final realId = s.id.split('#').first;
  final file = realId.isNotEmpty
      ? 'id:$realId'
      : (s.uri.isNotEmpty ? 'uri:${s.uri}' : 'path:${s.path}');
  return '$file|${s.albumId}|${s.sizeBytes}|${s.dateAdded}';
}

Future<Uint8List?> fetchArtwork(Song s, {bool priority = false}) {
  if (s.artwork != null && s.artwork!.isNotEmpty) {
    return Future.value(s.artwork);
  }
  if (s.artworkTried) return Future.value(null);
  final key = _artworkKey(s);
  final cached = _artworkCache.remove(key);
  if (cached != null) {
    _artworkCache[key] = cached; // LRU refresh
    s.artwork = cached;
    s.artworkTried = true;
    return Future.value(cached);
  }
  final missingAt = _artworkMissingAt[key];
  if (missingAt != null &&
      DateTime.now().difference(missingAt) < _artworkMissingTtl) {
    s.artworkTried = true;
    return Future.value(null);
  }
  // Dedupe concurrent asks for the same file — keyed by file,
  // not song id, so empty/duplicate ids cannot steal another
  // song's cover (or leave it permanently artless).
  final future = _artworkInFlight.putIfAbsent(
    key,
    () =>
        _gatedArtwork(() async {
          Uint8List? bytes;
          try {
            bytes = await _channel.invokeMethod<Uint8List>('artwork', {
              'id': s.id.split('#').first,
              'albumId': s.albumId,
            });
          } catch (_) {
            // Channel failure (incl. headless missing handler) is
            // not a missing cover; allow a later retry.
            return const _ArtworkResult(null, retryable: true);
          }
          // An empty byte list is a missing cover, not an image:
          // Image.memory on it throws a decode error in the row.
          if (bytes != null && bytes.isEmpty) bytes = null;
          if (bytes != null) {
            _artworkMissingAt.remove(key);
            _artworkCache[key] = bytes;
            while (_artworkCache.length > 128) {
              _artworkCache.remove(_artworkCache.keys.first);
            }
          } else {
            _artworkMissingAt[key] = DateTime.now();
            while (_artworkMissingAt.length > 512) {
              _artworkMissingAt.remove(_artworkMissingAt.keys.first);
            }
          }
          return _ArtworkResult(bytes);
        }, priority: priority).whenComplete(() {
          _artworkInFlight.remove(key);
        }),
  );
  return future.then((result) {
    if (!result.retryable) {
      s.artwork = result.bytes;
      s.artworkTried = true;
    }
    return result.bytes;
  });
}

/// Sidecar .lrc/.txt next to the song (native side falls back to a
/// MediaStore.Files lookup under scoped storage).
Future<String?> fetchSidecarLyrics(Song s) async {
  try {
    return await _channel.invokeMethod<String>('sidecarLyrics', {
      'path': s.path,
      'uri': s.uri,
    });
  } catch (_) {
    return null;
  }
}

/// Lyrics embedded in the file's ID3 USLT tag.
Future<String?> fetchEmbeddedLyrics(Song s) async {
  try {
    return await _channel.invokeMethod<String>('embeddedLyrics', {
      'path': s.path,
      'uri': s.uri,
    });
  } catch (_) {
    return null;
  }
}

/// Manual .lrc picker (system document picker, read as UTF-8).
Future<String?> pickTextFile() async {
  try {
    return await _channel.invokeMethod<String>('pickTextFile');
  } catch (_) {
    return null;
  }
}

Future<bool> saveTextFile(String name, String content) async {
  try {
    return await _channel.invokeMethod<bool>('saveTextFile', {
          'name': name,
          'content': content,
        }) ??
        false;
  } catch (_) {
    return false;
  }
}

/// Real audio quality of a file (bitrate/sample rate/bits),
/// read natively from the file — Qobuz-style honest labelling.
Future<Map<String, dynamic>> fetchAudioInfo(Song s) async {
  try {
    final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'audioInfo',
      {'path': s.path, 'uri': s.uri},
    );
    return (raw ?? {}).map((k, v) => MapEntry(k.toString(), v));
  } catch (_) {
    return {};
  }
}

/// Safe tag editing: read the header prefix, compute the new
/// tagged header in Dart, then SAF-write a tagged COPY (original
/// untouched = backup). Returns null on unsupported/corrupt.
Future<TaggedHeader?> prepareTaggedHeader(Song s, TagEdits edits) async {
  try {
    final prefix = await _channel.invokeMethod<Uint8List>('readFilePrefix', {
      'path': s.path,
      'uri': s.uri,
      'max': 32 * 1024 * 1024,
    });
    if (prefix == null) return null;
    return buildTaggedHeader(prefix, edits);
  } catch (_) {
    return null;
  }
}

Future<bool> saveTaggedCopy(Song s, String name, TaggedHeader h) async {
  try {
    return await _channel.invokeMethod<bool>('saveTaggedCopy', {
          'name': name,
          'uri': s.uri,
          'path': s.path,
          'header': h.bytes,
          'audioOffset': h.audioOffset,
        }) ??
        false;
  } catch (_) {
    return false;
  }
}

Future<String?> pickLyricsFile() async {
  try {
    return await _channel.invokeMethod<String>('pickLrc');
  } catch (_) {
    return null;
  }
}

/// Dominant saturated colour of artwork bytes -> theme seed.
/// Samples a downscaled decode; picks the most saturated frequent hue.
Future<Color?> dominantColor(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 48,
      targetHeight: 48,
    );
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    final px = data.buffer.asUint8List();
    var bestScore = -1.0;
    Color? best;
    for (var i = 0; i + 3 < px.length; i += 16) {
      final r = px[i], g = px[i + 1], b = px[i + 2];
      final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));
      if (hsv.value < 0.15 || hsv.value > 0.98) continue;
      final score = hsv.saturation * 2 + (1 - (hsv.value - 0.65).abs());
      if (score > bestScore) {
        bestScore = score;
        best = hsv
            .withSaturation(hsv.saturation.clamp(0.45, 0.95))
            .withValue(hsv.value.clamp(0.45, 0.9))
            .toColor();
      }
    }
    return best;
  } catch (_) {
    return null;
  }
}

/// Stable solid colour for a song/album without artwork.
Color fallbackColor(String key) {
  const palette = [
    Color(0xFF7C3AED),
    Color(0xFF0EA5E9),
    Color(0xFFEC4899),
    Color(0xFFF59E0B),
    Color(0xFF10B981),
    Color(0xFFEF4444),
    Color(0xFF6366F1),
    Color(0xFF14B8A6),
  ];
  var h = 0;
  for (final c in key.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return palette[h % palette.length];
}

/// Shuffle order that keeps queue edits predictable.
///
/// just_audio's [DefaultShuffleOrder] inserts a newly added track
/// at a *random* position in the shuffle order — including before
/// the current track, where it may not play at all this cycle.
/// That silently broke Play Next / Add to Queue under shuffle.
/// Here inserts append to the end of the play order by default,
/// and the controller can ask for the next insert to land
/// immediately after the current track (Play Next).
class OrbitalShuffleOrder extends ShuffleOrder {
  OrbitalShuffleOrder({math.Random? random})
    : _random = random ?? math.Random();
  final math.Random _random;

  @override
  final List<int> indices = [];

  int? _insertAfter;
  bool _appendNext = false;
  int? _preferInitial;
  bool _preserveNextShuffle = false;

  /// Head the next shuffle with [index] instead of the
  /// initialIndex just_audio passes (its platform currentIndex,
  /// stale after a paused restore). player.shuffle() is still
  /// called, so sequence state and the platform order update.
  void preferInitialIndex(int index) => _preferInitial = index;

  /// Make the next shuffle() a no-op that only rebroadcasts
  /// the restored order (error-recovery reload).
  void preserveOnNextShuffle() => _preserveNextShuffle = true;

  /// The next single insert goes right after [currentIndex] in
  /// play order, whatever its list position is.
  void insertAfterCurrent(int currentIndex) {
    _insertAfter = currentIndex;
    _appendNext = false;
  }

  /// The next single insert goes last in play order.
  void appendNext() {
    _appendNext = true;
    _insertAfter = null;
  }

  /// Restore an exact play order (error-recovery reload must not
  /// reshuffle the rest of the queue). Ignored unless [order] is
  /// a permutation of the current indices.
  void restoreOrder(List<int> order) {
    if (order.length != indices.length) return;
    final seen = order.toSet();
    if (seen.length != order.length) return;
    if (seen.any((i) => i < 0 || i >= indices.length)) return;
    indices
      ..clear()
      ..addAll(order);
  }

  @override
  void shuffle({int? initialIndex}) {
    final head = _preferInitial ?? initialIndex;
    _preferInitial = null;
    if (_preserveNextShuffle) {
      _preserveNextShuffle = false;
      return;
    }
    if (indices.length <= 1) return;
    indices.shuffle(_random);
    if (head == null) return;
    final swapPos = indices.indexOf(head);
    if (swapPos < 0) return;
    indices[swapPos] = indices[0];
    indices[0] = head;
  }

  @override
  void insert(int index, int count) {
    for (var i = 0; i < indices.length; i++) {
      if (indices[i] >= index) indices[i] += count;
    }
    final fresh = List.generate(count, (i) => index + i);
    final after = _insertAfter;
    if (count == 1 && after != null && !_appendNext) {
      // [after] was recorded before the insertion shifted list
      // positions; adjust it the same way existing indices were.
      final adjusted = after >= index ? after + count : after;
      final pos = indices.indexOf(adjusted);
      indices.insert(pos < 0 ? indices.length : pos + 1, fresh.single);
    } else {
      indices.addAll(fresh);
    }
    _insertAfter = null;
    _appendNext = false;
  }

  @override
  void removeRange(int start, int end) {
    final count = end - start;
    final removed = List.generate(count, (i) => start + i).toSet();
    indices.removeWhere(removed.contains);
    for (var i = 0; i < indices.length; i++) {
      if (indices[i] >= end) indices[i] -= count;
    }
  }

  @override
  void clear() {
    indices.clear();
    _insertAfter = null;
    _appendNext = false;
    _preferInitial = null;
    _preserveNextShuffle = false;
  }
}

class EchoAudioHandler extends BaseAudioHandler with SeekHandler {
  void Function()? onModeChanged;

  /// Transport intents from the notification / lock screen /
  /// headset / Bluetooth / widget. The controller registers
  /// these so system controls get exactly the in-app behaviour:
  /// volume restore after a fade, fade-on-toggle, restart-if-deep
  /// previous, completed-track restart, resume saving. Driving
  /// the raw player here was a silent-playback route: pause
  /// during a crossfade/sleep fade, resume from the notification,
  /// and volume stayed at ~0 while the timer advanced.
  Future<void> Function()? onPlayRequest;
  Future<void> Function()? onPauseRequest;
  Future<void> Function()? onNextRequest;
  Future<void> Function()? onPreviousRequest;
  Future<void> Function(Duration position)? onSeekRequest;
  Future<void> Function(int index)? onSkipToQueueItemRequest;
  Future<void> Function()? onStopRequest;
  Future<void> Function()? onPrepareRequest;
  Future<void> Function(double speed)? onSpeedRequest;
  Future<void> Function(int index)? onPrepareItemRequest;
  Future<void> Function(bool enabled)? onShuffleRequest;
  Future<void> Function(LoopMode mode)? onRepeatRequest;
  Future<void> Function()? onToggleRequest;

  /// After a paused restore the platform can emit a stale
  /// currentIndex (0) after the restored index was already
  /// applied; emissions that disagree with this guard are
  /// ignored so the notification doesn't flip to the wrong song.
  int? indexGuard;

  EchoAudioHandler(this.player) {
    player.playbackEventStream.listen((event) {
      _broadcast(event.currentIndex);
      // MediaStore duration can be missing or wrong (VBR, CUE);
      // the decoder's real duration is what the system seek bar
      // must show. playbackEvent carries duration + index
      // together, so this never stamps one track's duration
      // onto another.
      final dur = event.duration;
      final idx = event.currentIndex;
      final item = mediaItem.valueOrNull;
      if (dur != null &&
          dur > Duration.zero &&
          idx != null &&
          idx >= 0 &&
          idx < queue.value.length &&
          item != null &&
          item.id == queue.value[idx].id &&
          item.duration != dur) {
        mediaItem.add(item.copyWith(duration: dur));
      }
    });
    // Speed / loop / shuffle changes made while paused emit no
    // playback event; without these the system controls keep
    // showing the stale mode until the next play.
    player.speedStream.listen((_) => _broadcast(null));
    player.sequenceStateStream.listen((_) => _broadcast(null));
    player.currentIndexStream.listen((i) {
      if (indexGuard != null && i != indexGuard) return;
      if (i != null && i >= 0 && i < queue.value.length) {
        mediaItem.add(queue.value[i]);
      }
    });
  }

  final AudioPlayer player;

  void _broadcast(int? queueIndex) {
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (player.playing &&
              player.processingState != ProcessingState.completed)
            MediaControl.pause
          else
            MediaControl.play,
          MediaControl.skipToNext,
        ],
        androidCompactActionIndices: const [0, 1, 2],
        // Seek bar + headset/Bluetooth long-press seek, and
        // repeat/shuffle toggles in system media controls.
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.setRepeatMode,
          MediaAction.setShuffleMode,
          MediaAction.setSpeed,
        },
        repeatMode: switch (player.loopMode) {
          LoopMode.off => AudioServiceRepeatMode.none,
          LoopMode.one => AudioServiceRepeatMode.one,
          LoopMode.all => AudioServiceRepeatMode.all,
        },
        shuffleMode: player.shuffleModeEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        processingState: const {
          ProcessingState.idle: AudioProcessingState.idle,
          ProcessingState.loading: AudioProcessingState.loading,
          ProcessingState.buffering: AudioProcessingState.buffering,
          ProcessingState.ready: AudioProcessingState.ready,
          ProcessingState.completed: AudioProcessingState.completed,
        }[player.processingState]!,
        playing:
            player.playing &&
            player.processingState != ProcessingState.completed,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
        // A stale platform index after a paused restore must
        // not point the system queue at the wrong track while
        // mediaItem (guarded separately) shows the right one.
        queueIndex:
            (indexGuard != null &&
                queueIndex != null &&
                queueIndex != indexGuard)
            ? indexGuard
            : queueIndex ?? indexGuard ?? player.currentIndex,
      ),
    );
  }

  /// System prepare (Android Auto / headset reconnect): load
  /// the saved queue paused so controls show the real track.
  @override
  Future<void> prepare() async {
    await onPrepareRequest?.call();
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (onSpeedRequest != null) {
      await onSpeedRequest!(speed);
    } else {
      await player.setSpeed(speed);
    }
  }

  /// Browse tree for Android Auto / Bluetooth: the current
  /// queue as playable items (previously empty, so car
  /// displays showed nothing at all).
  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    if (parentMediaId == AudioService.browsableRootId ||
        parentMediaId == AudioService.recentRootId) {
      if (queue.value.isEmpty) await onPrepareRequest?.call();
      return List.of(queue.value);
    }
    return const [];
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    var index = queue.value.indexWhere((item) => item.id == mediaId);
    if (index < 0) {
      await onPrepareRequest?.call();
      index = queue.value.indexWhere((item) => item.id == mediaId);
    }
    if (index >= 0) await skipToQueueItem(index);
  }

  @override
  Future<void> prepareFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    if (queue.value.isEmpty) await onPrepareRequest?.call();
    final index = queue.value.indexWhere((item) => item.id == mediaId);
    if (index >= 0) await onPrepareItemRequest?.call(index);
  }

  @override
  Future<void> play() async =>
      onPlayRequest != null ? onPlayRequest!() : player.play();
  @override
  Future<void> pause() async =>
      onPauseRequest != null ? onPauseRequest!() : player.pause();
  @override
  Future<void> seek(Duration position) async =>
      onSeekRequest != null ? onSeekRequest!(position) : player.seek(position);
  @override
  Future<void> skipToNext() async =>
      onNextRequest != null ? onNextRequest!() : player.seekToNext();
  @override
  Future<void> skipToPrevious() async => onPreviousRequest != null
      ? onPreviousRequest!()
      : player.seekToPrevious();
  @override
  Future<void> stop() async {
    if (onStopRequest != null) await onStopRequest!();
    await player.stop();
    await super.stop();
  }

  /// Headset/Bluetooth single-button press toggles playback,
  /// through the same path as the in-app play button.
  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.next:
        await skipToNext();
      case MediaButton.previous:
        await skipToPrevious();
      case MediaButton.media:
        // Controller toggle, not playing-flag branching: a
        // second press during the pause fade must cancel the
        // pause, and the raw flag still reads "playing" then.
        if (onToggleRequest != null) {
          await onToggleRequest!();
        } else if (player.playing) {
          await pause();
        } else {
          await play();
        }
    }
  }

  @override
  Future<void> fastForward() => _seekBy(const Duration(seconds: 10));
  @override
  Future<void> rewind() => _seekBy(const Duration(seconds: -10));

  Future<void> _seekBy(Duration delta) async {
    await seek(
      cappedSeekTarget(
        player.position + delta,
        player.duration ?? Duration.zero,
      ),
    );
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= queue.value.length) return;
    if (onSkipToQueueItemRequest != null) {
      await onSkipToQueueItemRequest!(index);
    } else {
      await player.seek(Duration.zero, index: index);
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final mode = switch (repeatMode) {
      AudioServiceRepeatMode.none => LoopMode.off,
      AudioServiceRepeatMode.one => LoopMode.one,
      _ => LoopMode.all,
    };
    // Through the controller like every other system control,
    // so its loop field and persistence stay in step.
    if (onRepeatRequest != null) {
      await onRepeatRequest!(mode);
    } else {
      await player.setLoopMode(mode);
      onModeChanged?.call();
    }
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enable = shuffleMode != AudioServiceShuffleMode.none;
    // Through the controller: shuffling here headed the order
    // with the stale platform index after a paused restore,
    // burying the current track mid-order.
    if (onShuffleRequest != null) {
      await onShuffleRequest!(enable);
      return;
    }
    if (enable == player.shuffleModeEnabled) {
      onModeChanged?.call();
      return;
    }
    await player.setShuffleModeEnabled(enable);
    if (enable) await player.shuffle();
    onModeChanged?.call();
  }

  /// Swiping the app away while paused ends the session cleanly;
  /// while playing, background playback continues (foreground
  /// service), matching every serious player.
  @override
  Future<void> onTaskRemoved() async {
    if (!player.playing) await stop();
  }
}

/// Playback source for a song; CUE virtual tracks clip their
/// slice of the real file so position/duration/next all behave
/// like an ordinary track.
Uri _safeUri(Song s) {
  // A malformed MediaStore uri must not throw FormatException
  // into queue building; fall back to the file path.
  for (final candidate in [s.uri, s.path]) {
    if (candidate.isEmpty) continue;
    try {
      final u = Uri.parse(candidate);
      if (u.hasScheme) return u;
      return Uri.file(candidate);
    } catch (_) {
      try {
        return Uri.file(candidate);
      } catch (_) {}
    }
  }
  return Uri.parse('about:blank');
}

AudioSource sourceFor(Song s) {
  final uri = AudioSource.uri(_safeUri(s), tag: s.id);
  final startMs = s.cueStartMs;
  if (startMs == null || startMs < 0) return uri;
  final endMs = s.cueEndMs;
  if (endMs != null && endMs <= startMs) return uri;
  return ClippingAudioSource(
    child: uri,
    start: Duration(milliseconds: startMs),
    end: endMs == null ? null : Duration(milliseconds: endMs),
    tag: s.id,
  );
}

/// Notification / media-session metadata. On API 29+ the art
/// URI is the song itself with a loadThumbnailUri extra, so
/// audio_service loads the cover via ContentResolver
/// .loadThumbnail — the same fresh artwork the app shows,
/// including embedded art on songs with no album id. The
/// legacy album-art provider URI is the pre-29 fallback (and
/// can serve stale art after a retag, which is why it is no
/// longer the primary route).
MediaItem mediaItemFor(Song s, {int? sdkInt}) {
  final sdk = sdkInt ?? _androidSdkInt;
  final useThumbnail =
      sdk != null && sdk >= 29 && s.uri.startsWith('content://');
  return MediaItem(
    id: s.id,
    title: s.title,
    artist: s.artist,
    album: s.album,
    genre: s.genre.isEmpty ? null : s.genre,
    duration: s.duration,
    artUri: useThumbnail
        ? Uri.parse(s.uri)
        : s.albumId > 0
        ? Uri.parse('content://media/external/audio/albumart/${s.albumId}')
        : null,
    extras: {
      if (s.trackNumber > 0) 'trackNumber': s.trackNumber,
      if (useThumbnail) 'loadThumbnailUri': s.uri,
    },
  );
}

/// Seek target for in-track seeks (lyrics tap, waveform slider
/// steps, headset ±10s): land just before the end, because
/// seeking to exactly the duration completes/skips the track
/// instead of playing its last seconds. An unknown duration
/// leaves the target alone (seekTo clamps against metadata).
Duration cappedSeekTarget(Duration target, Duration duration) {
  if (target.isNegative) return Duration.zero;
  if (duration > const Duration(seconds: 1) &&
      target > duration - const Duration(milliseconds: 500)) {
    return duration - const Duration(milliseconds: 500);
  }
  return target;
}

/// Which feature currently owns a volume fade. Cancelling one
/// feature (sleep timer off, crossfade seek-back) must never
/// cancel another feature's fade. toggleOut is separate from
/// toggle (fade-in) so a play/toggle press during the pause
/// fade can cancel the pause instead of being ignored.
enum _FadeOwner { none, crossfadeOut, crossfadeIn, sleep, toggle, toggleOut }

class PlayerController extends ChangeNotifier {
  PlayerController(this.handler, {this.equalizer, this.loudness}) {
    handler.onModeChanged = () {
      loop = player.loopMode;
      shuffle = player.shuffleModeEnabled;
      onPlaybackMode?.call();
      notifyListeners();
    };
    // System transport (notification/headset/Bluetooth/widget)
    // goes through the controller, never the raw player.
    handler.onPlayRequest = play;
    handler.onPauseRequest = pause;
    handler.onNextRequest = next;
    handler.onPreviousRequest = previous;
    handler.onSeekRequest = seekTo;
    handler.onSkipToQueueItemRequest = playQueueItem;
    handler.onSpeedRequest = setSpeed;
    handler.onShuffleRequest = setShuffle;
    handler.onRepeatRequest = setLoopMode;
    handler.onToggleRequest = toggle;
    handler.onPrepareItemRequest = (index) async {
      if (index < 0 || index >= queueSongs.length) return;
      await seekTo(Duration.zero, index: index);
    };
    handler.onPrepareRequest = () async {
      if (queueSongs.isEmpty) await onPrepareEmpty?.call();
    };
    handler.onStopRequest = () async {
      _bumpTransport();
      if (_loadInFlight) {
        // Stop supersedes the load itself, not just its play
        // intent: bumping the queue generation makes the load
        // abort at its next generation check and drops waiters
        // captured under it (queue mutations, queue-item taps)
        // instead of letting them act on the stopped queue
        // when the load lands. With no load in flight the
        // generation stays put, so a pending paused restore
        // still activates on the next play.
        _queueGen++;
        _loadIntentGen = _queueGen;
        _loadIntentPlay = false;
      }
      _cancelSleepIfFading();
      await _restoreVolume();
      onResumeSave?.call();
    };
  }
  final EchoAudioHandler handler;

  /// Android system audio effects (equalizer + loudness),
  /// wired into the player's AudioPipeline in main(). Null in
  /// tests/previews, where the Sound panel shows as unavailable.
  final AndroidEqualizer? equalizer;
  final AndroidLoudnessEnhancer? loudness;
  AudioPlayer get player => handler.player;

  List<Song> queueSongs = [];
  Song? current;

  /// Controller-tracked queue position. The platform player can
  /// report a stale index (notably after a paused restore with
  /// preload disabled), while [current] is already correct.
  /// Queue mutations must therefore never blindly trust
  /// `player.currentIndex`; see [currentIndex].
  int _trackedIndex = 0;
  Color seed = const Color(0xFF7C3AED);
  bool shuffle = false;
  void Function()? onPlaybackMode;
  LoopMode loop = LoopMode.off;
  double speed = 1.0;
  double pitch = 1.0;
  double crossfadeSecs = 0; // 0 = off, max 12 (volume-blend crossfade)
  DateTime? sleepEndsAt;
  int? sleepMinutes; // chosen preset, for the sleep sheet
  Timer? _sleepTimer;
  Timer? _sleepFadeTimer;

  /// Generation of the current sleep timer. Replacing or
  /// cancelling the timer bumps it, so a fade/expiry callback
  /// from the old timer (including the expiry continuation
  /// after its pause await) can never clear the new timer's
  /// state or steal its fade.
  int _sleepGen = 0;
  bool _crossfading = false;

  /// Bumped on every explicit transport intent (play, pause,
  /// seek, next/previous, queue replacement, stop, sleep
  /// expiry). Async work that started under an older intent —
  /// a pause fade, error recovery, a pending seek — rechecks
  /// it before landing, so non-user events (crossfade, sleep
  /// fade, decoder error) cannot steal a user pause, and a
  /// newer user action always wins over stale recovery.
  int _transportGen = 0;
  int _bumpTransport() => ++_transportGen;

  /// Transport generation of a pause fade still in flight.
  /// While it equals [_transportGen] the user has asked to
  /// pause and nothing newer has superseded that, so
  /// crossfade/sleep/error fades must not start over it and
  /// error recovery must not restart playback.
  int? _pauseIntentGen;
  bool get _pauseIntentActive =>
      _pauseIntentGen != null && _pauseIntentGen == _transportGen;
  // 1.0.10 silent-playback fix: fades are generation-guarded so a
  // stale fade can never finish after a newer one and leave volume
  // at 0 while position keeps advancing (Maximoff: timer going,
  // player shows playing, no sound). _intentionalFade marks the
  // only windows where low volume is correct (crossfade tail /
  // sleep fade); the watchdog restores volume outside them.
  int _fadeGen = 0;
  bool _intentionalFade = false;
  _FadeOwner _fadeOwner = _FadeOwner.none;

  /// When the active fade should finish. A fade that ended long
  /// ago but left volume low (interruption auto-resume, track
  /// end delayed by buffering) is stale, and the watchdog may
  /// restore volume even though [_intentionalFade] is still set.
  DateTime? _fadeEndsAt;
  bool _sleepFading = false;

  /// Sleep timer expired while an interruption (call) had
  /// already paused playback: just_audio's pause() is a no-op
  /// then and does not clear its auto-resume flag, so playback
  /// restarted by itself when the call ended, after the sleep
  /// timer. Any explicit play route clears this; a playing
  /// transition that bypasses the controller while it is set
  /// is that auto-resume and is paused again.
  bool _sleepExpiredSuppressResume = false;

  /// Bumped on every queue replacement so a slow/stale
  /// playQueue/restore can never overwrite a newer one, and on
  /// every queue mutation so resume saving only rewrites the
  /// (potentially huge) queue id list when it actually changed.
  int _queueGen = 0;
  int queueVersion = 0;

  /// Queue generation that owns the in-flight queue load, if
  /// any. Generation-owned rather than a plain bool: a stale
  /// playQueue finishing after a newer restore must not clear
  /// the newer load's flag, and a newer queue that never sets
  /// the flag must not inherit a stuck `true` from the old one
  /// (which permanently disabled error recovery).
  int? _loadingQueueGen;
  bool get _loadingQueue => _loadingQueueGen == _queueGen;

  /// Completion of the in-flight queue load (playQueue or
  /// restoreQueue), by generation. Queue mutations and
  /// transport (next/previous/seek) captured under the loading
  /// generation wait for it instead of acting mid-load. During
  /// a playQueue load [queueSongs] already holds the new queue
  /// while the platform playlist and play order still describe
  /// the old one, so a playNext/remove/clear in that window
  /// inserted after a stale track, could remove the tapped
  /// track itself, or had its platform op overwritten by a
  /// corrupt-track retry reload, and next/previous computed
  /// their target from the old play order/position. During a
  /// restoreQueue load [queueSongs] still holds the old (or
  /// empty) queue until the pause/volume phase finishes, so a
  /// mutation in that window edited the old queue and was then
  /// silently overwritten by the restore, and a seek/next
  /// landed on the old queue and was lost the same way.
  /// Waiting preserves the intent against the settled queue
  /// (including a skip to the first playable track). A
  /// superseded load completes via interruption (or its
  /// generation check after the current await), so waiters
  /// then abort on the generation check instead of applying
  /// to the replacement queue. The load paths never await
  /// transport or the mutation chain, so waiting cannot
  /// deadlock against them.
  Future<void>? _queueLoadFuture;
  int? _queueLoadGen;

  Future<void> _awaitQueueLoad(int gen) async {
    final load = _queueLoadFuture;
    if (load != null && _queueLoadGen == gen) await load;
  }

  /// Play/pause intent for the in-flight queue load, by
  /// generation: playQueue loads intend to play, restoreQueue
  /// loads intend to land paused, and an explicit
  /// play/pause/toggle/stop/sleep-expiry during the load flips
  /// the intent for that generation. Without it, pausing
  /// during a playQueue load paused the old track and the new
  /// queue started anyway, and playing during a restore was
  /// lost when the restore landed paused. Seek/next during a
  /// load do not flip it — they act on the settled queue and
  /// inherit whichever intent stands.
  int? _loadIntentGen;
  bool _loadIntentPlay = false;
  bool get _loadInFlight => _loadingQueue || _restoring;

  /// Empty-queue bootstrap adoption: playNext/addToQueue on an
  /// empty queue bootstraps via playQueue, which bumps
  /// [_queueGen]. A second mutation tapped in the same breath
  /// captured the pre-bootstrap generation and used to abort
  /// as "superseded" when its turn in the mutation chain came
  /// — silently dropping the user's second song. The bootstrap
  /// is not a replacement superseding that tap; it is the
  /// first tap creating the queue the second tap meant to join.
  /// So the bootstrap records the generation step it took, and
  /// a queued mutation captured under the old generation is
  /// adopted into the bootstrap generation. Adoption is exact:
  /// if a real replacement lands after the bootstrap, the
  /// adopted generation no longer equals [_queueGen] and the
  /// mutation still drops, preserving tap-B-wins. Only the
  /// latest step is kept — the chain is FIFO, so any mutation
  /// still waiting on an older step was necessarily superseded
  /// by whatever emptied/replaced the queue since. Generations
  /// only increase, so a stale pair can never match again.
  int? _bootstrapFromGen;
  int? _bootstrapToGen;

  int _effectiveMutationGen(int gen) =>
      gen == _bootstrapFromGen && _bootstrapToGen != null
      ? _bootstrapToGen!
      : gen;

  /// Bootstrap an empty queue from a mutation. playQueue bumps
  /// [_queueGen] synchronously before its first await, so the
  /// adoption step can be recorded before the load settles.
  Future<void> _bootstrapQueue(Song song, int gen) {
    final loading = playQueue([song], 0);
    _bootstrapFromGen = gen;
    _bootstrapToGen = _queueGen;
    return loading;
  }

  /// Error-recovery state, reset on every queue change: a
  /// repeat-error key from the old queue must not make the
  /// same song at the same index in a new queue skip its
  /// reload-and-retry, and a skip budget spent on dead files
  /// in one queue must not pause the next queue on its first
  /// error. [_recoveringGen] is generation-owned like the
  /// load flag, so recovery for a replaced queue neither
  /// blocks nor is cleared by the new queue's recovery.
  int? _recoveringGen;
  bool _pendingRecoveryError = false;
  int _consecutiveErrorSkips = 0;
  String? _lastErrorKey;
  DateTime? _lastErrorAt;
  // Healthy-playback proof for resetting the error budget:
  // baseline (index, position) captured after an error/index
  // change; only >=5s of continuous advancing playback clears
  // it. ProcessingState.ready alone must NOT reset: a queue of
  // tracks that prepare then fail on decode would skip/reload
  // forever and the 5-skip cap would never engage (Pass 17).
  int? _healthyIndex;
  Duration? _healthyBaseline;
  void _resetErrorRecoveryState() {
    _consecutiveErrorSkips = 0;
    _lastErrorKey = null;
    _lastErrorAt = null;
    _healthyIndex = null;
    _healthyBaseline = null;
  }

  void _noteHealthyPlayback(Duration pos) {
    if (_consecutiveErrorSkips == 0 && _lastErrorKey == null) return;
    if (!player.playing || current == null) return;
    final idx = currentIndex;
    if (_healthyIndex != idx || _healthyBaseline == null) {
      _healthyIndex = idx;
      _healthyBaseline = pos;
      return;
    }
    if (pos - _healthyBaseline! >= const Duration(seconds: 5)) {
      _resetErrorRecoveryState();
    } else if (pos < _healthyBaseline!) {
      _healthyBaseline = pos;
    }
  }

  /// Seek that arrived while the player was still loading
  /// (just_audio silently drops seeks in that state), to be
  /// applied when loading finishes. Generation-checked at
  /// apply time: any newer transport or queue replacement
  /// supersedes it.
  ({
    Duration position,
    int? index,
    int transportGen,
    int queueGen,
    int queueVersion,
  })?
  _pendingSeek;
  DateTime? _indexChangedAt;
  bool _seekedSinceIndexChange = false;

  /// Restored index that stale platform index emissions must
  /// not overwrite (see EchoAudioHandler.indexGuard). Cleared
  /// once playback confirms the index, or on any explicit
  /// transport that legitimately changes it.
  int? _indexGuard;

  /// >0 while a queue mutation is in flight: index emissions
  /// during insert/remove describe shifting positions, not a
  /// track change, and must not overwrite [current].
  int _mutatingQueue = 0;
  Future<void> _mutate(Future<void> Function() op) async {
    _mutatingQueue++;
    try {
      await op();
    } finally {
      _mutatingQueue--;
    }
  }

  void _setIndexGuard(int? v) {
    _indexGuard = v;
    handler.indexGuard = v;
  }

  /// Play pressed with an empty queue (headset/widget after the
  /// process was killed): AppState restores the saved queue.
  Future<void> Function()? onEmptyPlay;

  /// System prepare with an empty queue: restore paused.
  Future<void> Function()? onPrepareEmpty;

  /// First successful play of the session (notification
  /// permission is requested then, not at launch).
  void Function()? onFirstPlay;
  bool _firstPlayDone = false;

  /// The one shuffle order for every queue this controller
  /// loads. setAudioSources otherwise creates a fresh
  /// DefaultShuffleOrder (random inserts) on every call.
  final OrbitalShuffleOrder shuffleOrder = OrbitalShuffleOrder();
  void Function()? onPlayCount;
  void Function()? onResumeSave;

  /// Queue generation that owns the in-flight restore, if
  /// any (generation-owned like [_loadingQueueGen]: an empty
  /// or superseding restore must not leave [_restoring] stuck
  /// on, suppressing play counts and resume saves forever).
  int? _restoringGen;
  bool get _restoring => _restoringGen == _queueGen;

  /// True while a paused restore sits in just_audio's pending
  /// load (preload:false, processingState idle). Seeks and
  /// queue mutations in that state reset/shift the pending
  /// initial index, so first play landed on track 0 or the
  /// following song; transport activates the load first.
  /// Generation-owned for the same reason as [_restoringGen].
  int? _pendingRestoreGen;

  /// In-flight pending-restore activation, shared by every
  /// caller: clearing the flag before the load finished let a
  /// second mutation/transport slip past and mutate the
  /// playlist mid-activation — the pending-index shift the
  /// activation exists to prevent.
  Future<void>? _pendingRestoreActivation;

  Future<void> _activatePendingRestore() {
    final active = _pendingRestoreActivation;
    if (active != null) return active;
    final gen = _pendingRestoreGen;
    if (gen == null || gen != _queueGen) return Future.value();
    _pendingRestoreGen = null;
    final future = () async {
      if (player.processingState == ProcessingState.idle &&
          queueSongs.isNotEmpty) {
        try {
          await player.load();
        } on PlayerInterruptedException {
          // A newer load/stop superseded the activation; that
          // action owns the player now.
        } catch (_) {}
      }
    }();
    _pendingRestoreActivation = future;
    return future.whenComplete(() {
      if (identical(_pendingRestoreActivation, future)) {
        _pendingRestoreActivation = null;
      }
    });
  }

  /// Explicit next index in play order, ignoring repeat-one
  /// (just_audio's nextIndex returns the current track under
  /// LoopMode.one, trapping explicit Next and error-skip).
  /// Wraps only under repeat-all.
  int? get _explicitNextIndex {
    if (queueSongs.length < 2) return null;
    final order = playOrderIndices;
    final pos = order.indexOf(currentIndex);
    if (pos < 0) return null;
    if (pos + 1 < order.length) return order[pos + 1];
    return loop == LoopMode.all ? order.first : null;
  }

  int? get _explicitPreviousIndex {
    if (queueSongs.length < 2) return null;
    final order = playOrderIndices;
    final pos = order.indexOf(currentIndex);
    if (pos < 0) return null;
    if (pos > 0) return order[pos - 1];
    return loop == LoopMode.all ? order.last : null;
  }

  DateTime _lastResumeSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// Resolved current queue index.
  ///
  /// Prefer the controller-tracked position when it still points
  /// at [current] (this also disambiguates duplicate songs in a
  /// queue). If that is unavailable, derive the position from
  /// [current] within [queueSongs] when the platform index
  /// disagrees, and only then fall back to the platform index.
  int get currentIndex {
    if (queueSongs.isEmpty) return 0;
    final song = current;
    if (song != null) {
      if (_trackedIndex >= 0 &&
          _trackedIndex < queueSongs.length &&
          queueSongs[_trackedIndex].id == song.id) {
        return _trackedIndex;
      }
      final platform = player.currentIndex;
      if (platform != null &&
          platform >= 0 &&
          platform < queueSongs.length &&
          queueSongs[platform].id == song.id) {
        return platform;
      }
      final derived = queueSongs.indexWhere((s) => s.id == song.id);
      if (derived >= 0) return derived;
    }
    return (player.currentIndex ?? _trackedIndex).clamp(
      0,
      queueSongs.length - 1,
    );
  }

  /// Resolve and remember [currentIndex] before a queue mutation,
  /// so insert/remove adjustments start from the true position.
  int _syncTrackedIndex() => _trackedIndex = currentIndex;
  int get positionMs => player.position.inMilliseconds;

  /// Position to persist for resume. Right after a track change
  /// the platform can still report the previous track's end
  /// position; saving that against the new index resumed the
  /// new song near its end. A seek since the change re-arms the
  /// real position.
  int get resumePositionMs {
    final changed = _indexChangedAt;
    if (!_restoring &&
        !_seekedSinceIndexChange &&
        changed != null &&
        DateTime.now().difference(changed) <
            const Duration(milliseconds: 1500) &&
        player.position > const Duration(seconds: 2)) {
      return 0;
    }
    final ms = player.position.inMilliseconds;
    return ms < 0 ? 0 : ms;
  }

  /// Queue indices in actual play order (shuffle-aware). Falls
  /// back to list order if the platform sequence is desynced.
  List<int> get playOrderIndices {
    final eff = player.effectiveIndices;
    if (eff.length == queueSongs.length &&
        eff.toSet().length == eff.length &&
        eff.every((i) => i >= 0 && i < queueSongs.length)) {
      return List.of(eff);
    }
    return List.generate(queueSongs.length, (i) => i);
  }

  /// Indices that will play after the current track, in order.
  /// Wraps under repeat-all; never includes the current track.
  List<int> get upNextIndices {
    if (queueSongs.isEmpty) return const [];
    final order = playOrderIndices;
    final pos = order.indexOf(currentIndex);
    if (pos < 0) return const [];
    final after = order.sublist(pos + 1);
    if (loop == LoopMode.all && queueSongs.length > 1) {
      return [...after, ...order.sublist(0, pos)];
    }
    return after;
  }

  final Set<String> favorites = {};
  final Map<String, int> playCounts = {};

  /// Recently played song ids, newest first (ReChord Replay /
  /// mochy stats inspired), persisted by AppState.
  final List<String> history = [];
  void Function()? onHistory;

  // Sound (picked from Poweramp/Neutron/UAPP/HiBy/ReChord/mochy):
  bool eqEnabled = false;
  String eqPreset = 'Flat';
  List<double> eqGains = []; // per device band, dB
  double loudnessDb = 0;
  ReplayGainMode replayGainMode = ReplayGainMode.off;
  double replayGainPreampDb = 0;
  bool fadeOnToggle = false;

  /// Base volume after ReplayGain; every fade/restore targets
  /// this instead of a hardcoded 1.0 so normalization survives
  /// crossfade, sleep fade and the silent-playback watchdog.
  double baseVolume = 1.0;

  Stream<Duration> get position => player.positionStream;
  Stream<bool> get playing => player.playingStream;

  /// Start playback without awaiting it: just_audio's play()
  /// future completes only when playback pauses, completes or
  /// stops (the platform holds the result), so awaiting it
  /// froze everything after it for the whole track — the
  /// fade-on-toggle fade-in never ran (volume sat at 0 until
  /// the watchdog rescued it ~1.75s later), playQueue never
  /// returned, and error recovery's guard stayed set so a
  /// second corrupt track's error was dropped instead of
  /// skipping on.
  void _startPlayback() {
    unawaited(player.play().then((_) {}, onError: (_) {}));
  }

  void _noteFirstPlay() {
    if (_firstPlayDone) return;
    _firstPlayDone = true;
    onFirstPlay?.call();
  }

  Future<void> playQueue(List<Song> songs, int index) async {
    if (songs.isEmpty) return;
    _sleepExpiredSuppressResume = false;
    // Generation guard: tapping song A then B quickly used to
    // let A's slow load finish after B and overwrite B's queue
    // state/current track while B was playing.
    final gen = ++_queueGen;
    _bumpTransport();
    _resetErrorRecoveryState();
    _pendingSeek = null;
    _setIndexGuard(null);
    index = index.clamp(0, songs.length - 1);
    final sources = songs.map(sourceFor).toList();
    queueSongs = List.of(songs);
    queueVersion++;
    handler.queue.add(songs.map(mediaItemFor).toList());
    handler.mediaItem.add(mediaItemFor(songs[index]));
    // The tapped song is current from the tap, not from when
    // the load lands: until _onIndex below, transport and
    // queue edits read [current]/[currentIndex], and a stale
    // previous track there misdirected them at the old queue's
    // position in the new one. _onIndex(attempt, force) still
    // runs after the load for seed/history/play-count, and
    // moves current if a corrupt tapped track is skipped.
    _trackedIndex = index;
    current = songs[index];
    _indexChangedAt = DateTime.now();
    _seekedSinceIndexChange = false;
    _cancelSleepIfFading();
    // Owned from the start, not just the load loop: error
    // recovery must not race the volume restore either, and
    // the finally clears only this generation's flag.
    _loadingQueueGen = gen;
    _loadIntentGen = gen;
    _loadIntentPlay = true;
    final loadDone = Completer<void>();
    _queueLoadFuture = loadDone.future;
    _queueLoadGen = gen;
    try {
      await _restoreVolume();
      if (gen != _queueGen) return;
      // A corrupt/deleted first track must not throw into the UI
      // tap handler and leave the old song shown over a dead
      // player: skip forward to the first playable track.
      var attempt = index;
      var loaded = false;
      for (var tries = 0; tries < math.min(5, songs.length); tries++) {
        try {
          await player.setAudioSources(
            sources,
            initialIndex: attempt,
            shuffleOrder: shuffleOrder,
          );
          loaded = true;
          break;
        } on PlayerInterruptedException {
          // Not a corrupt track: another load/stop interrupted
          // this one. Skipping forward and starting playback
          // here would override that action (e.g. a stop press
          // during the load restarted the queue a track later).
          break;
        } catch (_) {
          if (gen != _queueGen) return;
          attempt = (attempt + 1) % songs.length;
          if (attempt == index) break;
        }
      }
      if (gen != _queueGen) return;
      if (!loaded) {
        // Nothing playable (or the load was interrupted): show
        // the tapped song, paused, instead of a stale previous
        // track. No exception escapes.
        _trackedIndex = index;
        current = songs[index];
        notifyListeners();
        onResumeSave?.call();
        return;
      }
      if (shuffle) {
        shuffleOrder.preferInitialIndex(attempt);
        try {
          await player.shuffle();
        } catch (_) {}
      }
      if (gen != _queueGen) return;
      await _onIndex(attempt, force: true);
      await _restoreVolume();
      // A newer queue/restore may have landed during the
      // volume restore; starting playback now would un-pause
      // a queue that was restored paused.
      if (gen != _queueGen) return;
      if (_loadIntentGen == gen && !_loadIntentPlay) {
        // Paused/stopped during the load: land paused on the
        // tapped track instead of starting anyway.
        notifyListeners();
        onResumeSave?.call();
        return;
      }
      _noteFirstPlay();
      _startPlayback();
    } finally {
      if (_loadingQueueGen == gen) _loadingQueueGen = null;
      if (_queueLoadGen == gen) {
        _queueLoadGen = null;
        _queueLoadFuture = null;
      }
      if (!loadDone.isCompleted) loadDone.complete();
    }
  }

  /// Restore a saved queue paused at [position] (resume on launch).
  Future<void> restoreQueue(
    List<Song> songs,
    int index,
    Duration position,
  ) async {
    final gen = ++_queueGen;
    _bumpTransport();
    _resetErrorRecoveryState();
    _pendingSeek = null;
    // Owned from the start: the pause/volume awaits below are
    // part of the restore, and a superseding queue must not
    // inherit (or be cleared by) this restore's flag. The load
    // future is published the same way playQueue publishes
    // its own, so mutations/transport arriving during the
    // pause/volume phase (when [queueSongs] is still the old
    // queue) wait for the restored queue instead of editing
    // or seeking the old one and being overwritten.
    _restoringGen = gen;
    _loadIntentGen = gen;
    _loadIntentPlay = false;
    final loadDone = Completer<void>();
    _queueLoadFuture = loadDone.future;
    _queueLoadGen = gen;
    try {
      if (songs.isEmpty) {
        // Clearing the queue must also stop the player: the
        // old sources kept playing orphaned behind an empty
        // queue/notification, and the loading/restoring/
        // pending flags of a superseded load stayed stuck on.
        // Synchronous clears first, and stop is initiated
        // before any await, so a newer queue started after
        // this call can never be stopped by it.
        queueSongs = [];
        current = null;
        _trackedIndex = 0;
        queueVersion++;
        _setIndexGuard(null);
        handler.queue.add([]);
        handler.mediaItem.add(null);
        _cancelSleepIfFading();
        final stopped = player.stop().then((_) {}, onError: (_) {});
        notifyListeners();
        await stopped;
        if (gen != _queueGen) return;
        await _restoreVolume();
        return;
      }
      index = index.clamp(0, songs.length - 1);
      if (position.isNegative) position = Duration.zero;
      // Restored paused means paused: just_audio treats
      // preload:false as preload:true while playing, so
      // restoring a saved queue over a playing one used to
      // start playing it at the saved position (through
      // whatever fade volume was live). Pause first, reset
      // the fade, and cancel a sleep fade like every other
      // explicit transport.
      _cancelSleepIfFading();
      if (player.playing) {
        try {
          await player.pause();
        } catch (_) {}
        if (gen != _queueGen) return;
      }
      await _restoreVolume();
      if (gen != _queueGen) return;
      queueSongs = List.of(songs);
      queueVersion++;
      // Guard before loading: stale index emissions can arrive
      // while _onIndex below is still awaiting artwork.
      _setIndexGuard(index);
      try {
        handler.queue.add(songs.map(mediaItemFor).toList());
        handler.mediaItem.add(mediaItemFor(songs[index]));
        await player.setAudioSources(
          songs.map(sourceFor).toList(),
          initialIndex: index,
          initialPosition: position,
          shuffleOrder: shuffleOrder,
          // Restored paused: don't spin up the decoder at launch.
          preload: false,
        );
        if (gen != _queueGen) return;
        // A restored shuffle queue otherwise plays in list order:
        // the fresh shuffle order is the identity until shuffled.
        // Head it with the restored index, not the stale platform
        // currentIndex (0 after a paused preload:false restore),
        // which buried the restored track mid-order with earlier
        // tracks never playing.
        if (shuffle) {
          shuffleOrder.preferInitialIndex(index);
          await player.shuffle();
        }
        if (gen != _queueGen) return;
        _pendingRestoreGen = gen;
        await _onIndex(index, countPlay: false, force: true);
        if (gen == _queueGen && _loadIntentGen == gen && _loadIntentPlay) {
          // Play pressed during the restore: honour it on the
          // restored track instead of landing paused.
          _noteFirstPlay();
          _startPlayback();
        }
      } catch (_) {
        // A stale saved queue must never block launch. An
        // interrupted load (newer queue/stop) is not a stale
        // queue, but showing the restored song paused is the
        // same safe landing when this generation still owns
        // the queue.
        if (gen == _queueGen) {
          _setIndexGuard(null);
          _trackedIndex = index;
          current = songs[index];
          notifyListeners();
        }
      }
    } finally {
      if (_restoringGen == gen) _restoringGen = null;
      // Generation-owned like playQueue: a superseded restore
      // must not clear the replacement load's future, but its
      // own waiters still wake and abort on the gen check.
      if (_queueLoadGen == gen) {
        _queueLoadGen = null;
        _queueLoadFuture = null;
      }
      if (!loadDone.isCompleted) loadDone.complete();
    }
  }

  String? _pendingPlayId;
  bool _pendingPlayCounted = true;

  /// A play counts after min(30s, half the track) actually
  /// played — skipping through a queue must not inflate
  /// most-played, smart rules and stats.
  static Duration playCountThreshold(Duration duration) {
    final half = duration ~/ 2;
    return half < const Duration(seconds: 30)
        ? half
        : const Duration(seconds: 30);
  }

  Future<void> _onIndex(
    int? i, {
    bool countPlay = true,
    bool force = false,
    bool fromStream = false,
  }) async {
    if (i == null || i < 0 || i >= queueSongs.length) return;
    // Stale platform index after a paused restore must not
    // clobber the restored current track.
    if (fromStream && _indexGuard != null && i != _indexGuard) return;
    if (fromStream && _mutatingQueue > 0) return;
    // currentIndexStream re-emits the same index on every
    // playback event; without this guard pause/seek recount
    // plays, rewrite history and re-decode artwork.
    if (!force && i == _trackedIndex && current?.id == queueSongs[i].id) {
      return;
    }
    _trackedIndex = i;
    current = queueSongs[i];
    _indexChangedAt = DateTime.now();
    _seekedSinceIndexChange = false;
    if (countPlay && !_restoring) {
      _pendingPlayId = current!.id;
      _pendingPlayCounted = false;
      history.remove(current!.id);
      history.insert(0, current!.id);
      if (history.length > 100) history.removeRange(100, history.length);
      onHistory?.call();
    }
    _applyReplayGain(current!);
    // Not while restoring: the platform position is not the
    // saved position yet, and saving it would erase the very
    // resume point being restored if the app is killed again
    // before the user presses play.
    if (!_restoring) onResumeSave?.call();
    if (_crossfading) {
      _crossfading = false;
      if (_pauseIntentActive) {
        // Track ended during the pause fade: fading back in
        // would steal the fade and abandon the user's pause.
        // The pause lands momentarily and restores volume.
      } else if (player.playing && _sleepFading) {
        // The sleep fade started during the crossfade tail and
        // superseded it; fading back in here would swell to
        // full volume seconds before the timer pauses. Re-arm
        // the sleep fade on the new track instead.
        final remaining =
            sleepEndsAt?.difference(DateTime.now()) ??
            const Duration(seconds: 1);
        _fadeVolume(
          0,
          over: Duration(
            milliseconds: remaining.inMilliseconds.clamp(200, 10000),
          ),
          owner: _FadeOwner.sleep,
        );
      } else if (player.playing) {
        _fadeVolume(
          baseVolume,
          over: Duration(
            milliseconds: (crossfadeSecs * 500).round().clamp(200, 6000),
          ),
          owner: _FadeOwner.crossfadeIn,
          targetIsBase: true,
        );
      } else {
        // Seeked/skipped while paused after a fade-out: volume
        // must be back before the next play, not faded in
        // silently underneath a paused player.
        _restoreVolume();
      }
    }
    notifyListeners();
    // Per-song theme: artwork colour morphs the whole app.
    // Not awaited: playQueue/restore await _onIndex, and a
    // slow thumbnail load/decode must not delay the first
    // audible sample (the seed tween animates the change
    // whenever it lands).
    unawaited(_updateSeed(current!));
  }

  Future<void> _updateSeed(Song song) async {
    final art = await fetchArtwork(song, priority: true);
    Color? c;
    if (art != null) c = await dominantColor(art);
    if (current?.id != song.id) return; // stale: track moved on
    seed = c ?? fallbackColor(song.albumKey);
    song.seedColor = seed.toARGB32();
    notifyListeners();
  }

  Future<void> _restoreVolume() async {
    _fadeGen++; // cancel any in-flight fade
    _intentionalFade = false;
    _fadeOwner = _FadeOwner.none;
    _fadeEndsAt = null;
    _crossfading = false;
    if ((player.volume - baseVolume).abs() > 0.01) {
      try {
        await player.setVolume(baseVolume);
      } catch (_) {}
    }
  }

  /// Restore volume after a non-user event (decoder error,
  /// watchdog clamp). During the sleep fade that would swell
  /// to full volume seconds before the timer pauses, so the
  /// sleep fade is re-armed for the remaining time instead.
  Future<void> _restoreOrRearmSleep() async {
    if (_sleepFading && player.playing) {
      _crossfading = false;
      final remaining =
          sleepEndsAt?.difference(DateTime.now()) ?? const Duration(seconds: 1);
      unawaited(
        _fadeVolume(
          0,
          over: Duration(
            milliseconds: remaining.inMilliseconds.clamp(200, 10000),
          ),
          owner: _FadeOwner.sleep,
        ),
      );
      return;
    }
    await _restoreVolume();
  }

  Future<void> _applyReplayGain(Song song) async {
    final mode = replayGainMode;
    if (mode == ReplayGainMode.off) {
      baseVolume = 1.0;
      if (!_intentionalFade) {
        try {
          await player.setVolume(baseVolume);
        } catch (_) {}
      }
      return;
    }
    final rg = await replayGainFor(song.id, song.path);
    // Track moved on, or the user switched ReplayGain off/mode
    // while the tag read was in flight: a stale factor must
    // never land on top of the newer setting.
    if (current?.id != song.id || replayGainMode != mode) return;
    baseVolume = rg.volumeFactor(mode, replayGainPreampDb);
    // During a fade the fade itself tracks baseVolume (see
    // _fadeVolume targetIsBase); setting volume here would jump
    // to full and then be overridden by the fade's stale steps.
    if (!_intentionalFade) {
      try {
        await player.setVolume(baseVolume);
      } catch (_) {}
    }
  }

  /// True when low volume is no longer explained by a live
  /// fade: either no fade is intentional, or the fade should
  /// have finished a grace period ago. This is what lets the
  /// watchdog catch silent playback after an interruption
  /// auto-resume or a delayed track end, where the fade flag
  /// alone stayed set forever.
  bool get _fadeStale {
    if (!_intentionalFade) return true;
    // Intentional flag with no owner is leftover state, not a
    // live fade; treating it as live disabled the watchdog
    // for the rest of the session.
    if (_fadeOwner == _FadeOwner.none) return true;
    final ends = _fadeEndsAt;
    if (ends == null) return false;
    return DateTime.now().isAfter(ends.add(const Duration(milliseconds: 750)));
  }

  void _watchdogVolume() {
    if (!_fadeStale) return;
    // Low volume while playing is the silent stall. Volume
    // above base is just_audio's duck-end handler doubling
    // the player volume unconditionally (its duck-begin only
    // ducks game usage; Orbital is music usage, so a
    // navigation prompt ending doubled a ReplayGain-reduced
    // volume back to full until the next track). Nothing in
    // the app ever sets player volume above base on purpose.
    // Low volume during the sleep fade is the timer working,
    // even if the fade looks stale (track end delayed): the
    // timer is about to pause, and restoring here would swell
    // to full volume seconds before it does. Above-base
    // clamping still applies, by re-arming the sleep fade
    // rather than cancelling it.
    final low = player.playing && player.volume < baseVolume * 0.2;
    final high = player.volume > baseVolume + 0.02;
    if (!low && !high) return;
    // A pause fade that failed/stalled is about to land and
    // restore volume itself; restoring here first would swell
    // to full volume for the last moment of the track.
    if (_pauseIntentActive && _fadeOwner == _FadeOwner.toggleOut) return;
    if (_sleepFading) {
      if (high) unawaited(_restoreOrRearmSleep());
      return;
    }
    _restoreVolume();
  }

  /// Media-time window before track end where the crossfade
  /// fade-out runs. Capped at half the track (a 5s interlude
  /// with 12s crossfade must not fade from its first second)
  /// and scaled by speed, so the wall-clock fade is always
  /// [crossfadeSecs] long: at 2x the old code faded over the
  /// full remaining media time and the next track started at
  /// half volume; at 0.5x it finished early into silence.
  static Duration crossfadeWindow({
    required Duration duration,
    required double crossfadeSecs,
    required double speed,
  }) {
    if (crossfadeSecs <= 0 || duration <= Duration.zero) {
      return Duration.zero;
    }
    final halfSecs = duration.inMilliseconds / 2000;
    final eff = crossfadeSecs < halfSecs ? crossfadeSecs : halfSecs;
    final rate = speed.isFinite ? speed.clamp(0.25, 4.0) : 1.0;
    return Duration(milliseconds: (eff * 1000 * rate).round());
  }

  /// Reload the queue at [idx]/[pos] for error recovery,
  /// preserving the shuffle order. A plain seek cannot do
  /// this: after a decoder error the platform is idle, and
  /// just_audio seeks on the idle platform are no-ops that
  /// reactivate at the *old* index — the skip never landed.
  /// Returns false if the queue moved on during the reload
  /// (caller must touch nothing further). Interrupted loads
  /// propagate as [PlayerInterruptedException].
  Future<bool> _reloadForRecovery(
    int idx,
    Duration pos,
    bool Function() stillCurrent,
  ) async {
    final order = player.effectiveIndices;
    await player.setAudioSources(
      queueSongs.map(sourceFor).toList(),
      initialIndex: idx,
      initialPosition: pos,
      shuffleOrder: shuffleOrder,
    );
    if (!stillCurrent()) return false;
    shuffleOrder.restoreOrder(order);
    // Rebroadcast the restored order to sequence state and
    // the platform without reshuffling it.
    shuffleOrder.preserveOnNextShuffle();
    await player.shuffle();
    return stillCurrent();
  }

  void listenIndex() {
    player.currentIndexStream.listen((i) => _onIndex(i, fromStream: true));
    // Silent-playback watchdog on every signal that can reveal
    // it: volume changes, play starting (volume may already be
    // 0, so no volume event fires), and position ticks while
    // playing (interruption auto-resume bypasses every
    // transport method).
    player.volumeStream.listen((_) => _watchdogVolume());
    player.playingStream.listen((playing) {
      if (playing) {
        if (_sleepExpiredSuppressResume) {
          _sleepExpiredSuppressResume = false;
          unawaited(player.pause().then((_) {}, onError: (_) {}));
          return;
        }
        if (_indexGuard != null && player.currentIndex == _indexGuard) {
          _setIndexGuard(null);
        }
        _watchdogVolume();
      } else {
        // Pause by any route (headset unplug, call, system)
        // persists the exact resume point.
        onResumeSave?.call();
      }
    });
    player.positionDiscontinuityStream.listen((d) {
      if (d.reason == PositionDiscontinuityReason.seek) {
        _seekedSinceIndexChange = true;
        _healthyBaseline = null;
      }
    });
    // Decoder/IO error mid-track. First error on a track:
    // reload it at the current position (transient decoder
    // faults recover in place, shuffle order preserved). A
    // repeat error on the same track means the file itself is
    // bad: skip to the next playable track instead of
    // reload-looping the corrupt file and then sitting silent
    // with the timer frozen. Consecutive skips are capped so a
    // queue of dead files pauses instead of spinning.
    player.processingStateStream.listen((state) {
      // No error-budget reset on ready: see _noteHealthyPlayback.
      // Apply a seek that arrived during loading once the
      // player can accept it (just_audio drops seeks while
      // loading). Any newer transport/queue supersedes it.
      final pending = _pendingSeek;
      if ((state == ProcessingState.ready ||
              state == ProcessingState.buffering) &&
          pending != null) {
        _pendingSeek = null;
        if (pending.queueGen == _queueGen &&
            pending.queueVersion == queueVersion &&
            pending.transportGen == _transportGen &&
            queueSongs.isNotEmpty) {
          _seekedSinceIndexChange = true;
          unawaited(
            player
                .seek(pending.position, index: pending.index)
                .then((_) {}, onError: (_) {}),
          );
        }
      }
    });
    Future<void> handleDecoderError() async {
      // playQueue/restore handle their own load errors;
      // recovering here too would race them. Recovery is
      // generation-owned: an error in a newer queue is not
      // blocked by recovery still unwinding for the old one.
      final queueGen = _queueGen;
      final queueVer = queueVersion;
      final transportGen = _transportGen;
      if (_recoveringGen == queueGen) {
        // Error on the track recovery just reloaded, arriving
        // before recovery unwound: dropping it left the player
        // idle/silent. Queue it; finally re-enters recovery.
        _pendingRecoveryError = true;
        return;
      }
      if (_loadingQueue || _restoring || queueSongs.isEmpty) {
        return;
      }
      _recoveringGen = queueGen;
      // Still the same queue (no replacement, no mutation
      // shifting indices) as when the error arrived?
      bool sameQueue() => queueGen == _queueGen && queueVer == queueVersion;
      // Restart only if playback was wanted at error time and
      // no newer transport took control since — unless that
      // transport was itself a play (playing flag set), or a
      // pause fade is in flight, which always wins.
      bool mayRestart(bool wasPlaying) =>
          wasPlaying &&
          !_pauseIntentActive &&
          (transportGen == _transportGen || player.playing);
      try {
        final idx = currentIndex;
        final key = '${queueSongs[idx].id}@$idx';
        final now = DateTime.now();
        final repeat =
            key == _lastErrorKey &&
            _lastErrorAt != null &&
            now.difference(_lastErrorAt!) < const Duration(seconds: 60);
        _lastErrorKey = key;
        _lastErrorAt = now;
        _healthyIndex = null;
        _healthyBaseline = null;
        final wasPlaying = player.playing;
        if (!repeat) {
          _setIndexGuard(idx);
          try {
            // Queue replaced/mutated during the reload: the
            // newer queue owns the player, its shuffle order
            // and its volume. Touch nothing.
            if (!await _reloadForRecovery(idx, player.position, sameQueue)) {
              return;
            }
            if (!_pauseIntentActive) await _restoreOrRearmSleep();
            if (sameQueue() && mayRestart(wasPlaying)) _startPlayback();
            return;
          } on PlayerInterruptedException {
            // A newer load/stop interrupted the reload; that
            // action owns playback. Skipping forward here
            // would override it.
            return;
          } catch (_) {
            // Reload failed too: fall through to skipping,
            // unless the queue moved on meanwhile.
            if (!sameQueue()) return;
          }
        }
        // A pause fade in flight owns the landing: do not
        // skip tracks or restore volume over it. The pause
        // completes and restores volume itself.
        if (_pauseIntentActive) return;
        // User navigated (next/seek/new queue) during recovery:
        // their target wins, do not seek/pause over it.
        if (!sameQueue() || transportGen != _transportGen) return;
        final nextIdx = _explicitNextIndex;
        if (_consecutiveErrorSkips >= 5 || nextIdx == null || nextIdx == idx) {
          await player.pause();
          if (!sameQueue() || transportGen != _transportGen) return;
          await _restoreVolume();
          notifyListeners();
          return;
        }
        _consecutiveErrorSkips++;
        _setIndexGuard(nextIdx);
        await _restoreOrRearmSleep();
        if (!sameQueue() || transportGen != _transportGen) return;
        // Reload at the next track, not a seek: the platform
        // is idle after the error and an idle seek reactivates
        // at the old (broken) index instead of skipping.
        try {
          if (!await _reloadForRecovery(nextIdx, Duration.zero, sameQueue)) {
            return;
          }
        } on PlayerInterruptedException {
          return;
        } catch (_) {
          // Next track will not load either: pause rather than
          // spin through the queue from inside recovery. The
          // next error event (if any) re-enters with the skip
          // budget already spent.
          if (sameQueue() && transportGen == _transportGen) {
            try {
              await player.pause();
            } catch (_) {}
            await _restoreVolume();
            notifyListeners();
          }
          return;
        }
        if (!sameQueue() || transportGen != _transportGen) return;
        await _onIndex(nextIdx);
        if (sameQueue() && mayRestart(wasPlaying)) _startPlayback();
      } catch (_) {
        // Last-resort pause only if nothing newer took over.
        if (sameQueue() && transportGen == _transportGen) {
          try {
            await player.pause();
          } catch (_) {}
          if (sameQueue() && transportGen == _transportGen) {
            await _restoreVolume();
          }
        }
      } finally {
        if (_recoveringGen == queueGen) _recoveringGen = null;
        if (_pendingRecoveryError) {
          _pendingRecoveryError = false;
          // Re-enter through the same listener path next tick
          // if this queue is still the live one.
          if (queueGen == _queueGen && queueSongs.isNotEmpty) {
            scheduleMicrotask(() {
              // Synthetic re-dispatch is not possible on the
              // platform stream; run recovery for the current
              // track directly via a fresh error handling pass.
              unawaited(handleDecoderError());
            });
          }
        }
      }
    }

    player.errorStream.listen((_) => unawaited(handleDecoderError()));
    // Crossfade: fade out over the last seconds, back in on next track.
    // just_audio's queue itself is gapless.
    player.positionStream.listen((pos) {
      _noteHealthyPlayback(pos);
      // Playback has confirmed the restored index: stale-index
      // protection is no longer needed.
      if (_indexGuard != null &&
          player.playing &&
          player.currentIndex == _indexGuard) {
        _setIndexGuard(null);
      }
      _watchdogVolume();
      // Persist resume position at most every 5 seconds.
      final now = DateTime.now();
      if (current != null && now.difference(_lastResumeSave).inSeconds >= 5) {
        _lastResumeSave = now;
        onResumeSave?.call();
      }
      final c = current;
      if (c != null && player.playing && _pendingPlayId == c.id) {
        if (!_pendingPlayCounted && pos >= playCountThreshold(c.duration)) {
          _pendingPlayCounted = true;
          playCounts[c.id] = (playCounts[c.id] ?? 0) + 1;
          onPlayCount?.call();
        } else if (_pendingPlayCounted &&
            loop == LoopMode.one &&
            pos < const Duration(seconds: 2)) {
          _pendingPlayCounted = false; // loop replay counts again
        }
      }
      if (c == null) return;
      final duration = player.duration ?? c.duration;
      final window = crossfadeWindow(
        duration: duration,
        crossfadeSecs: crossfadeSecs,
        speed: speed,
      );
      final remain = duration - pos;
      // Seeked back out of the crossfade tail (or crossfade
      // turned off mid-fade): volume must come back, not stay
      // silent. Only our own fade is cancelled here — a sleep
      // fade running at the same time is left alone.
      if (_crossfading &&
          _fadeOwner == _FadeOwner.crossfadeOut &&
          (window == Duration.zero || remain > window)) {
        _restoreVolume();
        return;
      }
      if (window == Duration.zero || !player.playing) return;
      if (loop == LoopMode.one) return;
      // A next track must actually exist in play order: this
      // covers shuffle (list position says nothing), repeat-all
      // wrap (last track crossfades into the first), and the
      // single-track repeat-all self-loop, whose index never
      // changes so no fade-in would ever run.
      final nextIdx = player.nextIndex;
      if (nextIdx == null || nextIdx == currentIndex) return;
      // A running sleep fade owns the volume; starting a
      // crossfade over it would fade back in on the next
      // track. If the timer is cancelled, the next position
      // tick re-arms the crossfade from the remaining tail.
      // A pause fade in flight owns it too: stealing the fade
      // used to abandon the user's pause entirely.
      if (!_crossfading &&
          !_sleepFading &&
          !_pauseIntentActive &&
          remain > Duration.zero &&
          remain <= window) {
        _crossfading = true;
        final rate = speed.isFinite ? speed.clamp(0.25, 4.0) : 1.0;
        _fadeVolume(
          0,
          over: Duration(milliseconds: (remain.inMilliseconds / rate).round()),
          owner: _FadeOwner.crossfadeOut,
        );
      }
    });
  }

  Future<void> _fadeVolume(
    double to, {
    required Duration over,
    _FadeOwner owner = _FadeOwner.toggle,
    bool targetIsBase = false,
  }) async {
    final gen = ++_fadeGen;
    _intentionalFade = true; // any active fade is intentional
    _fadeOwner = owner;
    _fadeEndsAt = DateTime.now().add(over);
    final from = player.volume;
    // A fade that lands at (or was heading to) full volume
    // must not leave the intentional flag set on any exit —
    // completion, platform error, or zero-length — or the
    // watchdog stays disabled until the stale grace expires.
    // A completed fade to silence keeps the flag: low volume
    // is correct until the track change / pause / expiry that
    // owns the restore. A superseded fade touches nothing:
    // the newer fade owns the state.
    void settle({required bool failed}) {
      if (gen != _fadeGen) return;
      if (targetIsBase || to >= baseVolume * 0.99) {
        _intentionalFade = false;
        _fadeOwner = _FadeOwner.none;
        _fadeEndsAt = null;
      } else if (failed) {
        // Fade to silence died mid-way: volume is somewhere
        // between, and no completion event is coming. Keep
        // the owner (sleep/crossfade/pause logic keys off it)
        // but mark the fade already ended so the watchdog's
        // stale check can rescue silent playback promptly
        // instead of trusting a deadline that will not land.
        _fadeEndsAt = DateTime.now().subtract(
          const Duration(milliseconds: 751),
        );
      }
    }

    if (over <= Duration.zero) {
      var failed = false;
      try {
        await player.setVolume(targetIsBase ? baseVolume : to);
      } catch (_) {
        failed = true;
      }
      settle(failed: failed);
      return;
    }
    // ~50ms steps against a deadline: 16 fixed steps made a
    // 12s crossfade jump ~6% every 750ms, and per-step
    // platform latency stretched every fade past its end
    // (a crossfade tail could still be audible-volume at the
    // track change, a sleep fade unfinished at expiry).
    final started = DateTime.now();
    var failed = false;
    try {
      while (true) {
        if (gen != _fadeGen) return; // superseded / restored
        final elapsed = DateTime.now().difference(started);
        final frac = (elapsed.inMicroseconds / over.inMicroseconds).clamp(
          0.0,
          1.0,
        );
        // ReplayGain can move baseVolume mid-fade; a fade to base
        // must land on the new base, not the stale captured one.
        final dest = targetIsBase ? baseVolume : to;
        try {
          await player.setVolume(from + (dest - from) * frac);
        } catch (_) {
          failed = true; // platform hiccup: watchdog owns recovery
          return;
        }
        if (frac >= 1.0) break;
        final nextStep = started.add(
          Duration(
            microseconds: math.min(
              over.inMicroseconds,
              elapsed.inMicroseconds + 50000,
            ),
          ),
        );
        final wait = nextStep.difference(DateTime.now());
        if (wait > Duration.zero) await Future<void>.delayed(wait);
      }
    } finally {
      settle(failed: failed);
    }
  }

  /// (delay before fade, fade length) for a sleep timer. A
  /// timer shorter than the fade used to start fading at expiry
  /// and then cut to full volume mid-fade.
  static (Duration, Duration) sleepFadeSchedule(Duration d) {
    final fade = d < const Duration(seconds: 10)
        ? d
        : const Duration(seconds: 10);
    return (d - fade, fade);
  }

  /// Sleep timer with a gentle fade-out in the last 10 seconds.
  void setSleepTimer(Duration? d) {
    // Every replace/cancel is a new generation: callbacks of
    // the old timer (including an expiry already awaiting its
    // pause) must not clear or steal the new timer's state.
    final gen = ++_sleepGen;
    _sleepTimer?.cancel();
    _sleepFadeTimer?.cancel();
    _sleepFading = false;
    // Cancel OR replace mid-fade un-mutes (replace used to
    // leave the sleep fade running to silence, then swell).
    // Before the fade, must not cancel an unrelated crossfade.
    if (_fadeOwner == _FadeOwner.sleep) _restoreVolume();
    if (d == null) {
      sleepEndsAt = null;
      sleepMinutes = null;
      notifyListeners();
      return;
    }
    sleepEndsAt = DateTime.now().add(d);
    sleepMinutes = d.inMinutes;
    final (delay, fade) = sleepFadeSchedule(d);
    _sleepFadeTimer = Timer(delay, () {
      if (gen != _sleepGen) return;
      _sleepFading = true;
      // A pause fade in flight owns the volume; starting the
      // sleep fade over it used to abandon the user's pause.
      // Expiry still pauses (already pausing) and restores.
      if (!_pauseIntentActive) {
        _fadeVolume(0, over: fade, owner: _FadeOwner.sleep);
      }
      notifyListeners();
    });
    _sleepTimer = Timer(d, () async {
      if (gen != _sleepGen) return;
      _sleepFading = false;
      _sleepExpiredSuppressResume = true;
      sleepEndsAt = null;
      sleepMinutes = null;
      // Expiry is a transport intent: pending seeks and error
      // recovery from before it must not land after the pause.
      _bumpTransport();
      if (_loadInFlight) {
        _loadIntentGen = _queueGen;
        _loadIntentPlay = false;
      }
      try {
        await player.pause();
      } catch (_) {}
      // A new timer set during the pause await owns the fade
      // state and volume now; clearing either here would
      // cancel its fade or swell volume mid-fade.
      if (gen != _sleepGen) return;
      // Clear the fade state too: leaving _intentionalFade set
      // disabled the silent-playback watchdog for the rest of
      // the session.
      _fadeGen++;
      _intentionalFade = false;
      _fadeOwner = _FadeOwner.none;
      _fadeEndsAt = null;
      _crossfading = false;
      try {
        await player.setVolume(baseVolume);
      } catch (_) {}
      if (gen != _sleepGen) return;
      onResumeSave?.call();
      notifyListeners();
    });
    notifyListeners();
  }

  /// Explicit transport during the sleep fade means the user
  /// took control back: cancel the timer rather than letting
  /// it pause again seconds after they resumed/skipped.
  void _cancelSleepIfFading() {
    if (_sleepFading) setSleepTimer(null);
  }

  /// Play through every route (in-app, notification, headset,
  /// widget): volume always restored first, a completed track
  /// restarts, an empty queue asks AppState to restore.
  Future<void> play() async {
    _sleepExpiredSuppressResume = false;
    final cancellingPause = _pauseIntentActive;
    final transportGen = _bumpTransport();
    if (_loadInFlight) {
      // Record intent for the loading generation and let the
      // load land playing; starting the old track now would
      // blip, and the restore would pause over the press.
      _loadIntentGen = _queueGen;
      _loadIntentPlay = true;
      _cancelSleepIfFading();
      // A fade (sleep/crossfade/toggle) can be live when the
      // load started or land during it, and restoreQueue
      // starts playback on landing without a second volume
      // restore — explicit play must cancel the fade and
      // restore volume now or the load lands playing silent.
      // Toggle during a load routes through here too.
      await _restoreVolume();
      return;
    }
    if (queueSongs.isEmpty) {
      await onEmptyPlay?.call();
      return;
    }
    _cancelSleepIfFading();
    if (player.playing && player.processingState != ProcessingState.completed) {
      // Play pressed during the fade-on-toggle pause fade:
      // cancel the pause (the transport bump supersedes it,
      // so it will not pause after all) instead of ignoring
      // the press and pausing anyway. Pause intent, not fade
      // owner: a sleep/crossfade fade may have stolen the
      // owner while the pause was still pending.
      if (cancellingPause) {
        await _restoreVolume();
        return;
      }
      // Already playing but possibly silent (stale fade).
      if (_fadeStale) await _restoreVolume();
      return;
    }
    await _restoreVolume();
    // A pause/stop/new queue during the volume restore wins;
    // starting playback now would override it.
    if (transportGen != _transportGen) return;
    if (player.processingState == ProcessingState.completed) {
      try {
        await player.seek(Duration.zero);
      } catch (_) {}
      _seekedSinceIndexChange = true;
      if (transportGen != _transportGen) return;
    }
    _noteFirstPlay();
    if (fadeOnToggle) {
      // Prime the fade state before dropping volume, or the
      // watchdog sees playing-at-zero and fights the fade-in.
      _fadeGen++;
      _intentionalFade = true;
      _fadeOwner = _FadeOwner.toggle;
      _fadeEndsAt = DateTime.now().add(const Duration(seconds: 1));
      try {
        await player.setVolume(0);
      } catch (_) {}
      _startPlayback();
      await _fadeVolume(
        baseVolume,
        over: const Duration(milliseconds: 280),
        owner: _FadeOwner.toggle,
        targetIsBase: true,
      );
    } else {
      _startPlayback();
    }
  }

  /// Pause through every route. Pausing mid-crossfade cancels
  /// the fade and restores volume, so the next play (from
  /// anywhere) is audible; pausing during the sleep fade
  /// cancels the timer.
  Future<void> pause() async {
    final transportGen = _bumpTransport();
    _cancelSleepIfFading();
    if (_loadInFlight) {
      // Suppress the loading queue's start (and cancel a
      // play-after-restore intent); still pause the old track
      // below so nothing audible keeps going meanwhile.
      _loadIntentGen = _queueGen;
      _loadIntentPlay = false;
    }
    if (!player.playing) {
      if (_intentionalFade || player.volume < baseVolume * 0.2) {
        await _restoreVolume();
      }
      onResumeSave?.call();
      return;
    }
    if (_crossfading ||
        _fadeOwner == _FadeOwner.crossfadeOut ||
        _fadeOwner == _FadeOwner.crossfadeIn) {
      try {
        await player.pause();
      } catch (_) {}
      await _restoreVolume();
    } else if (fadeOnToggle) {
      _pauseIntentGen = transportGen;
      try {
        await _fadeVolume(
          0,
          over: const Duration(milliseconds: 280),
          owner: _FadeOwner.toggleOut,
        );
        if (transportGen != _transportGen) {
          // Superseded while fading by a newer user transport
          // (play/seek/next/new queue/stop/sleep expiry): that
          // action owns playback now, so this stale pause must
          // not land on top of it. A fade stolen by crossfade/
          // sleep/error does NOT supersede the pause — those
          // are not user intent, and abandoning the pause for
          // them left playback running after an explicit pause.
          onResumeSave?.call();
          return;
        }
        try {
          await player.pause();
        } catch (_) {}
        // Restore volume and clear every fade owner (including
        // a crossfade/sleep fade that stole the fade mid-way)
        // so the next play, from anywhere, is audible.
        await _restoreVolume();
      } finally {
        if (_pauseIntentGen == transportGen) _pauseIntentGen = null;
      }
    } else {
      try {
        await player.pause();
      } catch (_) {}
    }
    onResumeSave?.call();
  }

  Future<void> toggle() async {
    if (_loadInFlight) {
      // The raw playing flag describes the old queue mid-load;
      // toggle the loading generation's intent instead.
      if (_loadIntentGen == _queueGen && _loadIntentPlay) {
        await pause();
      } else {
        await play();
      }
      return;
    }
    // Still "playing" during the pause fade, but the user's
    // intent has already flipped: a second toggle cancels
    // the pause instead of pausing twice.
    if (player.playing &&
        player.processingState != ProcessingState.completed &&
        !_pauseIntentActive) {
      await pause();
    } else {
      await play();
    }
  }

  /// Seek through every route (waveform, lyrics, notification
  /// seek bar, headset long-press). Seeking while volume is
  /// faded (paused in a crossfade tail, sleep fade) restores
  /// volume; seeking out of the tail cancels the fade and the
  /// position listener re-arms it at the right moment.
  Future<void> seekTo(Duration position, {int? index}) async {
    // Capture before the bump: seeking during the pause fade
    // is newer user intent and cancels the pause — the seek
    // must not land and then be paused a moment later.
    final cancellingPause = _pauseIntentActive;
    final queueGen = _queueGen;
    final transportGen = _bumpTransport();
    _cancelSleepIfFading();
    // A seek during a playQueue/restore load used to land on
    // the old queue (or be dropped by just_audio while
    // loading) and then be overwritten when the load settled.
    // Wait for the load this seek was captured under; a newer
    // replacement supersedes the seek instead of inheriting
    // it. The duration clamp and index-guard clear also wait:
    // both must describe the settled queue, and clearing the
    // guard early let the restore re-set it over the seek.
    await _awaitQueueLoad(queueGen);
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    if (index != null) _setIndexGuard(null);
    var target = position.isNegative ? Duration.zero : position;
    if (index == null) {
      final dur = player.duration ?? current?.duration ?? Duration.zero;
      if (dur > Duration.zero && target > dur) target = dur;
    }
    if (cancellingPause ||
        _crossfading ||
        (!player.playing &&
            (_intentionalFade || player.volume < baseVolume * 0.2))) {
      await _restoreVolume();
    }
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    await _activatePendingRestore();
    await _waitWhileLoading();
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    await _seekOrPend(target, index: index, transportGen: transportGen);
    onResumeSave?.call();
  }

  /// Seek now, or remember it if the player is still loading
  /// after the wait (just_audio silently drops seeks while
  /// loading, so a seek during a slow load used to vanish).
  /// The processing-state listener applies it when loading
  /// finishes, generation-checked against newer transport.
  Future<void> _seekOrPend(
    Duration target, {
    int? index,
    required int transportGen,
  }) async {
    if (player.processingState == ProcessingState.loading) {
      _pendingSeek = (
        position: target,
        index: index,
        transportGen: transportGen,
        queueGen: _queueGen,
        queueVersion: queueVersion,
      );
      return;
    }
    _pendingSeek = null;
    _seekedSinceIndexChange = true;
    try {
      await player.seek(target, index: index);
    } catch (_) {}
  }

  /// Tap-to-play a queued track (queue sheet, system queue).
  /// Starts playback even when paused, as the UI promises.
  /// [expectedId] guards a stale row tap: if the queue shifted
  /// since the row was built, the tap no-ops instead of playing
  /// whatever song moved into [index].
  Future<void> playQueueItem(int index, {String? expectedId}) async {
    // Wait out an in-flight load first: during a restore the
    // queue still describes the old queue, so the expectedId
    // check below would judge the tap against the wrong rows.
    // The tap is a transport intent like next/previous: it
    // bumps the generation (superseding a pause fade still in
    // flight) and rechecks it after the wait, so a pause/stop/
    // skip pressed during the load wins instead of this tap
    // seeking and playing over it when the load lands.
    final queueGen = _queueGen;
    final transportGen = _bumpTransport();
    _cancelSleepIfFading();
    await _awaitQueueLoad(queueGen);
    if (transportGen != _transportGen) return;
    // A replacement during the wait supersedes an unidentified
    // index tap (system queue); an expectedId tap still lands
    // if that exact song sits at that index in the new queue.
    if (expectedId == null && queueGen != _queueGen) return;
    if (index < 0 || index >= queueSongs.length) return;
    if (expectedId != null && queueSongs[index].id != expectedId) return;
    await _restoreVolume();
    if (transportGen != _transportGen) return;
    if (index >= queueSongs.length) return;
    if (expectedId != null && queueSongs[index].id != expectedId) return;
    final seekGen = _queueGen;
    await seekTo(Duration.zero, index: index);
    // seekTo aborts silently if a replacement superseded it;
    // pressing play then would start the replacement queue.
    if (seekGen != _queueGen) return;
    if (!player.playing) await play();
  }

  /// FIFO chain serializing queue mutations against each
  /// other. _mutate alone was only an index-emission counter:
  /// concurrent playNext/add/remove/clear (unawaited UI taps)
  /// computed indices against a queueSongs that had already
  /// moved while just_audio's playlist lagged in its own FIFO —
  /// shuffle hints (single-slot) were overwritten, tail removes
  /// were skipped by the audioSources length guard, clear
  /// deleted neighbours of its snapshot targets, and rollbacks
  /// removed whichever song had shifted into the slot.
  /// Replacement (playQueue/restoreQueue) is NOT chained —
  /// tap-B-wins supersede stays — mutations instead capture
  /// the queue generation at call time and abort silently if
  /// a replacement lands before or during them; any platform
  /// op already issued is FIFO-queued ahead of the
  /// replacement's init, so the playlist ends consistent.
  /// The one exception is the empty-queue bootstrap: a queued
  /// mutation captured just before a sibling mutation's
  /// bootstrap bumped the generation is adopted into the
  /// bootstrap queue (see [_bootstrapFromGen]) instead of
  /// dropping as superseded.
  Future<void> _mutationChain = Future.value();

  Future<void> _serializeMutation(Future<void> Function() op) {
    final run = _mutationChain.then((_) => op());
    // The chain itself never fails: one mutation's error must
    // not poison every later queue edit.
    _mutationChain = run.then((_) {}, onError: (_) {});
    return run;
  }

  bool _mutationStale(int gen) => gen != _queueGen;

  /// Publish a finished mutation (handler queue, resume save,
  /// listeners) unless a replacement superseded it meanwhile.
  void _publishMutation(int gen) {
    if (_mutationStale(gen)) return;
    _resetErrorRecoveryState();
    _syncHandlerQueue();
    onResumeSave?.call();
    notifyListeners();
  }

  /// Reconcile just_audio's playlist with [queueSongs] after a
  /// platform mutation failed. just_audio mutates its children
  /// and shuffle order before the platform call, so a throw
  /// leaves the Dart playlist ahead of (or behind) the native
  /// one permanently; a compensating insert/remove could
  /// double-apply natively if the op actually landed but its
  /// acknowledgement failed. Reloading the local queue at the
  /// current track/position is deterministic either way.
  /// [order] is the play order to restore (pre-op for a rolled
  /// back insert, post-op for a remove/clear that stands).
  Future<void> _resyncPlaylistAfterFailedMutation(
    int gen,
    List<int> order,
  ) async {
    if (_mutationStale(gen) || queueSongs.isEmpty) return;
    final idx = _syncTrackedIndex().clamp(0, queueSongs.length - 1);
    final pos = player.position;
    final wasPlaying = player.playing;
    final wasIdle = player.processingState == ProcessingState.idle;
    try {
      await _mutate(
        () => player.setAudioSources(
          queueSongs.map(sourceFor).toList(),
          initialIndex: idx,
          initialPosition: pos,
          shuffleOrder: shuffleOrder,
          preload: !wasIdle,
        ),
      );
    } catch (_) {
      // Reload failed too (or was interrupted): still restore
      // the play order below — _init already reset it to
      // identity, and leaving that would silently unshuffle
      // the queue. Next playQueue resyncs the playlist itself.
    }
    if (_mutationStale(gen)) return;
    if (wasIdle && !wasPlaying) _pendingRestoreGen = gen;
    shuffleOrder.restoreOrder(order);
    shuffleOrder.preserveOnNextShuffle();
    try {
      await player.shuffle();
    } catch (_) {}
    if (_mutationStale(gen)) return;
    if (wasPlaying && !player.playing) _startPlayback();
  }

  /// Dynamic queue (Poweramp): insert after the current song.
  Future<void> playNext(Song song) {
    final gen = _queueGen;
    return _serializeMutation(() => _playNextLocked(song, gen));
  }

  Future<void> _playNextLocked(Song song, int gen) async {
    gen = _effectiveMutationGen(gen);
    if (_mutationStale(gen)) return;
    await _awaitQueueLoad(gen);
    if (_mutationStale(gen)) return;
    if (queueSongs.isEmpty) return _bootstrapQueue(song, gen);
    await _activatePendingRestore();
    if (_mutationStale(gen)) return;
    final orderBefore = List.of(shuffleOrder.indices);
    final cur = _syncTrackedIndex();
    final at = (cur + 1).clamp(0, queueSongs.length);
    queueSongs.insert(at, song);
    // Bump at local-mutation time, not after the platform
    // await: pending-seek/recovery/resume invalidation must
    // see the shift immediately.
    queueVersion++;
    // Under shuffle the list position means nothing: tell the
    // shuffle order to play it right after the current track.
    shuffleOrder.insertAfterCurrent(cur);
    try {
      await _mutate(
        () => player.insertAudioSource(
          at.clamp(0, player.audioSources.length),
          sourceFor(song),
        ),
      );
    } catch (_) {
      if (_mutationStale(gen)) return;
      // Identity-checked rollback: only the song we inserted.
      if (at < queueSongs.length && identical(queueSongs[at], song)) {
        queueSongs.removeAt(at);
        queueVersion++;
      }
      await _resyncPlaylistAfterFailedMutation(gen, orderBefore);
      _publishMutation(gen);
      return; // Fire-and-forget callers: no unhandled error.
    }
    _publishMutation(gen);
  }

  /// Dynamic queue: append to the end of the queue.
  Future<void> addToQueue(Song song) {
    final gen = _queueGen;
    return _serializeMutation(() => _addToQueueLocked(song, gen));
  }

  Future<void> _addToQueueLocked(Song song, int gen) async {
    gen = _effectiveMutationGen(gen);
    if (_mutationStale(gen)) return;
    await _awaitQueueLoad(gen);
    if (_mutationStale(gen)) return;
    if (queueSongs.isEmpty) return _bootstrapQueue(song, gen);
    await _activatePendingRestore();
    if (_mutationStale(gen)) return;
    final orderBefore = List.of(shuffleOrder.indices);
    queueSongs.add(song);
    queueVersion++;
    // Last in play order too, not a random shuffle slot.
    shuffleOrder.appendNext();
    try {
      await _mutate(() => player.addAudioSource(sourceFor(song)));
    } catch (_) {
      if (_mutationStale(gen)) return;
      if (queueSongs.isNotEmpty && identical(queueSongs.last, song)) {
        queueSongs.removeLast();
        queueVersion++;
      }
      await _resyncPlaylistAfterFailedMutation(gen, orderBefore);
      _publishMutation(gen);
      return;
    }
    _publishMutation(gen);
  }

  /// Remove a queued song (never the playing one).
  /// [expectedId] guards a stale row: a second rapid remove of
  /// the same row no-ops instead of deleting the song that
  /// shifted into [index].
  Future<void> removeFromQueue(int index, {String? expectedId}) {
    final gen = _queueGen;
    return _serializeMutation(
      () => _removeFromQueueLocked(index, gen, expectedId: expectedId),
    );
  }

  Future<void> _removeFromQueueLocked(
    int index,
    int gen, {
    String? expectedId,
  }) async {
    gen = _effectiveMutationGen(gen);
    if (_mutationStale(gen)) return;
    await _awaitQueueLoad(gen);
    if (_mutationStale(gen)) return;
    if (index < 0 || index >= queueSongs.length) return;
    if (expectedId != null && queueSongs[index].id != expectedId) return;
    await _activatePendingRestore();
    if (_mutationStale(gen)) return;
    if (index >= queueSongs.length) return;
    if (expectedId != null && queueSongs[index].id != expectedId) return;
    final cur = _syncTrackedIndex();
    if (index == cur) return;
    queueSongs.removeAt(index);
    queueVersion++;
    if (index < cur) _trackedIndex = cur - 1;
    _setIndexGuard(null);
    var failed = false;
    try {
      // Serialized, so audioSources is in step with queueSongs
      // here; the length guard only covers a playlist that was
      // already desynced before this op.
      if (index < player.audioSources.length) {
        await _mutate(() => player.removeAudioSourceAt(index));
      } else {
        failed = true;
      }
    } catch (_) {
      failed = true;
    }
    if (_mutationStale(gen)) return;
    if (failed) {
      // Local removal stands (user intent); reload the playlist
      // from it so native and Dart stop disagreeing.
      await _resyncPlaylistAfterFailedMutation(
        gen,
        List.of(shuffleOrder.indices),
      );
    }
    _publishMutation(gen);
  }

  /// Clear everything that would play after the current song
  /// (Auxio/Poweramp). Shuffle-aware: the tracks after the
  /// current one in *play* order go, already-played tracks
  /// stay — clearing the list tail under shuffle removed a
  /// random half of the queue and kept the actual up-next.
  /// Under repeat-all the wrapped tracks are up next too
  /// (the home list shows them as such), so they go as well,
  /// leaving only the current track.
  Future<void> clearUpNext() {
    final gen = _queueGen;
    return _serializeMutation(() => _clearUpNextLocked(gen));
  }

  Future<void> _clearUpNextLocked(int gen) async {
    gen = _effectiveMutationGen(gen);
    if (_mutationStale(gen)) return;
    await _awaitQueueLoad(gen);
    if (_mutationStale(gen)) return;
    if (queueSongs.isEmpty) return;
    await _activatePendingRestore();
    if (_mutationStale(gen)) return;
    final cur = _syncTrackedIndex();
    final targets = upNextIndices.toSet();
    if (targets.isEmpty) return;
    final removedBefore = targets.where((i) => i < cur).length;
    // Remove highest list indices first so earlier indices
    // stay valid in both the local queue and the playlist.
    final descending = targets.toList()..sort((a, b) => b.compareTo(a));
    var failed = false;
    await _mutate(() async {
      for (final i in descending) {
        // A replacement mid-loop owns queueSongs now; deleting
        // old indices from the new queue is the worst outcome.
        if (_mutationStale(gen)) return;
        if (i >= queueSongs.length) {
          failed = true;
          continue;
        }
        queueSongs.removeAt(i);
        queueVersion++;
        try {
          if (i < player.audioSources.length) {
            await player.removeAudioSourceAt(i);
          } else {
            failed = true;
          }
        } catch (_) {
          failed = true;
        }
      }
    });
    if (_mutationStale(gen)) return;
    _trackedIndex = cur - removedBefore;
    _setIndexGuard(null);
    if (failed) {
      await _resyncPlaylistAfterFailedMutation(
        gen,
        List.of(shuffleOrder.indices),
      );
    }
    _publishMutation(gen);
  }

  void _syncHandlerQueue() {
    handler.queue.add(queueSongs.map(mediaItemFor).toList());
    // A mutation's index emissions may have flipped the
    // notification to a neighbouring track; put it back.
    final cur = current;
    if (cur != null && handler.mediaItem.valueOrNull?.id != cur.id) {
      handler.mediaItem.add(mediaItemFor(cur));
    }
  }

  // ---- Sound settings ----

  Future<AndroidEqualizerParameters?>? _eqParamsFuture;
  bool _eqAppliedOnActivation = false;

  /// The activation hook below is attached exactly once.
  /// eqParameters() is called from the Sound panel's build
  /// (FutureBuilder) and every EQ edit, and each call used to
  /// add another .then to the same never-yet-completed
  /// parameters future — unbounded listener accumulation while
  /// the panel rebuilt before first playback, all firing on
  /// activation (guarded, but retained until then).
  /// just_audio's parameters is a single completer future that
  /// only ever completes, so one hook is exactly equivalent,
  /// including apply-after-UI-timeout: the hook outlives the
  /// 3s timeout clearing [_eqParamsFuture].
  bool _eqActivationHooked = false;

  /// Device EQ bands, or null when audiofx is unavailable / not
  /// live yet (parameters only arrive once the player activates;
  /// before first playback that can take a while). Success is
  /// cached; a timeout clears the cache so the next open of the
  /// Sound panel retries instead of showing "loading" forever.
  Future<AndroidEqualizerParameters?> eqParameters() {
    final eq = equalizer;
    if (eq == null) return Future.value(null);
    if (!_eqActivationHooked) {
      _eqActivationHooked = true;
      eq.parameters.then((_) {
        if (!_eqAppliedOnActivation) {
          _eqAppliedOnActivation = true;
          unawaited(applyEqSettings());
        }
      }, onError: (_) {});
    }
    return _eqParamsFuture ??= eq.parameters
        .timeout(const Duration(seconds: 3))
        .then<AndroidEqualizerParameters?>((params) {
          eqGains = fitEqGains(eqGains, eqPreset, params.bands.length)
              .map(
                (g) =>
                    g.clamp(params.minDecibels, params.maxDecibels).toDouble(),
              )
              .toList();
          return params;
        })
        .catchError((_) {
          _eqParamsFuture = null;
          return null;
        });
  }

  Future<void> applyEqSettings() async {
    final eq = equalizer;
    if (eq == null) return;
    try {
      await eq.setEnabled(eqEnabled);
      final params = await eqParameters();
      if (params == null) return;
      // Refit every apply, not just when parameters first
      // arrive: a backup import can replace eqGains with a
      // list sized for another device's band count, and the
      // loop below would throw mid-apply (silently caught)
      // leaving the EQ partially set.
      eqGains = fitEqGains(eqGains, eqPreset, params.bands.length)
          .map(
            (g) => g.clamp(params.minDecibels, params.maxDecibels).toDouble(),
          )
          .toList();
      for (var i = 0; i < params.bands.length; i++) {
        await params.bands[i].setGain(eqGains[i]);
      }
    } catch (_) {
      // Device without audiofx: Sound panel stays honest.
    }
    notifyListeners();
  }

  Future<void> setEqEnabled(bool v) async {
    eqEnabled = v;
    await applyEqSettings();
  }

  Future<void> setEqPreset(String preset) async {
    eqPreset = preset;
    eqEnabled = true;
    final params = await eqParameters();
    if (params != null) {
      eqGains = eqPresetGains(preset, params.bands.length)
          .map(
            (g) => g.clamp(params.minDecibels, params.maxDecibels).toDouble(),
          )
          .toList();
      await applyEqSettings();
    } else {
      // Pre-activation: clear gains so fitEqGains derives the
      // preset curve when parameters arrive (keeping old gains
      // persisted the label with the old curve). Skip
      // applyEqSettings: it would just re-time-out 3s; the
      // activation hook applies on first playback.
      eqGains = [];
      try {
        await equalizer?.setEnabled(eqEnabled);
      } catch (_) {}
      notifyListeners();
    }
  }

  Future<void> setEqBand(int index, double gainDb) async {
    if (index < 0 || index >= eqGains.length) return;
    eqGains[index] = gainDb.isFinite ? gainDb.clamp(-15, 15) : 0;
    eqPreset = 'Custom';
    try {
      final params = await eqParameters();
      if (params != null && index < params.bands.length) {
        eqGains[index] = eqGains[index]
            .clamp(params.minDecibels, params.maxDecibels)
            .toDouble();
        await params.bands[index].setGain(eqGains[index]);
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setLoudness(double db) async {
    loudnessDb = db.isFinite ? db.clamp(0, 10) : 0;
    try {
      await loudness?.setEnabled(loudnessDb > 0);
      await loudness?.setTargetGain(loudnessDb);
    } catch (_) {}
    notifyListeners();
  }

  void setReplayGain(ReplayGainMode mode, {double? preampDb}) {
    replayGainMode = mode;
    if (preampDb != null) {
      replayGainPreampDb = preampDb.isFinite ? preampDb.clamp(-6, 6) : 0;
    }
    if (current != null) _applyReplayGain(current!);
    notifyListeners();
  }

  /// just_audio silently drops seeks while loading; transport
  /// during a load must land once the track is ready.
  Future<void> _waitWhileLoading() async {
    if (player.processingState != ProcessingState.loading) return;
    try {
      await player.processingStateStream
          .firstWhere((st) => st != ProcessingState.loading)
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  Future<void> next() async {
    // Widget/headset next after the process was killed: the
    // queue is empty until the saved one is restored (play
    // already did this; next/previous silently did nothing).
    // Bump after the restore, which bumps transport itself.
    // An empty queue with a load already in flight is not
    // "nothing saved": that load (restore/bootstrap) owns the
    // queue, and preparing again would restore the resume
    // queue over it. Wait for the load instead, below.
    if (queueSongs.isEmpty && _queueLoadFuture == null) {
      await onPrepareEmpty?.call();
    }
    if (queueSongs.isEmpty && _queueLoadFuture == null) return;
    final queueGen = _queueGen;
    final transportGen = _bumpTransport();
    _cancelSleepIfFading();
    // Next during a playQueue/restore load computed its
    // target from the old play order/position and sought the
    // old queue; the settled load then overwrote it. Wait for
    // the load this press was captured under — a newer
    // replacement supersedes the press rather than being
    // skipped by it. The index guard clears only after the
    // wait, or the restore would re-set it over the seek.
    await _awaitQueueLoad(queueGen);
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    if (queueSongs.isEmpty) return;
    _setIndexGuard(null);
    await _restoreVolume();
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    await _activatePendingRestore();
    await _waitWhileLoading();
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    final target = _explicitNextIndex;
    if (target == null) return;
    await _seekOrPend(Duration.zero, index: target, transportGen: transportGen);
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    await _onIndex(target);
  }

  Future<void> previous() async {
    // Empty + load in flight: wait for that load (see next()),
    // do not prepare the resume queue over it.
    if (queueSongs.isEmpty && _queueLoadFuture == null) {
      await onPrepareEmpty?.call();
    }
    if (queueSongs.isEmpty && _queueLoadFuture == null) return;
    final queueGen = _queueGen;
    final transportGen = _bumpTransport();
    _cancelSleepIfFading();
    // Wait out the load this press was captured under, like
    // next(): the restart-vs-jump decision below reads the
    // platform position, which describes the old queue until
    // the load settles. A newer replacement supersedes.
    await _awaitQueueLoad(queueGen);
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    if (queueSongs.isEmpty) return;
    _setIndexGuard(null);
    await _restoreVolume();
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    // Activate a pending restore BEFORE waiting/seeking, like
    // next(): waiting first was a no-op in the idle pending
    // state, then activation started loading and the seek
    // that followed was silently dropped while loading, so
    // previous restarted/jumped nowhere. The restart branch
    // also seeks directly now instead of via seekTo, whose
    // own activation had the same dropped-seek window.
    await _activatePendingRestore();
    await _waitWhileLoading();
    if (transportGen != _transportGen || queueGen != _queueGen) return;
    // Standard player behaviour: deep into a song, previous
    // restarts it instead of jumping back a track. With no
    // previous track (first in play order), restart it too
    // instead of doing nothing.
    final target = _explicitPreviousIndex;
    if (player.position > const Duration(seconds: 3) || target == null) {
      await _seekOrPend(Duration.zero, transportGen: transportGen);
    } else {
      await _seekOrPend(
        Duration.zero,
        index: target,
        transportGen: transportGen,
      );
      if (transportGen != _transportGen || queueGen != _queueGen) return;
      await _onIndex(target);
    }
  }

  Future<void> setShuffle(bool v) async {
    final changed = v != shuffle || v != player.shuffleModeEnabled;
    shuffle = v;
    await player.setShuffleModeEnabled(v);
    // Put current track at head of shuffle order so earlier
    // tracks are not skipped for the rest of the queue.
    // Re-enabling an already-on shuffle must not reshuffle.
    // Before first load the platform index is stale, so head
    // the order with the controller's current index directly.
    if (v && changed) {
      if (queueSongs.isNotEmpty && player.currentIndex != currentIndex) {
        shuffleOrder.preferInitialIndex(currentIndex);
      }
      await player.shuffle();
    }
    onPlaybackMode?.call();
    notifyListeners();
  }

  Future<void> setLoopMode(LoopMode mode) async {
    loop = mode;
    await player.setLoopMode(loop);
    onPlaybackMode?.call();
    notifyListeners();
  }

  Future<void> cycleLoop() => setLoopMode(switch (loop) {
    LoopMode.off => LoopMode.all,
    LoopMode.all => LoopMode.one,
    LoopMode.one => LoopMode.off,
  });

  Future<void> setSpeed(double v) async {
    speed = v.isFinite ? v.clamp(0.25, 4.0) : 1.0;
    v = speed;
    try {
      await player.setSpeed(v);
    } catch (_) {}
    onPlaybackMode?.call();
    notifyListeners();
  }

  Future<void> setPitch(double v) async {
    pitch = v.isFinite ? v.clamp(0.5, 2.0) : 1.0;
    v = pitch;
    try {
      await player.setPitch(v);
    } catch (_) {}
    onPlaybackMode?.call();
    notifyListeners();
  }

  void setCrossfade(double secs) {
    crossfadeSecs = secs.isFinite ? secs.clamp(0, 12) : 0;
    // Turning crossfade off mid-fade restores volume — unless
    // the live fade belongs to the sleep timer/toggle.
    if (crossfadeSecs <= 0 &&
        (_fadeOwner == _FadeOwner.crossfadeOut ||
            _fadeOwner == _FadeOwner.crossfadeIn)) {
      _restoreVolume();
    }
    notifyListeners();
  }

  void toggleFavorite(String id) {
    favorites.contains(id) ? favorites.remove(id) : favorites.add(id);
    notifyListeners();
  }
}
