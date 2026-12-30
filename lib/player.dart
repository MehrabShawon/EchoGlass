import 'dart:async';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import 'models.dart';

const _channel = MethodChannel('echoglass/media');

Future<bool> hasAudioPermission() async =>
    await _channel.invokeMethod<bool>('hasPermission') ?? false;
Future<bool> requestAudioPermission() async =>
    await _channel.invokeMethod<bool>('requestPermission') ?? false;

/// Open a web link in the browser (Studio About → GitHub).
Future<void> openExternalUrl(String url) async {
  try {
    await _channel.invokeMethod<void>('openUrl', {'url': url});
  } catch (_) {}
}

Future<List<Song>> queryLibrary() async {
  final raw = await _channel.invokeMethod<List<dynamic>>('querySongs');
  return (raw ?? [])
      .map((e) => Song.fromMap(e as Map<dynamic, dynamic>))
      .toList();
}

Future<Uint8List?> fetchArtwork(Song s) async {
  if (s.artwork != null) return s.artwork;
  try {
    s.artwork = await _channel.invokeMethod<Uint8List>('artwork', {
      'id': s.id,
      'albumId': s.albumId,
    });
  } catch (_) {}
  return s.artwork;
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

class EchoAudioHandler extends BaseAudioHandler {
  EchoAudioHandler(this.player) {
    player.playbackEventStream.listen((event) {
      playbackState.add(
        playbackState.value.copyWith(
          controls: [
            MediaControl.skipToPrevious,
            if (player.playing) MediaControl.pause else MediaControl.play,
            MediaControl.skipToNext,
          ],
          androidCompactActionIndices: const [0, 1, 2],
          processingState: const {
            ProcessingState.idle: AudioProcessingState.idle,
            ProcessingState.loading: AudioProcessingState.loading,
            ProcessingState.buffering: AudioProcessingState.buffering,
            ProcessingState.ready: AudioProcessingState.ready,
            ProcessingState.completed: AudioProcessingState.completed,
          }[player.processingState]!,
          playing: player.playing,
          updatePosition: player.position,
          bufferedPosition: player.bufferedPosition,
          speed: player.speed,
          queueIndex: event.currentIndex,
        ),
      );
    });
    player.currentIndexStream.listen((i) {
      if (i != null && i < queue.value.length) mediaItem.add(queue.value[i]);
    });
  }

  final AudioPlayer player;

  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> skipToNext() => player.seekToNext();
  @override
  Future<void> skipToPrevious() => player.seekToPrevious();
  @override
  Future<void> stop() async {
    await player.stop();
    await super.stop();
  }
}

class PlayerController extends ChangeNotifier {
  PlayerController(this.handler);
  final EchoAudioHandler handler;
  AudioPlayer get player => handler.player;

  List<Song> queueSongs = [];
  Song? current;
  Color seed = const Color(0xFF7C3AED);
  bool shuffle = false;
  LoopMode loop = LoopMode.off;
  double speed = 1.0;
  double pitch = 1.0;
  double crossfadeSecs = 0; // 0 = off, max 12 (volume-blend crossfade)
  DateTime? sleepEndsAt;
  int? sleepMinutes; // chosen preset, for the sleep sheet
  Timer? _sleepTimer;
  Timer? _sleepFadeTimer;
  bool _crossfading = false;
  void Function()? onPlayCount;
  void Function()? onResumeSave;
  bool _restoring = false;
  DateTime _lastResumeSave = DateTime.fromMillisecondsSinceEpoch(0);

  int get currentIndex => player.currentIndex ?? 0;
  int get positionMs => player.position.inMilliseconds;
  final Set<String> favorites = {};
  final Map<String, int> playCounts = {};

  Stream<Duration> get position => player.positionStream;
  Stream<bool> get playing => player.playingStream;

  Future<void> playQueue(List<Song> songs, int index) async {
    queueSongs = List.of(songs);
    final sources = songs
        .map((s) => AudioSource.uri(Uri.parse(s.uri), tag: s.id))
        .toList();
    await player.setAudioSources(sources, initialIndex: index);
    handler.queue.add(
      songs
          .map(
            (s) => MediaItem(
              id: s.id,
              title: s.title,
              artist: s.artist,
              album: s.album,
              duration: s.duration,
            ),
          )
          .toList(),
    );
    await _onIndex(index);
    await player.play();
  }

  /// Restore a saved queue paused at [position] (resume on launch).
  Future<void> restoreQueue(
    List<Song> songs,
    int index,
    Duration position,
  ) async {
    queueSongs = List.of(songs);
    _restoring = true;
    try {
      await player.setAudioSources(
        songs.map((s) => AudioSource.uri(Uri.parse(s.uri), tag: s.id)).toList(),
        initialIndex: index,
        initialPosition: position,
      );
      handler.queue.add(
        songs
            .map(
              (s) => MediaItem(
                id: s.id,
                title: s.title,
                artist: s.artist,
                album: s.album,
                duration: s.duration,
              ),
            )
            .toList(),
      );
      await _onIndex(index, countPlay: false);
    } catch (_) {
      // A stale saved queue must never block launch.
    } finally {
      _restoring = false;
    }
  }

  Future<void> _onIndex(int? i, {bool countPlay = true}) async {
    if (i == null || i < 0 || i >= queueSongs.length) return;
    current = queueSongs[i];
    if (countPlay && !_restoring) {
      playCounts[current!.id] = (playCounts[current!.id] ?? 0) + 1;
      onPlayCount?.call();
    }
    onResumeSave?.call();
    if (_crossfading) {
      _crossfading = false;
      _fadeVolume(
        1.0,
        over: Duration(
          milliseconds: (crossfadeSecs * 500).round().clamp(200, 6000),
        ),
      );
    }
    notifyListeners();
    // Per-song theme: artwork colour morphs the whole app.
    final art = await fetchArtwork(current!);
    Color? c;
    if (art != null) c = await dominantColor(art);
    seed = c ?? fallbackColor(current!.album + current!.artist);
    current!.seedColor = seed.toARGB32();
    notifyListeners();
  }

  void listenIndex() {
    player.currentIndexStream.listen(_onIndex);
    // Crossfade: fade out over the last seconds, back in on next track.
    // just_audio's queue itself is gapless.
    player.positionStream.listen((pos) {
      // Persist resume position at most every 5 seconds.
      final now = DateTime.now();
      if (current != null && now.difference(_lastResumeSave).inSeconds >= 5) {
        _lastResumeSave = now;
        onResumeSave?.call();
      }
      final c = current;
      if (c == null || crossfadeSecs <= 0 || !player.playing) return;
      if (loop == LoopMode.one) return;
      final idx = player.currentIndex ?? -1;
      if (idx < 0 || idx + 1 >= queueSongs.length) return;
      final remain = (player.duration ?? c.duration) - pos;
      if (!_crossfading &&
          remain > Duration.zero &&
          remain.inMilliseconds <= crossfadeSecs * 1000) {
        _crossfading = true;
        _fadeVolume(0, over: remain);
      }
    });
  }

  Future<void> _fadeVolume(double to, {required Duration over}) async {
    final from = player.volume;
    const steps = 16;
    final stepMs = (over.inMilliseconds / steps).round().clamp(10, 1000);
    for (var i = 1; i <= steps; i++) {
      await player.setVolume(from + (to - from) * i / steps);
      await Future<void>.delayed(Duration(milliseconds: stepMs));
    }
  }

  /// Sleep timer with a gentle fade-out in the last 10 seconds.
  void setSleepTimer(Duration? d) {
    _sleepTimer?.cancel();
    _sleepFadeTimer?.cancel();
    sleepEndsAt = d == null ? null : DateTime.now().add(d);
    sleepMinutes = d?.inMinutes;
    if (d != null) {
      final fade = d > const Duration(seconds: 15)
          ? d - const Duration(seconds: 10)
          : d;
      _sleepFadeTimer = Timer(fade, () {
        _fadeVolume(0, over: const Duration(seconds: 10));
      });
      _sleepTimer = Timer(d, () async {
        await player.pause();
        await player.setVolume(1.0);
        sleepEndsAt = null;
        sleepMinutes = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  Future<void> toggle() => player.playing ? player.pause() : player.play();
  Future<void> next() => player.seekToNext();
  Future<void> previous() => player.seekToPrevious();

  Future<void> setShuffle(bool v) async {
    shuffle = v;
    await player.setShuffleModeEnabled(v);
    notifyListeners();
  }

  Future<void> cycleLoop() async {
    loop = switch (loop) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };
    await player.setLoopMode(loop);
    notifyListeners();
  }

  Future<void> setSpeed(double v) async {
    speed = v;
    try {
      await player.setSpeed(v);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setPitch(double v) async {
    pitch = v;
    try {
      await player.setPitch(v);
    } catch (_) {}
    notifyListeners();
  }

  void setCrossfade(double secs) {
    crossfadeSecs = secs.clamp(0, 12);
    notifyListeners();
  }

  void toggleFavorite(String id) {
    favorites.contains(id) ? favorites.remove(id) : favorites.add(id);
    notifyListeners();
  }
}
