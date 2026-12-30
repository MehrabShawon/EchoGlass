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

Future<String?> fetchLyrics(Song s) async {
  try {
    return await _channel.invokeMethod<String>('sidecarLyrics', {
      'path': s.path,
    });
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

  Future<void> _onIndex(int? i) async {
    if (i == null || i < 0 || i >= queueSongs.length) return;
    current = queueSongs[i];
    playCounts[current!.id] = (playCounts[current!.id] ?? 0) + 1;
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
    await player.setSpeed(v);
    notifyListeners();
  }

  void toggleFavorite(String id) {
    favorites.contains(id) ? favorites.remove(id) : favorites.add(id);
    notifyListeners();
  }
}
