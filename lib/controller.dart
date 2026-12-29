import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show Color, ColorScheme;
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'features.dart';
import 'glass.dart';
import 'lrc.dart';
import 'models.dart';
import 'nav_config.dart';
import 'playlist_identity.dart';
import 'theme.dart';

const _media = MethodChannel('com.shawon.echoglass/media');
const _eq = MethodChannel('com.shawon.echoglass/eq');

enum EchoRepeat { off, all, one }

class EqState {
  bool available = false;
  bool enabled = true;
  List<int> freqsHz = [];
  List<double> levelsDb = [];
  double minDb = -15, maxDb = 15;
  List<String> presets = [];
  String preset = 'Custom';
  double bass = 0; // 0..1000 strength
  double trebleDb = 0;
  double virtualizer = 0;
  double loudnessMb = 0;
}

/// audio_service handler: background playback, notification, media buttons
/// (headset / Bluetooth) all route through here.
class EchoHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final AudioPlayer player = AudioPlayer();
  EchoHandler() {
    player.playbackEventStream.listen((_) => _broadcast());
    player.processingStateStream.listen((_) => _broadcast());
  }
  void _broadcast() {
    final playing = player.playing;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
        queueIndex: player.currentIndex,
      ),
    );
  }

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

class AppController extends ChangeNotifier {
  late final EchoHandler handler;
  bool _handlerReady = false;

  /// False until [init] creates the audio handler (e.g. in widget
  /// tests / previews) — UI must not touch [player] before then.
  bool get playerReady => _handlerReady;
  AudioPlayer get player => handler.player;

  /// Customizable navigation-pill elements (ids, see nav_config.dart).
  List<String> navElements = List.of(navDefaultElements);

  /// Adaptive navigation pill: shrinks scrolling down, expands up
  /// (Eclipse 2 bar behaviour). Settings toggle; default on.
  bool adaptiveNav = true;

  /// Songs-tab sort, persisted (Auxio-style rational library, v1.1.4):
  /// mode name (title/artist/album/duration/dateAdded/plays) plus an
  /// explicit direction, so the library order is stable and obvious
  /// across restarts instead of resetting to Title every launch.
  String sortModeName = 'title';
  bool sortDescending = false;

  void setSort(String modeName, bool descending) {
    sortModeName = modeName;
    sortDescending = descending;
    savePrefs();
    notifyListeners();
  }

  /// Letter-synced-lyrics intro: first-setup onboarding only, shown
  /// once and never again (Maximoff, v1.1.2 — it used to be a
  /// permanent home card). Defaults true so previews/tests and
  /// existing users never see it; _loadPrefs flips it false only on
  /// a genuinely fresh install (no prior prefs at all).
  bool lyricsIntroSeen = true;

  /// Home section visibility (v1.1.3): options live in Settings, not
  /// on Home (Maximoff: too many options in Home). Ids: stats,
  /// features, recent, keep, artists, albums, quick, forgotten,
  /// most, favorites, folders.
  Set<String> homeSections = {
    'stats',
    'features',
    'recent',
    'keep',
    'artists',
    'albums',
    'quick',
    'most',
    'favorites',
    'folders',
  };
  final GlassSettings glass = GlassSettings();
  SharedPreferences? _prefs;

  List<Song> songs = [demoSong];
  bool loadingLibrary = true;
  bool permissionGranted = false;
  bool permissionAsked = false;
  String libraryError = '';

  List<Song> queue = [];
  int queueIndex = -1;
  Song? get current =>
      (queueIndex >= 0 && queueIndex < queue.length) ? queue[queueIndex] : null;

  EchoRepeat repeat = EchoRepeat.off;
  bool shuffle = false;
  double speed = 1.0;
  double pitch = 1.0;
  bool fadeOnPause = true; // Oto Music style fade in/out
  int accentIndex = 0; // legacy, migrated to paletteIndex
  // Material You theming (v1.0.2)
  ThemeSource themeSource = ThemeSource.wallpaper;
  int paletteIndex = 0;
  Color? wallpaperSeed; // from Android dynamic color, null if unavailable
  Color? artworkSeed; // dominant color of current song artwork
  bool wallpaperAvailable = false;

  Color get paletteSeed =>
      paletteSeeds[paletteIndex.clamp(0, paletteSeeds.length - 1)].color;

  /// Active seed: chosen source, falling back to the palette seed when the
  /// wallpaper/artwork color is unavailable.
  Color get themeSeed => switch (themeSource) {
    ThemeSource.wallpaper => wallpaperSeed ?? paletteSeed,
    ThemeSource.palette => paletteSeed,
    ThemeSource.artwork => artworkSeed ?? paletteSeed,
  };

  ColorScheme get scheme => schemeFromSeed(themeSeed);

  Set<String> favorites = {};
  List<String> recentIds = [];
  Map<String, int> playCounts = {};
  Map<String, int> resumeMs = {};
  List<Playlist> playlists = [];
  // Musicolet-style multiple queues: named snapshots, switch anytime.
  List<Map<String, dynamic>> savedQueues = [];

  Timer? _sleepTimer;
  Timer? _sleepFadeTimer;
  DateTime? sleepEndsAt;
  // Feature-plan state (v1.0.1): play history drives smart playlists/stats.
  List<PlayEvent> history = [];
  double crossfadeSecs = 0; // 0 = off, max 12
  bool gapless = true;
  bool replayGain = false;
  double preampDb = 0;
  Map<String, int> lyricsOffsets = {}; // songId -> ms
  Map<String, String> editedLyrics = {}; // songId -> LRC text (user-edited)
  String? rawLyricsText;
  Map<String, List<int>> bookmarks = {}; // songId -> positions ms
  Duration? abStart;
  Duration? abEnd;
  int _lastPosMs = 0;
  bool _crossfading = false;
  final EqState eq = EqState();
  final Map<String, Uint8List?> _artCache = {};
  Lyrics? lyrics;
  String lyricsForId = '';
  bool lyricsLoading = false;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _loadPrefs();
    handler = await AudioService.init(
      builder: () => EchoHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.shawon.echoglass.playback',
        androidNotificationChannelName: 'EchoGlass playback',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
    _handlerReady = true;
    player.currentIndexStream.listen((i) {
      if (i != null && i != queueIndex) {
        queueIndex = i;
        _onTrackChanged();
      }
    });
    player.positionStream.listen(_onPosition);
    player.playerStateStream.listen((_) => _updateWidget());
    player.androidAudioSessionIdStream.listen((id) {
      if (id != null) _initEq(id);
    });
    await refreshWallpaperSeed();
    await loadLibrary(request: false);
    notifyListeners();
  }

  void _loadPrefs() {
    final p = _prefs!;
    glass.enabled = p.getBool('glassEnabled') ?? true;
    glass.percent = p.getDouble('glassPercent') ?? 15;
    favorites = (p.getStringList('favorites') ?? []).toSet();
    recentIds = p.getStringList('recent') ?? [];
    playCounts = _decodeIntMap(p.getString('playCounts'));
    resumeMs = _decodeIntMap(p.getString('resumeMs'));
    try {
      playlists = (jsonDecode(p.getString('playlists') ?? '[]') as List)
          .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      savedQueues = (jsonDecode(p.getString('savedQueues') ?? '[]') as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {}
    adaptiveNav = p.getBool('adaptiveNav') ?? true;
    sortModeName = p.getString('sortMode') ?? 'title';
    sortDescending = p.getBool('sortDescending') ?? false;
    final savedHome = p.getStringList('homeSections');
    if (savedHome != null) homeSections = savedHome.toSet();
    lyricsIntroSeen =
        p.getBool('lyricsIntroSeen') ??
        (p.containsKey('navElements') ||
            p.containsKey('favorites') ||
            p.containsKey('recent'));
    navElements = sanitizeNavElements(
      p.getStringList('navElements') ?? navDefaultElements,
      playlistNames: playlists.map((e) => e.name).toSet(),
    );
    accentIndex = p.getInt('accentIndex') ?? 0;
    paletteIndex =
        p.getInt('paletteIndex') ??
        accentIndex.clamp(0, paletteSeeds.length - 1);
    themeSource = ThemeSourceX.fromPref(p.getString('themeSource'));
    fadeOnPause = p.getBool('fadeOnPause') ?? true;
    speed = p.getDouble('speed') ?? 1.0;
    pitch = p.getDouble('pitch') ?? 1.0;
    history = decodePlayEvents(p.getString('playHistory'));
    crossfadeSecs = p.getDouble('crossfadeSecs') ?? 0;
    gapless = p.getBool('gapless') ?? true;
    replayGain = p.getBool('replayGain') ?? false;
    preampDb = p.getDouble('preampDb') ?? 0;
    lyricsOffsets = _decodeIntMap(p.getString('lyricsOffsets'));
    try {
      editedLyrics = (jsonDecode(p.getString('editedLyrics') ?? '{}') as Map)
          .map((k, v) => MapEntry('$k', '$v'));
      bookmarks = (jsonDecode(p.getString('bookmarks') ?? '{}') as Map).map(
        (k, v) =>
            MapEntry('$k', (v as List).map((e) => (e as num).toInt()).toList()),
      );
    } catch (_) {}
  }

  Map<String, int> _decodeIntMap(String? raw) {
    if (raw == null) return {};
    try {
      return (jsonDecode(raw) as Map).map(
        (k, v) => MapEntry('$k', (v as num).toInt()),
      );
    } catch (_) {
      return {};
    }
  }

  Future<void> savePrefs() async {
    final p = _prefs;
    if (p == null) return;
    await p.setBool('glassEnabled', glass.enabled);
    await p.setString('sortMode', sortModeName);
    await p.setBool('sortDescending', sortDescending);
    await p.setDouble('glassPercent', glass.percent);
    await p.setStringList('favorites', favorites.toList());
    await p.setStringList('recent', recentIds.take(60).toList());
    await p.setString('playCounts', jsonEncode(playCounts));
    await p.setString('resumeMs', jsonEncode(resumeMs));
    await p.setString(
      'playlists',
      jsonEncode(playlists.map((e) => e.toJson()).toList()),
    );
    await p.setString('savedQueues', jsonEncode(savedQueues));
    await p.setInt('accentIndex', accentIndex);
    await p.setInt('paletteIndex', paletteIndex);
    await p.setString('themeSource', themeSource.prefValue);
    await p.setBool('fadeOnPause', fadeOnPause);
    await p.setDouble('speed', speed);
    await p.setDouble('pitch', pitch);
    await p.setString('playHistory', encodePlayEvents(history));
    await p.setDouble('crossfadeSecs', crossfadeSecs);
    await p.setBool('gapless', gapless);
    await p.setBool('replayGain', replayGain);
    await p.setDouble('preampDb', preampDb);
    await p.setString('lyricsOffsets', jsonEncode(lyricsOffsets));
    await p.setString('editedLyrics', jsonEncode(editedLyrics));
    await p.setString('bookmarks', jsonEncode(bookmarks));
    await p.setStringList('navElements', navElements);
    await p.setBool('adaptiveNav', adaptiveNav);
    await p.setBool('lyricsIntroSeen', lyricsIntroSeen);
    await p.setStringList('homeSections', homeSections.toList());
  }

  // ---------- Library ----------
  Future<void> loadLibrary({bool request = true}) async {
    loadingLibrary = true;
    notifyListeners();
    if (kIsWeb) {
      // Web preview: demo track + a small showcase library so every screen
      // can be rendered/screenshotted. Real scanning happens on Android.
      songs = [demoSong, ..._showcaseSongs];
      permissionGranted = true;
      loadingLibrary = false;
      notifyListeners();
      return;
    }
    try {
      var granted = await _media.invokeMethod<bool>('hasPermission') ?? false;
      if (!granted && request) {
        permissionAsked = true;
        granted = await _media.invokeMethod<bool>('requestPermission') ?? false;
      }
      permissionGranted = granted;
      if (granted) {
        final raw = await _media.invokeListMethod<dynamic>('querySongs') ?? [];
        final found = raw
            .map((e) => Song.fromMap(Map<dynamic, dynamic>.from(e as Map)))
            .where((s) => s.durationMs >= 10000) // hide ringtones/clips
            .toList();
        songs = [demoSong, ...found];
        libraryError = '';
      } else {
        songs = [demoSong];
      }
    } on PlatformException catch (e) {
      libraryError = e.message ?? 'Could not read your music library.';
      songs = [demoSong];
    } catch (_) {
      songs = [demoSong];
    }
    loadingLibrary = false;
    notifyListeners();
  }

  static final _showcaseSongs = <Song>[
    for (var i = 0; i < 8; i++)
      Song(
        id: 'show$i',
        uri: 'asset:assets/demo.mp3',
        path: '/Music/Showcase/track$i.mp3',
        title: [
          'Midnight City Lights',
          'Glass Heart',
          'Neon Rain',
          'Slow Horizon',
          'Paper Moon',
          'Electric Bloom',
          'Quiet Thunder',
          'Golden Hour Drive',
        ][i],
        artist: ['Aria Vale', 'The Glassworks', 'Nilo', 'Sahara Line'][i % 4],
        album: ['Afterglow', 'Liquid', 'Monsoon', 'Daybreak'][i % 4],
        folder: '/Music/Showcase',
        durationMs: 180000 + i * 17000,
        sizeBytes: 5200000 + i * 300000,
        dateAdded: 1700000000 + i * 86400,
      ),
  ];

  Song? byId(String id) {
    for (final s in songs) {
      if (s.id == id) return s;
    }
    return null;
  }

  List<Song> get favoriteSongs =>
      songs.where((s) => favorites.contains(s.id)).toList();
  List<Song> get recentSongs => recentIds.map(byId).whereType<Song>().toList();
  List<Song> get mostPlayed {
    final list = songs.where((s) => (playCounts[s.id] ?? 0) > 0).toList()
      ..sort(
        (a, b) => (playCounts[b.id] ?? 0).compareTo(playCounts[a.id] ?? 0),
      );
    return list.take(30).toList();
  }

  Future<Uint8List?> artwork(Song song) async {
    if (_artCache.containsKey(song.id)) return _artCache[song.id];
    Uint8List? bytes;
    if (!kIsWeb && !song.isDemo) {
      try {
        bytes = await _media.invokeMethod<Uint8List>('artwork', {
          'id': song.id,
          'albumId': song.albumId,
          'uri': song.uri,
        });
      } catch (_) {}
    }
    if (_artCache.length > 220) _artCache.remove(_artCache.keys.first);
    _artCache[song.id] = bytes;
    return bytes;
  }

  // ---------- Playback ----------
  AudioSource _sourceFor(Song s) {
    final item = MediaItem(
      id: s.id,
      title: s.title,
      artist: s.artist,
      album: s.album,
      duration: s.duration,
    );
    if (s.uri.startsWith('asset:')) {
      return AudioSource.asset(s.uri.substring(6), tag: item);
    }
    return AudioSource.uri(Uri.parse(s.uri), tag: item);
  }

  Future<void> playQueue(
    List<Song> list,
    int index, {
    bool resume = false,
  }) async {
    if (list.isEmpty) return;
    queue = List.of(list);
    queueIndex = index.clamp(0, list.length - 1);
    await player.setAudioSources(
      queue.map(_sourceFor).toList(),
      initialIndex: queueIndex,
      initialPosition: resume
          ? Duration(milliseconds: resumeMs[queue[queueIndex].id] ?? 0)
          : Duration.zero,
    );
    await player.setLoopMode(switch (repeat) {
      EchoRepeat.off => LoopMode.off,
      EchoRepeat.all => LoopMode.all,
      EchoRepeat.one => LoopMode.one,
    });
    await player.setShuffleModeEnabled(shuffle);
    await player.setSpeed(speed);
    try {
      await player.setPitch(pitch);
    } catch (_) {}
    _publishQueue();
    _onTrackChanged(countPlay: true);
    await player.play();
    notifyListeners();
  }

  void _publishQueue() {
    if (!_handlerReady) return;
    handler.queue.add(
      queue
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
    final c = current;
    if (c != null) {
      handler.mediaItem.add(
        MediaItem(
          id: c.id,
          title: c.title,
          artist: c.artist,
          album: c.album,
          duration: c.duration,
        ),
      );
    }
  }

  void _onTrackChanged({bool countPlay = false}) {
    final c = current;
    if (c == null) return;
    if (countPlay || player.playing) {
      playCounts[c.id] = (playCounts[c.id] ?? 0) + 1;
      recentIds.remove(c.id);
      recentIds.insert(0, c.id);
      history.add(
        PlayEvent(
          songId: c.id,
          atMs: DateTime.now().millisecondsSinceEpoch,
          listenedMs: 0,
        ),
      );
      if (history.length > 5000) {
        history = history.sublist(history.length - 5000);
      }
    }
    abStart = null;
    abEnd = null;
    _lastPosMs = 0;
    if (_crossfading) {
      _crossfading = false;
      _fadeVolume(baseVolume, over: const Duration(milliseconds: 600));
    }
    _updateWidget();
    _publishQueue();
    refreshArtworkSeed(c);
    loadLyricsFor(c);
    savePrefs();
    notifyListeners();
  }

  Future<void> togglePlay() async {
    if (current == null) {
      if (songs.isNotEmpty) await playQueue(songs, 0);
      return;
    }
    if (player.playing) {
      if (fadeOnPause) await _fadeVolume(0);
      await player.pause();
      await player.setVolume(baseVolume);
    } else {
      if (fadeOnPause) await player.setVolume(0);
      await player.play();
      if (fadeOnPause) await _fadeVolume(baseVolume);
    }
    notifyListeners();
  }

  /// Volume the player returns to after fades. With ReplayGain on, the
  /// preamp is applied here; per-track RG tags are not read from files yet
  /// (MediaStore does not expose them), so this is a fixed normalization
  /// trim rather than true per-track ReplayGain — see README.
  double get baseVolume =>
      replayGain ? gainToVolume(0, preampDb: preampDb) : 1.0;

  Future<void> _fadeVolume(
    double to, {
    Duration over = const Duration(milliseconds: 280),
  }) async {
    final from = player.volume;
    const steps = 12;
    final stepMs = (over.inMilliseconds / steps).round().clamp(10, 1000);
    for (var i = 1; i <= steps; i++) {
      await player.setVolume(from + (to - from) * i / steps);
      await Future<void>.delayed(Duration(milliseconds: stepMs));
    }
  }

  void _onPosition(Duration pos) {
    final c = current;
    if (c == null) return;
    if (pos.inSeconds > 5) resumeMs[c.id] = pos.inMilliseconds;
    // Accumulate actually-listened time into the latest history event.
    final delta = pos.inMilliseconds - _lastPosMs;
    _lastPosMs = pos.inMilliseconds;
    if (player.playing && delta > 0 && delta < 2500 && history.isNotEmpty) {
      final last = history.last;
      if (last.songId == c.id) last.listenedMs += delta;
    }
    // A-B repeat loop.
    if (abStart != null && abEnd != null && pos >= abEnd!) {
      player.seek(abStart);
      return;
    }
    // Crossfade (safe single-player version): fade out over the last
    // [crossfadeSecs] of the track, fade back in on the next track.
    // True two-player overlap would need a second player fighting
    // audio_service's queue; just_audio's queue is already gapless, so
    // this keeps gapless transitions and adds the volume blend.
    if (crossfadeSecs > 0 &&
        player.playing &&
        repeat != EchoRepeat.one &&
        queueIndex + 1 < queue.length) {
      final dur = player.duration ?? c.duration;
      final remain = dur - pos;
      if (!_crossfading &&
          remain > Duration.zero &&
          remain.inMilliseconds <= crossfadeSecs * 1000) {
        _crossfading = true;
        _fadeVolume(0, over: remain);
      }
    }
  }

  void _updateWidget() {
    if (kIsWeb) return;
    final c = current;
    _media
        .invokeMethod('updateWidget', {
          'title': c?.title ?? 'EchoGlass',
          'artist': c?.artist ?? '',
          'playing': player.playing,
        })
        .catchError((_) => null);
  }

  Future<void> next() async {
    await player.seekToNext();
    notifyListeners();
  }

  Future<void> previous() async {
    if (player.position > const Duration(seconds: 3)) {
      await player.seek(Duration.zero);
    } else {
      await player.seekToPrevious();
    }
    notifyListeners();
  }

  Future<void> seekTo(Duration pos) => player.seek(pos);

  Future<void> cycleRepeat() async {
    repeat = EchoRepeat.values[(repeat.index + 1) % 3];
    await player.setLoopMode(switch (repeat) {
      EchoRepeat.off => LoopMode.off,
      EchoRepeat.all => LoopMode.all,
      EchoRepeat.one => LoopMode.one,
    });
    notifyListeners();
  }

  Future<void> toggleShuffle() async {
    shuffle = !shuffle;
    if (shuffle) await player.shuffle();
    await player.setShuffleModeEnabled(shuffle);
    notifyListeners();
  }

  Future<void> setSpeedPitch(double s, double p) async {
    speed = s;
    pitch = p;
    await player.setSpeed(s);
    try {
      await player.setPitch(p);
    } catch (_) {}
    savePrefs();
    notifyListeners();
  }

  void setSleepTimer(Duration? d) {
    _sleepTimer?.cancel();
    _sleepFadeTimer?.cancel();
    sleepEndsAt = d == null ? null : DateTime.now().add(d);
    if (d != null) {
      // Fade the volume out over the final 30 seconds (or the whole
      // timer when it is shorter than that).
      final fadeWindow = d > const Duration(seconds: 30)
          ? const Duration(seconds: 30)
          : d;
      _sleepFadeTimer = Timer(d - fadeWindow, () {
        _fadeVolume(0, over: fadeWindow);
      });
      _sleepTimer = Timer(d, () async {
        await player.pause();
        await player.setVolume(baseVolume);
        sleepEndsAt = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  // Queue editing (drag reorder + swipe remove, Metrolist/PlayerPro style)
  Future<void> moveInQueue(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return;
    final item = queue.removeAt(oldIndex);
    queue.insert(newIndex, item);
    queueIndex = player.currentIndex ?? queueIndex;
    try {
      await player.moveAudioSource(oldIndex, newIndex);
    } catch (_) {}
    _publishQueue();
    notifyListeners();
  }

  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= queue.length) return;
    queue.removeAt(index);
    try {
      await player.removeAudioSourceAt(index);
    } catch (_) {}
    queueIndex = player.currentIndex ?? -1;
    _publishQueue();
    notifyListeners();
  }

  /// Songs still to play after the current one (Auxio queue clarity).
  List<Song> get upNext =>
      queueIndex < 0 ? const [] : queue.skip(queueIndex + 1).toList();

  /// Total playing time left in the up-next tail.
  Duration get upNextRemaining =>
      Duration(milliseconds: upNext.fold(0, (sum, s) => sum + s.durationMs));

  /// Drop everything after the current song, keeping history and the
  /// playing track untouched (Auxio's single-queue clarity).
  Future<void> clearUpNext() async {
    if (queueIndex < 0 || queueIndex + 1 >= queue.length) return;
    final removeFrom = queueIndex + 1;
    final oldLength = queue.length;
    queue.removeRange(removeFrom, oldLength);
    if (playerReady) {
      try {
        await player.removeAudioSourceRange(removeFrom, oldLength);
      } catch (_) {}
    }
    _publishQueue();
    notifyListeners();
  }

  Future<void> playNext(Song song) async {
    if (queue.isEmpty) {
      await playQueue([song], 0);
      return;
    }
    final at = (queueIndex + 1).clamp(0, queue.length);
    queue.insert(at, song);
    try {
      await player.insertAudioSource(at, _sourceFor(song));
    } catch (_) {}
    _publishQueue();
    notifyListeners();
  }

  Future<void> addToQueueEnd(Song song) async {
    if (queue.isEmpty) {
      await playQueue([song], 0);
      return;
    }
    queue.add(song);
    try {
      await player.addAudioSource(_sourceFor(song));
    } catch (_) {}
    _publishQueue();
    notifyListeners();
  }

  // Multiple queues (Musicolet)
  void saveCurrentQueue(String name) {
    if (queue.isEmpty) return;
    savedQueues.removeWhere((q) => q['name'] == name);
    savedQueues.insert(0, {
      'name': name,
      'songIds': queue.map((s) => s.id).toList(),
      'index': queueIndex,
      'positionMs': player.position.inMilliseconds,
    });
    if (savedQueues.length > 5) savedQueues = savedQueues.take(5).toList();
    savePrefs();
    notifyListeners();
  }

  Future<void> restoreQueue(Map<String, dynamic> q) async {
    final list = (q['songIds'] as List? ?? [])
        .map((e) => byId('$e'))
        .whereType<Song>()
        .toList();
    if (list.isEmpty) return;
    final idx = ((q['index'] as num?)?.toInt() ?? 0).clamp(0, list.length - 1);
    await playQueue(list, idx);
    final pos = (q['positionMs'] as num?)?.toInt() ?? 0;
    if (pos > 0) await player.seek(Duration(milliseconds: pos));
  }

  void deleteSavedQueue(String name) {
    savedQueues.removeWhere((q) => q['name'] == name);
    savePrefs();
    notifyListeners();
  }

  // Favorites / playlists
  void toggleFavorite(Song s) {
    favorites.contains(s.id) ? favorites.remove(s.id) : favorites.add(s.id);
    savePrefs();
    notifyListeners();
  }

  void createPlaylist(String name) {
    if (name.trim().isEmpty) return;
    playlists.add(Playlist(name.trim(), []));
    savePrefs();
    notifyListeners();
  }

  void setNavElements(List<String> ids) {
    navElements = sanitizeNavElements(
      ids,
      playlistNames: playlists.map((e) => e.name).toSet(),
    );
    savePrefs();
    notifyListeners();
  }

  void renamePlaylist(Playlist p, String name) {
    final old = p.name;
    p.name = name.trim().isEmpty ? p.name : name.trim();
    navElements = [
      for (final id in navElements)
        id == '$navPlaylistPrefix$old' ? '$navPlaylistPrefix${p.name}' : id,
    ];
    savePrefs();
    notifyListeners();
  }

  /// Booming-inspired playlist identity (v1.1.7): description + cover
  /// colour set, persisted with the playlist. Cover index is clamped
  /// to a real preset (-1 keeps auto-from-name).
  void updatePlaylistIdentity(
    Playlist p, {
    required String description,
    required int coverIndex,
  }) {
    p.description = normalizePlaylistDescription(description);
    p.coverIndex = (coverIndex >= 0 && coverIndex < playlistCoverPresets.length)
        ? coverIndex
        : -1;
    savePrefs();
    notifyListeners();
  }

  void deletePlaylist(Playlist p) {
    playlists.remove(p);
    // A deleted custom-playlist pill element disappears gracefully.
    navElements = sanitizeNavElements(
      navElements,
      playlistNames: playlists.map((e) => e.name).toSet(),
    );
    savePrefs();
    notifyListeners();
  }

  void addToPlaylist(Playlist p, Song s) {
    if (!p.songIds.contains(s.id)) p.songIds.add(s.id);
    savePrefs();
    notifyListeners();
  }

  void removeFromPlaylist(Playlist p, Song s) {
    p.songIds.remove(s.id);
    savePrefs();
    notifyListeners();
  }

  List<Song> playlistSongs(Playlist p) =>
      p.songIds.map(byId).whereType<Song>().toList();

  // ---------- Lyrics ----------
  Future<void> loadLyricsFor(Song song) async {
    lyricsForId = song.id;
    lyrics = null;
    lyricsLoading = true;
    notifyListeners();
    Lyrics? found;
    rawLyricsText = null;
    final edited = editedLyrics[song.id];
    if (edited != null && edited.trim().isNotEmpty) {
      rawLyricsText = edited;
      found = parseLrc(
        edited,
        trackDuration: song.duration,
        source: 'Edited in EchoGlass',
      );
    } else if (song.isDemo) {
      rawLyricsText = demoLyricsLrc;
      found = parseLrc(
        demoLyricsLrc,
        trackDuration: song.duration,
        source: 'Built-in demo lyrics',
      );
    } else if (!kIsWeb) {
      // 1) sidecar .lrc next to the audio file
      try {
        final text = await _media.invokeMethod<String>('sidecarLyrics', {
          'path': song.path,
          'uri': song.uri,
        });
        if (text != null && text.trim().isNotEmpty) {
          rawLyricsText = text;
          found = parseLrc(
            text,
            trackDuration: song.duration,
            source: 'Sidecar .lrc file',
          );
        }
      } catch (_) {}
      // 2) embedded ID3 USLT/SYLT lyrics
      if (found == null) {
        try {
          final text = await _media.invokeMethod<String>('embeddedLyrics', {
            'path': song.path,
            'uri': song.uri,
          });
          if (text != null && text.trim().isNotEmpty) {
            rawLyricsText = text;
            found = parseLrc(
              text,
              trackDuration: song.duration,
              source: 'Embedded lyrics tag',
            );
          }
        } catch (_) {}
      }
      // 3) direct file read fallback
      if (found == null && song.path.isNotEmpty) {
        try {
          final lrcPath = song.path.replaceAll(RegExp(r'\.[^.]+$'), '.lrc');
          final f = File(lrcPath);
          if (await f.exists()) {
            rawLyricsText = await f.readAsString();
            found = parseLrc(
              rawLyricsText!,
              trackDuration: song.duration,
              source: 'Sidecar .lrc file',
            );
          }
        } catch (_) {}
      }
    }
    if (lyricsForId != song.id) return; // track changed meanwhile
    lyrics = found;
    lyricsLoading = false;
    notifyListeners();
  }

  void setPickedLyrics(String text) {
    rawLyricsText = text;
    final c = current;
    lyrics = parseLrc(
      text,
      trackDuration: c?.duration,
      source: 'Picked .lrc file',
    );
    lyricsLoading = false;
    notifyListeners();
  }

  // ---------- Equalizer (Android audiofx, Poweramp/AIMP/Oto style) ----------
  Future<void> _initEq(int sessionId) async {
    if (kIsWeb) return;
    try {
      final r = await _eq.invokeMapMethod<String, dynamic>('init', {
        'sessionId': sessionId,
      });
      if (r == null) return;
      eq.available = r['available'] as bool? ?? false;
      eq.freqsHz = (r['freqsHz'] as List? ?? [])
          .map((e) => (e as num).toInt())
          .toList();
      eq.levelsDb = (r['levelsDb'] as List? ?? [])
          .map((e) => (e as num).toDouble())
          .toList();
      eq.minDb = (r['minDb'] as num?)?.toDouble() ?? -15;
      eq.maxDb = (r['maxDb'] as num?)?.toDouble() ?? 15;
      eq.presets = (r['presets'] as List? ?? []).map((e) => '$e').toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> eqSetEnabled(bool v) async {
    eq.enabled = v;
    try {
      await _eq.invokeMethod('setEnabled', {'enabled': v});
    } catch (_) {}
    notifyListeners();
  }

  Future<void> eqSetBand(int band, double db) async {
    if (band < eq.levelsDb.length) eq.levelsDb[band] = db;
    eq.preset = 'Custom';
    try {
      await _eq.invokeMethod('setBand', {'band': band, 'db': db});
    } catch (_) {}
    notifyListeners();
  }

  Future<void> eqUsePreset(String name) async {
    eq.preset = name;
    try {
      final levels = await _eq.invokeListMethod<dynamic>('usePreset', {
        'name': name,
      });
      if (levels != null) {
        eq.levelsDb = levels.map((e) => (e as num).toDouble()).toList();
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> eqSetBass(double strength) async {
    eq.bass = strength;
    try {
      await _eq.invokeMethod('setBassBoost', {'strength': strength.round()});
    } catch (_) {}
    notifyListeners();
  }

  Future<void> eqSetVirtualizer(double strength) async {
    eq.virtualizer = strength;
    try {
      await _eq.invokeMethod('setVirtualizer', {'strength': strength.round()});
    } catch (_) {}
    notifyListeners();
  }

  Future<void> eqSetLoudness(double mb) async {
    eq.loudnessMb = mb;
    try {
      await _eq.invokeMethod('setLoudness', {'mb': mb.round()});
    } catch (_) {}
    notifyListeners();
  }

  /// Bass/Treble knobs (Poweramp style): tilt the lowest / highest bands.
  Future<void> eqSetTreble(double db) async {
    eq.trebleDb = db;
    if (eq.levelsDb.length >= 2) {
      await eqSetBand(eq.levelsDb.length - 1, db);
      await eqSetBand(eq.levelsDb.length - 2, db * 0.6);
    }
    notifyListeners();
  }

  // ---------- Feature plan: smart playlists, stats, mixes ----------
  List<Song> get smartRecentlyAdded => recentlyAdded(songs);
  List<Song> get smartNeverPlayed => neverPlayed(songs, playCounts);
  List<Song> get smartOnRepeat => onRepeat(songs, history);
  Map<String, List<Song>> get smartByDecade => byDecade(songs);
  Map<String, List<Song>> get smartByGenre => byGenre(songs);
  ListeningStats get stats => computeStats(songs, history, playCounts);
  List<Song> get todaysDailyMix => dailyMix(songs, playCounts, history);
  List<List<Song>> get duplicateGroups => findDuplicates(songs);
  Map<String, int> get storageFolders => storageByFolder(songs);

  Future<void> playDailyMix() async {
    final mix = todaysDailyMix;
    if (mix.isNotEmpty) await playQueue(mix, 0);
  }

  // ---------- Playback settings (crossfade/gapless/ReplayGain) ----------
  void setCrossfade(double secs) {
    crossfadeSecs = secs.clamp(0, 12);
    savePrefs();
    notifyListeners();
  }

  void setGapless(bool v) {
    gapless = v;
    savePrefs();
    notifyListeners();
  }

  Future<void> setReplayGain(bool v, {double? preamp}) async {
    replayGain = v;
    if (preamp != null) preampDb = preamp.clamp(-12, 12);
    await player.setVolume(baseVolume);
    savePrefs();
    notifyListeners();
  }

  // ---------- A-B repeat + bookmarks ----------
  void setAbPoint({required bool isStart}) {
    if (isStart) {
      abStart = player.position;
      if (abEnd != null && abEnd! <= abStart!) abEnd = null;
    } else {
      abEnd = player.position;
      if (abStart != null && abEnd! <= abStart!) abStart = null;
    }
    notifyListeners();
  }

  void clearAb() {
    abStart = null;
    abEnd = null;
    notifyListeners();
  }

  List<int> bookmarksFor(Song s) => List.of(bookmarks[s.id] ?? [])..sort();

  void addBookmark() {
    final c = current;
    if (c == null) return;
    final list = bookmarks.putIfAbsent(c.id, () => []);
    final at = player.position.inMilliseconds;
    if (!list.any((b) => (b - at).abs() < 1000)) list.add(at);
    savePrefs();
    notifyListeners();
  }

  void removeBookmark(Song s, int atMs) {
    bookmarks[s.id]?.remove(atMs);
    savePrefs();
    notifyListeners();
  }

  // ---------- Lyrics offset + editor ----------
  int lyricsOffsetMs(Song? s) => s == null ? 0 : (lyricsOffsets[s.id] ?? 0);

  void setLyricsOffset(int ms) {
    final c = current;
    if (c == null) return;
    lyricsOffsets[c.id] = ms.clamp(-10000, 10000);
    savePrefs();
    notifyListeners();
  }

  /// Save user-edited LRC for the current song (stored locally, the
  /// original file is never modified).
  void saveEditedLyrics(String text) {
    final c = current;
    if (c == null) return;
    editedLyrics[c.id] = text;
    rawLyricsText = text;
    lyrics = parseLrc(
      text,
      trackDuration: c.duration,
      source: 'Edited in EchoGlass',
    );
    savePrefs();
    notifyListeners();
  }

  void clearEditedLyrics() {
    final c = current;
    if (c == null) return;
    editedLyrics.remove(c.id);
    savePrefs();
    loadLyricsFor(c);
  }

  // ---------- M3U import / export ----------
  Future<String?> exportPlaylistM3u(Playlist p) async {
    final list = playlistSongs(p);
    if (list.isEmpty) return null;
    try {
      final ok = await _media.invokeMethod<bool>('saveTextFile', {
        'name': '${p.name}.m3u',
        'content': exportM3u(list, name: p.name),
      });
      return ok == true ? 'Exported ${p.name}.m3u' : null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> importM3uPlaylist() async {
    try {
      final text = await _media.invokeMethod<String>('pickTextFile');
      if (text == null || text.trim().isEmpty) return null;
      final matched = parseM3u(text, songs);
      if (matched.isEmpty) return 'No songs in that file matched your library.';
      var name = 'Imported playlist';
      for (final line in text.split('\n')) {
        if (line.startsWith('#PLAYLIST:')) {
          name = line.substring(10).trim();
          break;
        }
      }
      if (name.isEmpty) name = 'Imported playlist';
      playlists.add(Playlist(name, matched.map((s) => s.id).toList()));
      savePrefs();
      notifyListeners();
      return 'Imported "$name" (${matched.length} songs).';
    } catch (_) {
      return null;
    }
  }

  void markLyricsIntroSeen() {
    if (lyricsIntroSeen) return;
    lyricsIntroSeen = true;
    savePrefs();
    notifyListeners();
  }

  void setHomeSection(String id, bool visible) {
    if (visible) {
      homeSections.add(id);
    } else {
      homeSections.remove(id);
    }
    savePrefs();
    notifyListeners();
  }

  void setAdaptiveNav(bool v) {
    adaptiveNav = v;
    savePrefs();
    notifyListeners();
  }

  void setGlass({bool? enabled, double? percent}) {
    if (enabled != null) glass.setEnabled(enabled);
    if (percent != null) glass.setPercent(percent);
    savePrefs();
    notifyListeners();
  }

  void setAccent(int i) => setPalette(i);

  void setPalette(int i) {
    paletteIndex = i.clamp(0, paletteSeeds.length - 1);
    accentIndex = paletteIndex;
    savePrefs();
    notifyListeners();
  }

  void setThemeSource(ThemeSource source) {
    themeSource = source;
    savePrefs();
    notifyListeners();
    if (source == ThemeSource.wallpaper) refreshWallpaperSeed();
    if (source == ThemeSource.artwork && current != null) {
      refreshArtworkSeed(current!);
    }
  }

  /// Android 12+ Material You: read the system dynamic accent colors via
  /// the media channel. Unavailable (older Android / web / error) leaves
  /// [wallpaperSeed] null and the palette seed takes over.
  Future<void> refreshWallpaperSeed() async {
    if (kIsWeb) return;
    try {
      final raw = await _media.invokeMapMethod<String, dynamic>(
        'dynamicColors',
      );
      final seed = (raw?['seed'] as num?)?.toInt();
      if (seed != null) {
        wallpaperSeed = Color(seed);
        wallpaperAvailable = true;
        notifyListeners();
      }
    } catch (_) {
      // Graceful fallback: palette seed.
    }
  }

  /// Extract the current artwork's dominant color as the theme seed.
  Future<void> refreshArtworkSeed(Song song) async {
    if (themeSource != ThemeSource.artwork) return;
    final bytes = await artwork(song);
    if (bytes == null) return;
    final color = await dominantColorFromImageBytes(bytes);
    if (color != null && current?.id == song.id) {
      artworkSeed = color;
      notifyListeners();
    }
  }
}
