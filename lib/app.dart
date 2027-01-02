import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:just_audio/just_audio.dart' show LoopMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'glass.dart';
import 'motion.dart';
import 'models.dart';
import 'player.dart';
import 'replay_gain.dart';
import 'smart.dart';

/// Reduced-motion: Android "Remove animations" /
/// MediaQuery.disableAnimations must still the morphs,
/// switchers and spinning disc (Pass 17).
Duration motionDuration(BuildContext context, Duration d) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : d;

enum Section {
  home,
  music,
  albums,
  artists,
  playlists,
  folders,
  genres,
  settings,
}

extension SectionX on Section {
  String get label => switch (this) {
    Section.home => 'Orbit',
    Section.music => 'Songs',
    Section.albums => 'Albums',
    Section.artists => 'Artists',
    Section.playlists => 'Lists',
    Section.folders => 'Folders',
    Section.genres => 'Genres',
    Section.settings => 'Studio',
  };
  IconData get icon => switch (this) {
    Section.home => Icons.blur_circular_rounded,
    Section.music => Icons.graphic_eq_rounded,
    Section.albums => Icons.donut_large_rounded,
    Section.artists => Icons.face_retouching_natural_rounded,
    Section.playlists => Icons.layers_rounded,
    Section.folders => Icons.folder_rounded,
    Section.genres => Icons.category_rounded,
    Section.settings => Icons.settings_rounded,
  };
}

/// Appearance (1.0.7, Maximoff greenlit concepts 2-5):
/// Light mode backgrounds: Light Glass, Sunset Vinyl.
/// Dark mode backgrounds: Dark Orbital, Midnight Mono, Aurora.
enum AppearanceMode { system, light, dark }

enum BackgroundVisual {
  darkOrbital,
  midnightMono,
  aurora,
  lightGlass,
  sunsetVinyl,
  amoled,
  solidLight,
}

extension BackgroundVisualX on BackgroundVisual {
  String get label => switch (this) {
    BackgroundVisual.darkOrbital => 'Dark Orbital',
    BackgroundVisual.midnightMono => 'Midnight Mono',
    BackgroundVisual.aurora => 'Aurora',
    BackgroundVisual.lightGlass => 'Light Glass',
    BackgroundVisual.sunsetVinyl => 'Sunset Vinyl',
    BackgroundVisual.amoled => 'AMOLED Black',
    BackgroundVisual.solidLight => 'Solid Light',
  };
  bool get isLight =>
      this == BackgroundVisual.lightGlass ||
      this == BackgroundVisual.sunsetVinyl ||
      this == BackgroundVisual.solidLight;
  bool get isSolid =>
      this == BackgroundVisual.amoled ||
      this == BackgroundVisual.solidLight;
}

const lightBackgrounds = [
  BackgroundVisual.lightGlass,
  BackgroundVisual.sunsetVinyl,
  BackgroundVisual.solidLight,
];
const darkBackgrounds = [
  BackgroundVisual.darkOrbital,
  BackgroundVisual.midnightMono,
  BackgroundVisual.aurora,
  BackgroundVisual.amoled,
];

/// Foreground tokens resolved from the active background, so light
/// mode text/icons are dark everywhere (token sweep, 1.0.7).
class OrbitalTokens extends ThemeExtension<OrbitalTokens> {
  const OrbitalTokens({
    required this.fg,
    required this.sub,
    required this.brightness,
  });
  final Color fg;
  final Color sub;
  final Brightness brightness;
  @override
  OrbitalTokens copyWith({Color? fg, Color? sub, Brightness? brightness}) =>
      OrbitalTokens(
        fg: fg ?? this.fg,
        sub: sub ?? this.sub,
        brightness: brightness ?? this.brightness,
      );
  @override
  OrbitalTokens lerp(OrbitalTokens? o, double t) => o == null
      ? this
      : OrbitalTokens(
          fg: Color.lerp(fg, o.fg, t)!,
          sub: Color.lerp(sub, o.sub, t)!,
          brightness: t < .5 ? brightness : o.brightness,
        );
}

extension OrbitalContext on BuildContext {
  OrbitalTokens get tokens =>
      Theme.of(this).extension<OrbitalTokens>() ??
      const OrbitalTokens(
        fg: Colors.white,
        sub: Colors.white70,
        brightness: Brightness.dark,
      );
  Color get fg => tokens.fg;
  Color get sub => tokens.sub;
  bool get isLight => tokens.brightness == Brightness.light;
}

class AppState extends ChangeNotifier {
  AppState(this.player) {
    // Registered in the constructor, not init(): a headset or
    // widget play press can arrive while init() is still
    // restoring, and it must wait for that restore instead of
    // finding an empty queue and doing nothing.
    player.onEmptyPlay = _playFromEmptyQueue;
    player.onPrepareEmpty = _prepareFromEmptyQueue;
    player.onFirstPlay = () {
      if (_notificationAsked) return;
      _notificationAsked = true;
      requestNotificationPermission();
    };
  }
  final PlayerController player;
  bool _notificationAsked = false;
  bool _initStarted = false;
  bool _emptyPlayInFlight = false;
  final Completer<void> _initDone = Completer<void>();

  Future<void> _playFromEmptyQueue() async {
    if (_emptyPlayInFlight) return;
    _emptyPlayInFlight = true;
    try {
      if (_initStarted && !_initDone.isCompleted) {
        await _initDone.future;
      }
      if (player.queueSongs.isEmpty) await _restoreResume();
      // A paused restore emits no playing change and its
      // resume-save is suppressed while restoring, so without
      // this the widget kept whatever it showed before (often
      // the placeholder). Force + retry: updateHomeWidget
      // swallows channel errors, so a push into a headless /
      // recreating activity is indistinguishable from success.
      _syncWidget(force: true);
      if (player.queueSongs.isNotEmpty) await player.play();
    } finally {
      _emptyPlayInFlight = false;
    }
  }

  Future<void> _prepareFromEmptyQueue() async {
    if (_initStarted && !_initDone.isCompleted) {
      await _initDone.future;
    }
    if (player.queueSongs.isEmpty) await _restoreResume();
    _syncWidget(force: true);
  }

  /// Persist the exact resume point now (app backgrounded /
  /// detached, where the 5-second position tick may not run
  /// again before the process is killed).
  void saveResumeNow() {
    _flushModeSave();
    player.onResumeSave?.call();
    // Last chance before a possible kill: bypass the widget
    // dedupe in case the last push silently failed. No retry
    // timers here — inactive fires for dialogs/shade too.
    _syncWidget(force: true, retry: false);
  }

  @override
  void dispose() {
    _widgetRetryTimer?.cancel();
    _modeSaveTimer?.cancel();
    super.dispose();
  }

  List<Song> _allSongs = [];
  List<Song>? _visibleSongs;
  bool _visibleHideShort = false;

  /// Library as shown everywhere. With [hideShortTracks] on,
  /// call recordings / voice notes under 30s (Poweramp/HiBy
  /// library filter) disappear from every list; the files and
  /// any queue already playing them are untouched.
  List<Song> get songs {
    if (!hideShortTracks) return _allSongs;
    if (_visibleSongs == null || !_visibleHideShort) {
      _visibleHideShort = true;
      // Unknown duration (0) is not a short track: hiding it
      // made whole albums vanish when MediaStore had no
      // duration for them.
      _visibleSongs = _allSongs
          .where(
            (s) =>
                s.durationMs <= 0 || s.duration >= const Duration(seconds: 30),
          )
          .toList();
    }
    return _visibleSongs!;
  }

  set songs(List<Song> v) {
    _allSongs = v;
    _visibleSongs = null;
    _visibleHideShort = false;
  }

  int get hiddenShortCount => _allSongs.length - songs.length;
  bool hideShortTracks = false;
  bool loading = true;
  bool permission = false;
  bool permissionRequested = false;
  double glassIntensity = 0.05;
  AppearanceMode appearanceMode = AppearanceMode.dark;
  BackgroundVisual lightBackground = BackgroundVisual.lightGlass;
  BackgroundVisual darkBackground = BackgroundVisual.darkOrbital;
  BackgroundVisual glassLightBackground = BackgroundVisual.lightGlass;
  BackgroundVisual glassDarkBackground = BackgroundVisual.darkOrbital;
  bool perSongTheming = true;
  Color? fixedAccent; // null = Auto
  Brightness get resolvedBrightness => switch (appearanceMode) {
    AppearanceMode.light => Brightness.light,
    AppearanceMode.dark => Brightness.dark,
    AppearanceMode.system =>
      SchedulerBinding.instance.platformDispatcher.platformBrightness,
  };
  BackgroundVisual get background =>
      resolvedBrightness == Brightness.light ? lightBackground : darkBackground;
  bool get isLight => resolvedBrightness == Brightness.light;
  Color get variantAccent => switch (background) {
    BackgroundVisual.lightGlass => const Color(0xFF2563EB),
    BackgroundVisual.sunsetVinyl => const Color(0xFFEA580C),
    BackgroundVisual.midnightMono => Colors.white,
    BackgroundVisual.aurora => const Color(0xFF2DD4BF),
    BackgroundVisual.darkOrbital => player.seed,
    BackgroundVisual.amoled => const Color(0xFF3B3573),
    BackgroundVisual.solidLight => const Color(0xFF2563EB),
  };

  /// Effective seed: fixed accent wins. Per-song theming drives
  /// Dark Orbital (its backdrop is built from the seed); the four
  /// concept backgrounds keep their own accent family — a pink
  /// song seed turned Midnight Mono pink and fought Sunset/Aurora
  /// (visual pass 3). A fixed accent still wins everywhere.
  Color get seed =>
      fixedAccent ??
      (perSongTheming && background == BackgroundVisual.darkOrbital
          ? player.seed
          : variantAccent);

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  /// Contrast-safe accent: artwork seeds are often pale blue or
  /// yellow, unreadable as text/icons on light glass — and a
  /// fixed HSL lightness clamp is not enough, because yellow at
  /// L=0.32 is far more luminous than blue at L=0.32 (2.3:1 on
  /// white). Walk lightness until the accent truly clears
  /// 4.6:1 against white (light mode) or black (dark mode),
  /// keeping hue. Near-grey seeds stay neutral instead of being
  /// forced to 55% saturation at hue 0 (grey artwork and the
  /// Midnight Mono white accent both came out pink).
  /// The starting clamp is tighter than the white/black target
  /// alone needs (pass 7): accent text/icons sit on backdrop
  /// SHAPES through glass, not on white/black — Sunset's accent
  /// was 2.2:1 on its own orange ring and Aurora's 3.2:1 on its
  /// teal slab. L<=0.24 / L>=0.76 lifts the worst concept-theme
  /// pairing to ~2.7:1+ while keeping the hue family.
  static Color contrastAccent(Color c, bool light) {
    final hsl = HSLColor.fromColor(c);
    final sat = hsl.saturation < 0.08
        ? hsl.saturation
        : hsl.saturation.clamp(0.55, 1.0);
    var lightness = light
        ? hsl.lightness.clamp(0.16, 0.24)
        : hsl.lightness.clamp(0.76, 0.86);
    Color at(double l) =>
        hsl.withSaturation(sat).withLightness(l.clamp(0.0, 1.0)).toColor();
    final against = light ? Colors.white : Colors.black;
    while (_contrast(at(lightness), against) < 4.6 &&
        lightness > 0.02 &&
        lightness < 0.98) {
      lightness += light ? -0.02 : 0.02;
    }
    return at(lightness);
  }

  /// Readable label/icon colour on a filled accent surface.
  /// (ColorScheme.onPrimary is derived from the seed, not from
  /// the contrast-adjusted primary actually painted.)
  static Color onAccent(Color c) =>
      _contrast(Colors.white, c) >= _contrast(Colors.black, c)
      ? Colors.white
      : Colors.black;

  /// Deep version of a seed for glass that must hold a white
  /// icon (play orb, disc centre): a pale-yellow seed lerped
  /// 45% to black still washed the icon out at 2.9:1.
  static Color deepGlassTint(Color c) {
    final hsl = HSLColor.fromColor(c);
    var lightness = hsl.lightness.clamp(0.0, 0.30);
    Color at(double l) => hsl.withLightness(l).toColor();
    while (_contrast(Colors.white, at(lightness)) < 7.0 && lightness > 0.02) {
      lightness -= 0.02;
    }
    return at(lightness);
  }

  Color get accent => contrastAccent(seed, isLight);

  /// Foreground tokens per background. `sub` values are chosen
  /// against the backdrop SHAPES, not just the base colour:
  /// glass is near-clear, so secondary text over a saturated
  /// shape is text on that shape (visual pass 3).
  static OrbitalTokens tokensFor(BackgroundVisual bg) => switch (bg) {
    BackgroundVisual.lightGlass || BackgroundVisual.solidLight => const OrbitalTokens(
      fg: Color(0xFF14202E),
      sub: Color(0xFF46586A),
      brightness: Brightness.light,
    ),
    BackgroundVisual.sunsetVinyl => const OrbitalTokens(
      fg: Color(0xFF2B1408),
      sub: Color(0xFF331809),
      brightness: Brightness.light,
    ),
    BackgroundVisual.aurora => const OrbitalTokens(
      fg: Colors.white,
      sub: Color(0xFFE6FFFA),
      brightness: Brightness.dark,
    ),
    _ => const OrbitalTokens(
      fg: Colors.white,
      sub: Color(0xE6FFFFFF), // white 90% (78% was ~3.8:1 on shapes)
      brightness: Brightness.dark,
    ),
  };
  OrbitalTokens get tokens => tokensFor(background);

  /// Backdrop base colour (scaffold / overscroll / empty states
  /// must match the active background, not a fixed blue-grey).
  static Color baseColorFor(BackgroundVisual bg) => switch (bg) {
    BackgroundVisual.lightGlass => const Color(0xFFEAF0F7),
    BackgroundVisual.solidLight => const Color(0xFFF4F4F6),
    BackgroundVisual.amoled => Colors.black,
    BackgroundVisual.sunsetVinyl => const Color(0xFFFFE8D2),
    BackgroundVisual.midnightMono => const Color(0xFF050506),
    BackgroundVisual.aurora => const Color(0xFF03141A),
    BackgroundVisual.darkOrbital => const Color(0xFF0B0D14),
  };
  Color get baseColor => baseColorFor(background);

  /// Flat sheet/dialog surface, tinted per background (sunset
  /// sheets were blue-white, aurora/mono shared one grey).
  static Color sheetColorFor(BackgroundVisual bg) => switch (bg) {
    BackgroundVisual.lightGlass => const Color(0xFFF4F7FB),
    BackgroundVisual.solidLight => Colors.white,
    BackgroundVisual.amoled => const Color(0xFF101012),
    BackgroundVisual.sunsetVinyl => const Color(0xFFFFF6EA),
    BackgroundVisual.midnightMono => const Color(0xFF101013),
    BackgroundVisual.aurora => const Color(0xFF07231F),
    BackgroundVisual.darkOrbital => const Color(0xFF15171F),
  };
  Color get sheetColor => sheetColorFor(background);

  /// Sections shown on the glass rail (2–5), user-customizable.
  List<Section> pill = [
    Section.home,
    Section.music,
    Section.albums,
    Section.settings,
  ];
  List<Playlist> playlists = [];
  List<SmartPlaylist> smartPlaylists = [];
  List<SavedQueue> savedQueues = [];
  String query = '';

  /// Per-song lyrics timing offset (ms) and user-edited LRC text,
  /// ported from EchoGlass; same preference keys so they carry over.
  Map<String, int> lyricsOffsets = {};
  Map<String, String> editedLyrics = {};
  SharedPreferences? _prefs;

  /// Liquid glass, restored to the 1.0.6 recipe Maximoff
  /// approved (2026-12-31 correction): shader, capture,
  /// tint/frost/lens behaviour exactly as 1.0.6. Themes adapt
  /// AROUND it — only the tint COLOUR follows the active
  /// background family; every parameter is the 1.0.6 value
  /// (tintAmount 0.35, no tint floor). Do not retune.
  Color? get _solidSurface => switch (background) {
    BackgroundVisual.amoled => const Color(0xFF101012),
    BackgroundVisual.solidLight => Colors.white,
    _ => null,
  };
  GlassStyle get glass => _solidSurface != null
      ? GlassStyle(solidColor: _solidSurface)
      : GlassStyle(intensity: glassIntensity, tint: seed, tintAmount: 0.35);

  /// Deep glass (1.0.6 navyGlass params: tintAmount 1.0,
  /// tintStrength 0.8): bottom capsule + player play/pause.
  /// Tint colour follows the theme family so capsule/player
  /// match the app theme; parameters are untouched 1.0.6.
  GlassStyle get navyGlass => _solidSurface != null
      ? GlassStyle(solidColor: background == BackgroundVisual.amoled ? const Color(0xFF1A1A1E) : const Color(0xFF1D4ED8))
      : GlassStyle(
    intensity: glassIntensity,
    tint: switch (background) {
      BackgroundVisual.lightGlass => const Color(0xFF0A1E4A),
      BackgroundVisual.sunsetVinyl => const Color(0xFF6B1E0A),
      BackgroundVisual.midnightMono => const Color(0xFF0A0A0C),
      BackgroundVisual.aurora => const Color(0xFF043B33),
      BackgroundVisual.darkOrbital => const Color(0xFF0A1E4A),
      BackgroundVisual.amoled => const Color(0xFF1A1A1E),
      BackgroundVisual.solidLight => const Color(0xFF1D4ED8),
    },
    tintAmount: 1.0,
    tintStrength: 0.8,
  );

  /// Player play/pause: same deep glass as the capsule
  /// (1.0.6), theme tint colour.
  GlassStyle get playGlass => _solidSurface != null
      ? GlassStyle(
          solidColor: background == BackgroundVisual.amoled
              ? const Color(0xFF3B3573)
              : const Color(0xFF1D4ED8),
        )
      : GlassStyle(
          intensity: glassIntensity,
          tint: navyGlass.tint,
          tintAmount: 1.0,
          tintStrength: 0.55,
          clarity: 1.0,
        );

  /// Navigation rail: plain 1.0.6 glass, no special recipe.
  GlassStyle get railGlass => glass;

  /// Player panels/orbs/dock: plain 1.0.6 glass everywhere.
  /// The scenery behind them (artwork + theme shapes) is
  /// what changed, not the glass.
  GlassStyle get playerGlass => _solidSurface != null
      ? GlassStyle(solidColor: _solidSurface)
      : GlassStyle(
          intensity: glassIntensity,
          tint: seed,
          tintAmount: 0.15,
          clarity: 1.0,
        );

  /// Bottom capsule: deep glass (1.0.6 navyGlass).
  GlassStyle get capsuleGlass => navyGlass;

  /// Frosted sheet glass (1.0.6 _sheetGlass params:
  /// intensity floor 0.72, tintAmount 0.85; tint colour is
  /// the theme seed darkened, light themes lighten instead
  /// so sheet text stays readable — colour, not glass).
  GlassStyle get sheetGlass => _solidSurface != null
      ? GlassStyle(solidColor: _solidSurface)
      : GlassStyle(
    intensity: math.max(glassIntensity, 0.72),
    tint: isLight
        ? Color.lerp(seed, Colors.white, 0.72)!
        : Color.lerp(seed, Colors.black, 0.55)!,
    tintAmount: 0.85,
  );

  // Type-safe pref reads: a value saved by an older build with a
  // different type must never crash launch (migration hardening).
  double? _pd(String k) {
    final v = _prefs?.get(k);
    if (v is! num) return null;
    final d = v.toDouble();
    return d.isFinite ? d : null;
  }

  int? _pi(String k) {
    final d = _pd(k);
    return d?.round().clamp(-(1 << 50), 1 << 50);
  }

  bool? _pb(String k) {
    final v = _prefs?.get(k);
    return v is bool ? v : null;
  }

  String? _ps(String k) {
    final v = _prefs?.get(k);
    return v is String ? v : null;
  }

  List<String>? _pl(String k) {
    final v = _prefs?.get(k);
    return v is List ? v.whereType<String>().toList() : null;
  }

  Future<void> init({List<Song>? demoSongs}) async {
    _initStarted = true;
    try {
      await _init(demoSongs: demoSongs);
    } finally {
      if (!_initDone.isCompleted) _initDone.complete();
    }
  }

  Future<void> _init({List<Song>? demoSongs}) async {
    _prefs = await SharedPreferences.getInstance();
    glassIntensity = (_pd('glass') ?? 0.05).clamp(0.05, 1.0);
    appearanceMode =
        AppearanceMode.values
            .where((e) => e.name == _ps('appearanceMode'))
            .firstOrNull ??
        AppearanceMode.dark;
    lightBackground =
        lightBackgrounds
            .where((e) => e.name == _ps('lightBackground'))
            .firstOrNull ??
        BackgroundVisual.lightGlass;
    darkBackground =
        darkBackgrounds
            .where((e) => e.name == _ps('darkBackground'))
            .firstOrNull ??
        BackgroundVisual.darkOrbital;
    glassLightBackground =
        lightBackgrounds
            .where((e) => e.name == _ps('glassLightBackground') && !e.isSolid)
            .firstOrNull ??
        (lightBackground.isSolid
            ? BackgroundVisual.lightGlass
            : lightBackground);
    glassDarkBackground =
        darkBackgrounds
            .where((e) => e.name == _ps('glassDarkBackground') && !e.isSolid)
            .firstOrNull ??
        (darkBackground.isSolid
            ? BackgroundVisual.darkOrbital
            : darkBackground);
    perSongTheming = _pb('perSongTheming') ?? true;
    hideShortTracks = _pb('hideShortTracks') ?? false;
    final fa = _pi('fixedAccent');
    // Force opaque: a transparent accent is never intended
    // (the picker only produces opaque colours) and would
    // make accent text/icons invisible.
    fixedAccent = fa == null ? null : Color((fa & 0xFFFFFF) | 0xFF000000);
    final pillNames = _pl('pill');
    if (pillNames != null && pillNames.length >= 2) {
      final parsed = pillNames
          .map((n) => Section.values.where((s) => s.name == n).firstOrNull)
          .whereType<Section>()
          .toSet()
          .toList();
      if (parsed.length >= 2) pill = parsed.take(5).toList();
    }
    playlists = Playlist.decodeAll(_ps('playlists'));
    smartPlaylists = SmartPlaylist.decodeAll(_ps('smartPlaylists'));
    savedQueues = SavedQueue.decodeAll(_ps('savedQueues'));
    player.favorites.addAll(
      (_pl('favorites') ?? []).where((e) => e.trim().isNotEmpty).take(100000),
    );
    // Separate guards: one corrupt key must not wipe the other.
    try {
      final lo = jsonDecode(_ps('lyricsOffsets') ?? '{}');
      if (lo is Map) lyricsOffsets = _cleanOffsets(lo);
    } catch (_) {}
    try {
      final el = jsonDecode(_ps('editedLyrics') ?? '{}');
      if (el is Map) editedLyrics = _cleanEditedLyrics(el);
    } catch (_) {}
    try {
      final pc = jsonDecode(_ps('playCounts') ?? '{}');
      if (pc is Map) {
        player.playCounts.addAll({
          for (final e in pc.entries.take(100000))
            if (e.key is String &&
                e.value is num &&
                (e.value as num).isFinite &&
                (e.value as num) > 0)
              e.key as String: (e.value as num).round().clamp(0, 1000000000),
        });
      }
    } catch (_) {}
    player.crossfadeSecs = (_pd('crossfadeSecs') ?? 0).clamp(0, 12);
    player.history.addAll((_pl('history') ?? []).toSet().take(100));
    player.onHistory = () => _prefs?.setStringList('history', player.history);
    player.eqEnabled = _pb('eqEnabled') ?? false;
    final savedPreset = _ps('eqPreset');
    player.eqPreset =
        (savedPreset == 'Custom' || eqPresets.containsKey(savedPreset))
        ? savedPreset!
        : 'Flat';
    player.eqGains = (_pl('eqGains') ?? []).take(64).map((e) {
      final v = double.tryParse(e);
      return (v == null || !v.isFinite) ? 0.0 : v.clamp(-15, 15).toDouble();
    }).toList();
    player.loudnessDb = (_pd('loudnessDb') ?? 0).clamp(0, 10);
    player.replayGainMode =
        ReplayGainMode.values
            .where((m) => m.name == _ps('replayGainMode'))
            .firstOrNull ??
        ReplayGainMode.off;
    player.replayGainPreampDb = (_pd('replayGainPreampDb') ?? 0).clamp(-6, 6);
    player.fadeOnToggle = _pb('fadeOnToggle') ?? false;
    // Shuffle/loop/speed/pitch survive relaunch (every rival
    // remembers them; Orbital reset them each cold start).
    player.shuffle = _pb('shuffle') ?? false;
    player.loop =
        LoopMode.values.where((m) => m.name == _ps('loopMode')).firstOrNull ??
        LoopMode.off;
    player.speed = (_pd('speed') ?? 1.0).clamp(0.25, 4.0);
    player.pitch = (_pd('pitch') ?? 1.0).clamp(0.5, 2.0);
    player.onPlaybackMode = () {
      // Speed/pitch sliders fire this per tick; coalesce the
      // four prefs writes instead of hammering them.
      _modeSaveTimer?.cancel();
      _modeSaveTimer = Timer(const Duration(milliseconds: 400), _flushModeSave);
    };
    if (player.shuffle) player.setShuffle(true);
    if (player.loop != LoopMode.off) {
      player.player.setLoopMode(player.loop);
    }
    if (player.speed != 1.0) player.setSpeed(player.speed);
    if (player.pitch != 1.0) player.setPitch(player.pitch);
    // Apply saved sound settings once effects are live; never
    // block launch on audiofx.
    player.applyEqSettings();
    player.setLoudness(player.loudnessDb);
    player.onPlayCount = () =>
        _prefs?.setString('playCounts', jsonEncode(player.playCounts));
    player.onResumeSave = () {
      // The queue id list can be thousands of entries; rewriting
      // it every 5 seconds of playback was pure prefs churn.
      // Only the index/position change between queue edits.
      if (player.queueVersion != _savedQueueVersion) {
        _savedQueueVersion = player.queueVersion;
        _prefs?.setStringList(
          'resumeQueue',
          player.queueSongs.map((s) => s.id).toList(),
        );
      }
      _prefs?.setInt('resumeIndex', player.currentIndex);
      _prefs?.setInt('resumePosMs', player.resumePositionMs);
      _syncWidget();
    };
    player.playing.listen((_) => _syncWidget());
    if (demoSongs != null) {
      songs = demoSongs;
      permission = true;
      loading = false;
      // No restore is coming, so the placeholder is truthful —
      // but do not force/retry it onto a real home-screen
      // widget from a demo/test harness.
      _restoreSettled = true;
      notifyListeners();
      return;
    }
    permission = await hasAudioPermission();
    if (permission) await rescan();
    await _restoreResume();
    // The playing listener above fires immediately, before the
    // restore, with no current song; the placeholder guard in
    // _syncWidget held that push back. Now push the restored
    // (paused) track — or the placeholder if genuinely empty.
    _syncWidget(force: true);
    loading = false;
    notifyListeners();
  }

  (String, String, bool)? _widgetState;
  DateTime? _widgetPushedAt;
  Timer? _widgetRetryTimer;

  /// True once a resume restore has had its chance to produce
  /// a queue (or proved there is nothing to restore). Until
  /// then a null current song means "not restored yet", not
  /// "nothing to show", and the placeholder must not clobber
  /// the previous session's widget state.
  bool _restoreSettled = false;
  int _savedQueueVersion = -1;
  Timer? _modeSaveTimer;

  void _flushModeSave() {
    _modeSaveTimer?.cancel();
    _modeSaveTimer = null;
    // Before init loads the saved mode, flushing would write
    // defaults over it.
    if (!_initDone.isCompleted) return;
    _prefs?.setBool('shuffle', player.shuffle);
    _prefs?.setString('loopMode', player.loop.name);
    _prefs?.setDouble('speed', player.speed);
    _prefs?.setDouble('pitch', player.pitch);
  }

  /// While playing, re-push the unchanged state this often so
  /// the native `updatedAt` stays fresh: the widget provider
  /// treats a playing state older than its stale threshold
  /// (25 min, OrbitalWidgetProvider) as a dead process and
  /// flips the pause icon back to play. onResumeSave ticks
  /// every 5s of playback, so this heartbeat rides that tick
  /// instead of owning a timer.
  static const _widgetHeartbeat = Duration(minutes: 10);

  (String, String, bool)? _widgetTuple() {
    final song = player.current;
    if (song == null && (!_restoreSettled || player.queueSongs.isNotEmpty)) {
      // Placeholder clobber guard: before the resume restore
      // settles (or while a queue exists but current is
      // momentarily null mid-restore) "Orbital / Tap to open"
      // would erase the previous session's track from the
      // widget, and a paused restore emits nothing that would
      // push the real track back over it.
      return null;
    }
    return (
      song?.title ?? 'Orbital',
      song?.artist ?? 'Tap to open',
      player.player.playing,
    );
  }

  void _pushWidget((String, String, bool) state) {
    _widgetState = state;
    _widgetPushedAt = DateTime.now();
    // Fire-and-forget by design: updateHomeWidget (player.dart)
    // swallows channel errors and reports no success, so the
    // dedupe below can never know a push was lost. The force
    // points (restore / resume / empty-queue) plus the bounded
    // retry are the compensation available from here.
    updateHomeWidget(title: state.$1, artist: state.$2, playing: state.$3);
  }

  /// Bounded blind retry of a forced push: the first push can
  /// land while the activity (and its channel handler) is
  /// being recreated after process death, exactly when the
  /// restore/resume force fires. Two re-pushes, then stop —
  /// the next force point or state change owns it after that.
  void _scheduleWidgetRetry((String, String, bool) state, int remaining) {
    _widgetRetryTimer?.cancel();
    if (remaining <= 0) return;
    _widgetRetryTimer = Timer(
      remaining == 2 ? const Duration(seconds: 1) : const Duration(seconds: 3),
      () {
        final live = _widgetTuple();
        if (live == null) return;
        if (live != state) {
          // Superseded while waiting: push the live state
          // instead of resurrecting the stale one.
          _syncWidget();
          return;
        }
        _pushWidget(state);
        _scheduleWidgetRetry(state, remaining - 1);
      },
    );
  }

  void _syncWidget({bool force = false, bool retry = true}) {
    final next = _widgetTuple();
    if (next == null) return;
    final pushedAt = _widgetPushedAt;
    final heartbeatDue =
        next.$3 &&
        pushedAt != null &&
        DateTime.now().difference(pushedAt) >= _widgetHeartbeat;
    // onResumeSave fires every 5s of playback; only push to the
    // widget when something it shows actually changed, when a
    // force point asks, or when the playing heartbeat is due.
    if (!force && next == _widgetState && !heartbeatDue) return;
    _pushWidget(next);
    if (force && retry) _scheduleWidgetRetry(next, 2);
  }

  /// Resume where you left off: last queue, track and position,
  /// restored paused on launch.
  Future<void> _restoreResume() async {
    final ids = _pl('resumeQueue') ?? [];
    if (ids.isEmpty) {
      // Nothing was saved: the placeholder is truthful.
      _restoreSettled = true;
      return;
    }
    if (_allSongs.isEmpty) {
      // A saved queue exists but the library is unknown (no
      // permission / scan failed): not settled, so the widget
      // keeps showing the saved track instead of the
      // placeholder until a restore can actually run.
      return;
    }
    final byId = {for (final s in _allSongs) s.id: s};
    final savedIndex = _pi('resumeIndex') ?? 0;
    final queue = <Song>[];
    // Index of the saved track in the surviving queue, or of
    // the first survivor after it. The saved position belongs
    // to the saved track only: if that file was deleted, the
    // old code applied its position to whatever song landed at
    // index 0 and resumed mid-song.
    int? index;
    var savedSurvived = false;
    for (var i = 0; i < ids.length; i++) {
      final song = byId[ids[i]];
      if (song == null) continue;
      if (i == savedIndex) {
        index = queue.length;
        savedSurvived = true;
      } else if (i > savedIndex && index == null) {
        index = queue.length;
      }
      queue.add(song);
    }
    if (queue.isEmpty) {
      // Library is known and every saved file is gone: settled
      // empty, the placeholder may replace the stale track.
      _restoreSettled = true;
      return;
    }
    index = (index ?? queue.length - 1).clamp(0, queue.length - 1);
    var pos = savedSurvived
        ? Duration(milliseconds: (_pi('resumePosMs') ?? 0).clamp(0, 1 << 31))
        : Duration.zero;
    final dur = queue[index].duration;
    if (dur > Duration.zero && pos >= dur) pos = Duration.zero;
    await player.restoreQueue(queue, index, pos);
    _restoreSettled = true;
  }

  Future<void> requestAndScan() async {
    permissionRequested = true;
    permission = await requestAudioPermission();
    if (permission) await rescan();
    // The permission dialog round-trip can recreate the
    // activity/handler; re-push the widget state past the
    // dedupe (placeholder still guarded until restore settles).
    _syncWidget(force: true);
    notifyListeners();
  }

  bool _rescanning = false;
  DateTime? _lastRescan;

  /// Rescan with in-flight guard; a channel failure keeps the
  /// current library instead of blanking it.
  Future<void> rescan() async {
    if (_rescanning) return;
    _rescanning = true;
    try {
      permission = await hasAudioPermission();
      if (!permission) {
        // Keep the library in memory; the permission card
        // shows instead of an empty library.
        notifyListeners();
        return;
      }
      songs = await queryLibrary();
      _lastRescan = DateTime.now();
    } catch (_) {
      // Keep existing songs; next resume/manual rescan retries.
    } finally {
      _rescanning = false;
    }
    notifyListeners();
  }

  /// On app resume: pick up new downloads / permission granted
  /// in system Settings, throttled to once a minute.
  Future<void> onResumed() async {
    // Every resume, before any early return below: the widget
    // may hold a state whose push was lost while the activity
    // was destroyed/recreated, and the dedupe would otherwise
    // suppress re-sending the identical state forever.
    _syncWidget(force: true);
    final hadPermission = permission;
    permission = await hasAudioPermission();
    if (!permission) {
      if (hadPermission) notifyListeners();
      return;
    }
    if (!hadPermission) {
      await rescan();
      return;
    }
    final last = _lastRescan;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 1)) {
      return;
    }
    await rescan();
  }

  void setGlass(double v) {
    glassIntensity = v.isFinite ? v.clamp(0.05, 1.0) : 0.05;
    _prefs?.setDouble('glass', glassIntensity);
    notifyListeners();
  }

  void setAppearanceMode(AppearanceMode m) {
    appearanceMode = m;
    _prefs?.setString('appearanceMode', m.name);
    notifyListeners();
  }

  void setBackground(BackgroundVisual b) {
    if (!b.isSolid) {
      if (b.isLight) {
        glassLightBackground = b;
        _prefs?.setString('glassLightBackground', b.name);
      } else {
        glassDarkBackground = b;
        _prefs?.setString('glassDarkBackground', b.name);
      }
    }
    if (b.isLight) {
      lightBackground = b;
      _prefs?.setString('lightBackground', b.name);
    } else {
      darkBackground = b;
      _prefs?.setString('darkBackground', b.name);
    }
    notifyListeners();
  }

  /// Appearance top level (Maximoff): Light (solid), Dark
  /// (AMOLED black solid), Liquid Glass (variants expand).
  void selectSolidLight() {
    appearanceMode = AppearanceMode.light;
    lightBackground = BackgroundVisual.solidLight;
    _prefs?.setString('appearanceMode', appearanceMode.name);
    _prefs?.setString('lightBackground', lightBackground.name);
    notifyListeners();
  }

  void selectAmoled() {
    appearanceMode = AppearanceMode.dark;
    darkBackground = BackgroundVisual.amoled;
    _prefs?.setString('appearanceMode', appearanceMode.name);
    _prefs?.setString('darkBackground', darkBackground.name);
    notifyListeners();
  }

  void selectLiquidGlass() {
    if (!background.isSolid) return;
    if (isLight) {
      lightBackground = glassLightBackground;
      _prefs?.setString('lightBackground', lightBackground.name);
    } else {
      darkBackground = glassDarkBackground;
      _prefs?.setString('darkBackground', darkBackground.name);
    }
    notifyListeners();
  }

  void selectLiquidVariant(BackgroundVisual b) {
    assert(!b.isSolid);
    appearanceMode = b.isLight ? AppearanceMode.light : AppearanceMode.dark;
    if (b.isLight) {
      lightBackground = b;
      glassLightBackground = b;
      _prefs?.setString('lightBackground', b.name);
      _prefs?.setString('glassLightBackground', b.name);
    } else {
      darkBackground = b;
      glassDarkBackground = b;
      _prefs?.setString('darkBackground', b.name);
      _prefs?.setString('glassDarkBackground', b.name);
    }
    _prefs?.setString('appearanceMode', appearanceMode.name);
    notifyListeners();
  }

  void setPerSongTheming(bool v) {
    perSongTheming = v;
    _prefs?.setBool('perSongTheming', v);
    notifyListeners();
  }

  void setFixedAccent(Color? c) {
    fixedAccent = c;
    if (c == null) {
      _prefs?.remove('fixedAccent');
    } else {
      _prefs?.setInt('fixedAccent', c.toARGB32());
    }
    notifyListeners();
  }

  void setPill(List<Section> p) {
    // Rail invariant (2-5 unique) enforced here, not just in
    // the settings UI: an empty rail crashes the shell build.
    final cleaned = p.toSet().take(5).toList();
    if (cleaned.length < 2) return;
    pill = cleaned;
    _prefs?.setStringList('pill', cleaned.map((s) => s.name).toList());
    notifyListeners();
  }

  void savePlaylists() {
    _prefs?.setString('playlists', Playlist.encodeAll(playlists));
    notifyListeners();
  }

  void saveSmartPlaylists() {
    _prefs?.setString(
      'smartPlaylists',
      SmartPlaylist.encodeAll(smartPlaylists),
    );
    notifyListeners();
  }

  void saveSavedQueues() {
    _prefs?.setString('savedQueues', SavedQueue.encodeAll(savedQueues));
    notifyListeners();
  }

  /// Snapshot the live queue (songs + index + position) by name.
  /// Same name overwrites, so re-saving updates in place.
  bool saveCurrentQueue(String name) {
    final queue = player.queueSongs;
    final trimmed = name.trim();
    if (queue.isEmpty || trimmed.isEmpty) return false;
    final snapshot = SavedQueue(
      name: trimmed,
      songIds: queue.map((s) => s.id).toList(),
      index: player.currentIndex.clamp(0, queue.length - 1),
      // resumePositionMs, not the raw platform position: right
      // after a track change the platform can still report the
      // previous track's end against the new index.
      positionMs: player.resumePositionMs.clamp(0, 1 << 31),
      savedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final existing = savedQueues.indexWhere(
      (q) => q.name.toLowerCase() == trimmed.toLowerCase(),
    );
    if (existing >= 0) {
      savedQueues[existing] = snapshot;
    } else {
      savedQueues.insert(0, snapshot);
    }
    saveSavedQueues();
    return true;
  }

  /// Restore a saved queue paused at its saved index/position.
  /// Songs deleted from the library since saving are skipped and
  /// the index is re-anchored to the saved track when possible.
  Future<bool> restoreSavedQueue(SavedQueue saved) async {
    final byId = {for (final s in _allSongs) s.id: s};
    final queue = <Song>[];
    // Same anchoring as resume restore: the saved position
    // belongs to the saved track only. If that file was
    // deleted, land on the first survivor after it at 0:00
    // instead of applying its position to whatever song
    // landed at index 0.
    int? index;
    var savedSurvived = false;
    for (var i = 0; i < saved.songIds.length; i++) {
      final song = byId[saved.songIds[i]];
      if (song == null) continue;
      if (i == saved.index) {
        index = queue.length;
        savedSurvived = true;
      } else if (i > saved.index && index == null) {
        index = queue.length;
      }
      queue.add(song);
    }
    if (queue.isEmpty) return false;
    index = (index ?? queue.length - 1).clamp(0, queue.length - 1);
    var pos = savedSurvived
        ? Duration(milliseconds: saved.positionMs.clamp(0, 1 << 31))
        : Duration.zero;
    final dur = queue[index].duration;
    if (dur > Duration.zero && pos >= dur) pos = Duration.zero;
    await player.restoreQueue(queue, index, pos);
    // Paused restore: no playing change and resume-save is
    // suppressed while restoring, so force the widget sync.
    _restoreSettled = true;
    _syncWidget(force: true);
    notifyListeners();
    return true;
  }

  void setHideShortTracks(bool v) {
    hideShortTracks = v;
    _visibleSongs = null;
    _visibleHideShort = false;
    _prefs?.setBool('hideShortTracks', v);
    notifyListeners();
  }

  /// Full Orbital backup (Poweramp/HiBy staple): settings,
  /// playlists, smart playlists, saved queues, favorites,
  /// lyrics edits/offsets, play counts and history as one JSON
  /// file the user keeps. No music files, nothing leaves the
  /// device except where the user saves it.
  String exportBackup() {
    // jsonEncode throws on NaN/Infinity; a backup must never
    // fail to export because a field was set out of band.
    double fin(double v, double fallback) => v.isFinite ? v : fallback;
    return jsonEncode({
      'app': 'Orbital',
      'backupVersion': 1,
      'glass': fin(glassIntensity, 0.05),
      'appearanceMode': appearanceMode.name,
      'lightBackground': lightBackground.name,
      'darkBackground': darkBackground.name,
      'glassLightBackground': glassLightBackground.name,
      'glassDarkBackground': glassDarkBackground.name,
      'perSongTheming': perSongTheming,
      'hideShortTracks': hideShortTracks,
      'fixedAccent': fixedAccent?.toARGB32(),
      'pill': pill.map((s) => s.name).toList(),
      'playlists': Playlist.encodeAll(playlists),
      'smartPlaylists': SmartPlaylist.encodeAll(smartPlaylists),
      'savedQueues': SavedQueue.encodeAll(savedQueues),
      'favorites': player.favorites.toList(),
      'lyricsOffsets': lyricsOffsets,
      'editedLyrics': editedLyrics,
      'playCounts': player.playCounts,
      'history': player.history,
      'crossfadeSecs': fin(player.crossfadeSecs, 0),
      'eqEnabled': player.eqEnabled,
      'eqPreset': player.eqPreset,
      'eqGains': player.eqGains.map((g) => fin(g, 0)).toList(),
      'loudnessDb': fin(player.loudnessDb, 0),
      'replayGainMode': player.replayGainMode.name,
      'replayGainPreampDb': fin(player.replayGainPreampDb, 0),
      'fadeOnToggle': player.fadeOnToggle,
      'shuffle': player.shuffle,
      'loopMode': player.loop.name,
      'speed': fin(player.speed, 1),
      'pitch': fin(player.pitch, 1),
    });
  }

  /// Restore an [exportBackup] file. Returns false (changing
  /// nothing) when the text is not an Orbital backup. Every
  /// field is type-checked and clamped like launch migration,
  /// so a hand-edited or corrupt backup cannot crash the app.
  bool importBackup(String text) {
    Object? decoded;
    try {
      // A backup re-saved by a Windows editor carries a BOM;
      // jsonDecode rejects it outright.
      var body = text.trimLeft();
      while (body.startsWith('\uFEFF')) {
        body = body.substring(1).trimLeft();
      }
      decoded = jsonDecode(body);
    } catch (_) {
      return false;
    }
    if (decoded is! Map || decoded['app'] != 'Orbital') return false;
    final m = decoded;
    double? num_(String k) {
      final v = m[k];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    bool? bool_(String k) => m[k] is bool ? m[k] as bool : null;
    String? str_(String k) => m[k] is String ? m[k] as String : null;
    // Numeric ids coerce like Song.fromMap (hand-edited backup).
    List<String> strs_(String k) => m[k] is List
        ? (m[k] as List)
              .map(
                (e) => e is String
                    ? e.trim()
                    : (e is num && e.isFinite ? e.round().toString() : ''),
              )
              .where((e) => e.isNotEmpty)
              .take(100000)
              .toList()
        : [];
    glassIntensity = (num_('glass') ?? glassIntensity).clamp(0.05, 1.0);
    appearanceMode =
        AppearanceMode.values
            .where((e) => e.name == str_('appearanceMode'))
            .firstOrNull ??
        appearanceMode;
    lightBackground =
        lightBackgrounds
            .where((e) => e.name == str_('lightBackground'))
            .firstOrNull ??
        lightBackground;
    darkBackground =
        darkBackgrounds
            .where((e) => e.name == str_('darkBackground'))
            .firstOrNull ??
        darkBackground;
    glassLightBackground =
        lightBackgrounds
            .where((e) => e.name == str_('glassLightBackground') && !e.isSolid)
            .firstOrNull ??
        (lightBackground.isSolid
            ? BackgroundVisual.lightGlass
            : lightBackground);
    glassDarkBackground =
        darkBackgrounds
            .where((e) => e.name == str_('glassDarkBackground') && !e.isSolid)
            .firstOrNull ??
        (darkBackground.isSolid
            ? BackgroundVisual.darkOrbital
            : darkBackground);
    perSongTheming = bool_('perSongTheming') ?? perSongTheming;
    hideShortTracks = bool_('hideShortTracks') ?? hideShortTracks;
    _visibleSongs = null;
    _visibleHideShort = false;
    final fa = num_('fixedAccent');
    fixedAccent = m.containsKey('fixedAccent')
        ? (fa == null ? null : Color((fa.round() & 0xFFFFFF) | 0xFF000000))
        : fixedAccent;
    final pillNames = strs_('pill');
    if (pillNames.length >= 2) {
      final parsed = pillNames
          .map((n) => Section.values.where((s) => s.name == n).firstOrNull)
          .whereType<Section>()
          .toSet()
          .toList();
      if (parsed.length >= 2) pill = parsed.take(5).toList();
    }
    // Export double-encodes these as JSON strings; a hand-edited
    // or future backup may carry them as plain JSON lists.
    // Accept both instead of silently keeping the old lists.
    List<T>? listField<T>(String k, List<T> Function(String?) decode) {
      final v = m[k];
      if (v is String) return decode(v);
      if (v is List) {
        try {
          return decode(jsonEncode(v));
        } catch (_) {
          return null;
        }
      }
      return null;
    }

    final newPlaylists = listField('playlists', Playlist.decodeAll);
    if (newPlaylists != null) playlists = newPlaylists;
    final newSmart = listField('smartPlaylists', SmartPlaylist.decodeAll);
    if (newSmart != null) smartPlaylists = newSmart;
    final newQueues = listField('savedQueues', SavedQueue.decodeAll);
    if (newQueues != null) savedQueues = newQueues;
    if (m['favorites'] is List) {
      player.favorites
        ..clear()
        ..addAll(strs_('favorites'));
    }
    if (m['lyricsOffsets'] is Map) {
      lyricsOffsets = _cleanOffsets(m['lyricsOffsets'] as Map);
    }
    if (m['editedLyrics'] is Map) {
      editedLyrics = _cleanEditedLyrics(m['editedLyrics'] as Map);
    }
    if (m['playCounts'] is Map) {
      player.playCounts
        ..clear()
        ..addAll({
          for (final e in (m['playCounts'] as Map).entries.take(100000))
            if (e.key is String &&
                e.value is num &&
                (e.value as num).isFinite &&
                (e.value as num) > 0)
              e.key as String: (e.value as num).round().clamp(0, 1000000000),
        });
    }
    if (m['history'] is List) {
      player.history
        ..clear()
        ..addAll(strs_('history').toSet().take(100));
    }
    player.crossfadeSecs = (num_('crossfadeSecs') ?? player.crossfadeSecs)
        .clamp(0, 12);
    player.eqEnabled = bool_('eqEnabled') ?? player.eqEnabled;
    final preset = str_('eqPreset');
    if (preset == 'Custom' || eqPresets.containsKey(preset)) {
      player.eqPreset = preset!;
    }
    if (m['eqGains'] is List) {
      player.eqGains = (m['eqGains'] as List).take(64).map((e) {
        return e is num && e.isFinite
            ? e.toDouble().clamp(-15.0, 15.0).toDouble()
            : 0.0;
      }).toList();
    }
    player.loudnessDb = (num_('loudnessDb') ?? player.loudnessDb).clamp(0, 10);
    player.replayGainMode =
        ReplayGainMode.values
            .where((e) => e.name == str_('replayGainMode'))
            .firstOrNull ??
        player.replayGainMode;
    player.replayGainPreampDb =
        (num_('replayGainPreampDb') ?? player.replayGainPreampDb).clamp(-6, 6);
    player.fadeOnToggle = bool_('fadeOnToggle') ?? player.fadeOnToggle;
    player.shuffle = bool_('shuffle') ?? player.shuffle;
    player.loop =
        LoopMode.values.where((e) => e.name == str_('loopMode')).firstOrNull ??
        player.loop;
    player.speed = (num_('speed') ?? player.speed).clamp(0.25, 4.0);
    player.pitch = (num_('pitch') ?? player.pitch).clamp(0.5, 2.0);
    player.onPlaybackMode?.call();
    player.setShuffle(player.shuffle);
    player.player.setLoopMode(player.loop);
    player.setSpeed(player.speed);
    player.setPitch(player.pitch);
    // Persist everything restored, then apply live sound.
    _prefs?.setDouble('glass', glassIntensity);
    _prefs?.setString('appearanceMode', appearanceMode.name);
    _prefs?.setString('lightBackground', lightBackground.name);
    _prefs?.setString('darkBackground', darkBackground.name);
    _prefs?.setString('glassLightBackground', glassLightBackground.name);
    _prefs?.setString('glassDarkBackground', glassDarkBackground.name);
    _prefs?.setBool('perSongTheming', perSongTheming);
    _prefs?.setBool('hideShortTracks', hideShortTracks);
    if (fixedAccent == null) {
      _prefs?.remove('fixedAccent');
    } else {
      _prefs?.setInt('fixedAccent', fixedAccent!.toARGB32());
    }
    _prefs?.setStringList('pill', pill.map((s) => s.name).toList());
    _prefs?.setString('lyricsOffsets', jsonEncode(lyricsOffsets));
    _prefs?.setString('editedLyrics', jsonEncode(editedLyrics));
    _prefs?.setString('playCounts', jsonEncode(player.playCounts));
    _prefs?.setStringList('history', player.history);
    _prefs?.setDouble('crossfadeSecs', player.crossfadeSecs);
    savePlaylists();
    saveSmartPlaylists();
    saveSavedQueues();
    saveFavorites();
    saveSound();
    player.applyEqSettings();
    player.setLoudness(player.loudnessDb);
    if (player.current != null) {
      player.setReplayGain(
        player.replayGainMode,
        preampDb: player.replayGainPreampDb,
      );
    }
    notifyListeners();
    return true;
  }

  void setCrossfade(double secs) {
    player.setCrossfade(secs);
    _prefs?.setDouble('crossfadeSecs', player.crossfadeSecs);
    notifyListeners();
  }

  void saveSound() {
    _prefs?.setBool('eqEnabled', player.eqEnabled);
    _prefs?.setString('eqPreset', player.eqPreset);
    _prefs?.setStringList(
      'eqGains',
      player.eqGains.map((e) => e.toString()).toList(),
    );
    _prefs?.setDouble('loudnessDb', player.loudnessDb);
    _prefs?.setString('replayGainMode', player.replayGainMode.name);
    _prefs?.setDouble('replayGainPreampDb', player.replayGainPreampDb);
    _prefs?.setBool('fadeOnToggle', player.fadeOnToggle);
    notifyListeners();
  }

  void saveFavorites() {
    _prefs?.setStringList('favorites', player.favorites.toList());
  }

  /// Stored edited-lyrics bound per song. A real LRC is a few
  /// KB; a picked 4MB file must not land whole in prefs.
  static const maxEditedLyricsChars = 512 * 1024;

  static Map<String, int> _cleanOffsets(Map<dynamic, dynamic> m) => {
    for (final e in m.entries.take(100000))
      if (e.key is String && e.value is num && (e.value as num).isFinite)
        e.key as String: (e.value as num).round().clamp(-10000, 10000),
  };

  static Map<String, String> _cleanEditedLyrics(Map<dynamic, dynamic> m) => {
    for (final e in m.entries.take(10000))
      if (e.key is String &&
          e.value is String &&
          (e.value as String).trim().isNotEmpty)
        e.key as String: truncateSafe(e.value as String, maxEditedLyricsChars),
  };

  int lyricsOffsetMs(Song? s) => s == null ? 0 : (lyricsOffsets[s.id] ?? 0);

  void setLyricsOffset(Song s, int ms) {
    lyricsOffsets[s.id] = ms.clamp(-10000, 10000);
    _prefs?.setString('lyricsOffsets', jsonEncode(lyricsOffsets));
    notifyListeners();
  }

  void saveEditedLyrics(Song s, String text) {
    editedLyrics[s.id] = truncateSafe(text, maxEditedLyricsChars);
    _prefs?.setString('editedLyrics', jsonEncode(editedLyrics));
    notifyListeners();
  }

  void clearEditedLyrics(Song s) {
    editedLyrics.remove(s.id);
    _prefs?.setString('editedLyrics', jsonEncode(editedLyrics));
    notifyListeners();
  }

  // Large-library caches: search/group/byId ran on every build
  // (every notifyListeners, every keystroke). Keyed on the songs
  // list identity — rescan replaces the list, invalidating all.
  List<Song>? _cacheSongs;
  String? _cacheQuery;
  List<Song>? _cacheFiltered;
  Map<String, Song>? _cacheById;
  final _cacheGroups = <String, Map<String, List<Song>>>{};

  void _checkCache() {
    if (!identical(_cacheSongs, songs)) {
      _cacheSongs = songs;
      _cacheQuery = null;
      _cacheFiltered = null;
      _cacheById = null;
      _cacheGroups.clear();
    }
  }

  List<Song> get filtered {
    _checkCache();
    if (_cacheFiltered == null || _cacheQuery != query) {
      _cacheQuery = query;
      _cacheFiltered = searchSongs(songs, query);
    }
    return _cacheFiltered!;
  }

  Map<String, Song> get byId {
    _checkCache();
    return _cacheById ??= {for (final s in songs) s.id: s};
  }

  Map<String, List<Song>> groupBy(
    String Function(Song) key, {
    String cacheKey = '',
  }) {
    _checkCache();
    if (cacheKey.isNotEmpty) {
      final hit = _cacheGroups[cacheKey];
      if (hit != null) return hit;
    }
    final map = <String, List<Song>>{};
    for (final s in songs) {
      map.putIfAbsent(key(s), () => []).add(s);
    }
    if (cacheKey.isNotEmpty) _cacheGroups[cacheKey] = map;
    return map;
  }

  /// Like [groupBy] for multi-valued identity (a song with
  /// genre "Rock; Pop" belongs to both genre groups).
  Map<String, List<Song>> groupByMany(
    List<String> Function(Song) keys, {
    String cacheKey = '',
  }) {
    _checkCache();
    if (cacheKey.isNotEmpty) {
      final hit = _cacheGroups[cacheKey];
      if (hit != null) return hit;
    }
    final map = <String, List<Song>>{};
    for (final s in songs) {
      for (final k in keys(s)) {
        map.putIfAbsent(k, () => []).add(s);
      }
    }
    if (cacheKey.isNotEmpty) _cacheGroups[cacheKey] = map;
    return map;
  }
}

/// Living backdrop (1.0.14): concentric rings + discs + giant
/// word morphing with each song's artwork seed — and now MOVING.
/// Maximoff's diagnosis: the background was a solid wallpaper,
/// same on home/songs/settings, nothing for the glass to
/// interact with, already known how it would look. So shapes
/// drift on individual orbits, satellite dots circle the rings,
/// a light sweep crosses periodically, scenery composition
/// changes per section, scroll shifts it, touch lights it, and
/// playing makes it breathe while paused settles. The captured
/// texture refreshes throttled (GlassBackdrop.living) so glass
/// refracts the motion. Solid themes stay still and calm.
class OrbitalBackdrop extends StatefulWidget {
  const OrbitalBackdrop({
    super.key,
    required this.seed,
    this.word = '',
    this.visual = BackgroundVisual.darkOrbital,
    this.section,
    this.playing = false,
  });
  final Color seed;
  final String word;
  final BackgroundVisual visual;

  /// Scenery composition per section; null = player/generic.
  final Section? section;
  final bool playing;

  bool get living => !visual.isSolid;

  static List<Color> shapeColors(BackgroundVisual bg) =>
      _OrbitalBackdropState.shapeColors(bg);
  static List<Color> swatchColors(BackgroundVisual bg) =>
      _OrbitalBackdropState.swatchColors(bg);
  static List<Color> darkOrbitalShapes(Color seed) =>
      _OrbitalBackdropState.darkOrbitalShapes(seed);

  @override
  State<OrbitalBackdrop> createState() => _OrbitalBackdropState();
}

class _OrbitalBackdropState extends State<OrbitalBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 48),
  )..addListener(_onPhaseTick);

  /// Quantized phase (~20fps): scenery rebuilds at 20fps, not
  /// display rate — motion stays smooth at this drift speed
  /// and the frame budget goes to scrolling/springs (1.0.15).
  final ValueNotifier<double> _phaseQ = ValueNotifier(0);
  void _onPhaseTick() {
    final q = (_phase.value * 960).floor() / 960;
    if (q != _phaseQ.value) _phaseQ.value = q;
  }

  Color get seed => widget.seed;
  String get word => widget.word;
  BackgroundVisual get visual => widget.visual;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPhase();
  }

  @override
  void didUpdateWidget(OrbitalBackdrop old) {
    super.didUpdateWidget(old);
    _syncPhase();
  }

  void _syncPhase() {
    final shouldRun =
        widget.living &&
        TickerMode.of(context) &&
        !MediaQuery.disableAnimationsOf(context);
    if (shouldRun && !_phase.isAnimating) {
      _phase.repeat();
    } else if (!shouldRun && _phase.isAnimating) {
      _phase.stop();
    }
  }

  @override
  void dispose() {
    _phase.removeListener(_onPhaseTick);
    _phase.dispose();
    _phaseQ.dispose();
    super.dispose();
  }

  /// Per-shape drift: each shape orbits its home position on
  /// its own period/phase, so edges crossing glass never sit
  /// still. [amp] scales with playing (breathe) vs paused.
  Offset _drift(int i, double phase, double amp) {
    final a = 2 * math.pi * (phase * (1 + (i % 3)) + i * 0.37);
    final r = (4 + (i % 4) * 2.5) * amp;
    return Offset(math.cos(a) * r, math.sin(a * 0.9) * r * 0.8);
  }

  double _pulse(int i, double phase, double amp) =>
      1 + 0.014 * amp * math.sin(2 * math.pi * phase * 10 + i * 1.7);

  Widget _livingWrap(Widget scene, double phase, double amp) {
    final glass = GlassBackdrop.of(context);
    // Section composition: scenery focal point/tilt differs per
    // section and springs between them on navigation.
    final (dx, dy, rot) = switch (widget.section) {
      Section.home => (0.0, 0.0, 0.0),
      Section.music => (-16.0, 10.0, -0.02),
      Section.albums => (14.0, -8.0, 0.018),
      Section.artists => (-10.0, -14.0, 0.025),
      Section.playlists => (12.0, 14.0, -0.025),
      Section.folders => (-18.0, -4.0, 0.014),
      Section.genres => (8.0, 6.0, -0.016),
      Section.settings => (0.0, 18.0, 0.0),
      null => (0.0, -6.0, 0.0),
    };
    Widget composed = ButterSpring(
      target: dx,
      spring: Butter.settle,
      builder: (_, vx, child) => ButterSpring(
        target: dy,
        spring: Butter.settle,
        builder: (_, vy, child2) => ButterSpring(
          target: rot,
          spring: Butter.settle,
          builder: (_, vr, child3) => Transform.translate(
            offset: Offset(vx, vy),
            child: Transform.rotate(angle: vr, child: child3),
          ),
          child: child2,
        ),
        child: child,
      ),
      child: scene,
    );
    if (glass != null && widget.living) {
      composed = ValueListenableBuilder<double>(
        valueListenable: glass.scrollPixels,
        builder: (_, px, child) => Transform.translate(
          // Scroll-linked parallax: smooth cyclic shift, so
          // refraction under rail/capsule changes as you scroll.
          offset: Offset(
            math.cos(px / 420) * 7 - 7,
            math.sin(px / 300) * 16,
          ),
          child: child,
        ),
        child: composed,
      );
    }
    // Full-bleed base + overscanned scene (1.0.15): section
    // offsets/rotation/scroll parallax can never expose black
    // corners — the base fills edge-to-edge and the scene is
    // scaled past every edge before it moves.
    final base = visual == BackgroundVisual.darkOrbital
        ? darkOrbitalShapes(seed).first
        : shapeColors(visual).first;
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        Positioned.fill(child: ColoredBox(color: base)),
        Positioned.fill(
          child: Transform.scale(scale: 1.14, child: composed),
        ),
        if (widget.living) ...[
          _sectionExtras(phase, amp),
          _lightSweep(phase),
          if (glass != null)
            ValueListenableBuilder<(Offset, double)>(
              valueListenable: glass.touchLight,
              builder: (_, v, _) => v.$2 == 0
                  ? const SizedBox.shrink()
                  : Positioned(
                      left: v.$1.dx - 150,
                      top: v.$1.dy - 150,
                      child: IgnorePointer(
                        child: Container(
                          width: 300,
                          height: 300,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                Colors.white.withValues(alpha: 0.20),
                                Colors.white.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
        ],
      ],
    );
  }

  /// Exciting elements per section, deliberately crossing the
  /// rail (right edge) and capsule (bottom) glass zones.
  Widget _sectionExtras(double phase, double amp) {
    final palette = visual == BackgroundVisual.darkOrbital
        ? OrbitalBackdrop.darkOrbitalShapes(seed)
        : OrbitalBackdrop.shapeColors(visual);
    Color c(int i) => palette[i % palette.length].withValues(alpha: 0.52);
    final size = MediaQuery.sizeOf(context);
    Widget bar(Color col, double w, double h, double angle, double x, double y) {
      final d = _drift(x.round() % 7, phase, amp);
      return Positioned(
        left: x + d.dx,
        top: y + d.dy,
        child: Transform.rotate(
          angle: angle,
          child: Container(
            width: w,
            height: h,
            decoration: BoxDecoration(
              color: col,
              borderRadius: BorderRadius.circular(h / 2),
            ),
          ),
        ),
      );
    }

    Widget dot(Color col, double s, double cx, double cy, double orbit, double speed) {
      final a = 2 * math.pi * (phase * speed);
      return Positioned(
        left: cx + math.cos(a) * orbit - s / 2,
        top: cy + math.sin(a) * orbit - s / 2,
        child: Container(
          width: s,
          height: s,
          decoration: BoxDecoration(color: col, shape: BoxShape.circle),
        ),
      );
    }

    final w = size.width, h = size.height;
    final kids = switch (widget.section) {
      Section.music => <Widget>[
        // Diagonal rhythm stripes crossing rail + capsule.
        for (var i = 0; i < 3; i++)
          bar(c(2 + i), w * 0.85, 15, -0.42, w * 0.3, h * (0.24 + i * 0.27)),
        dot(c(5), 26, w * 0.82, h * 0.42, 70, 3),
      ],
      Section.albums => <Widget>[
        // Squircle tile field behind the rail.
        for (var i = 0; i < 4; i++)
          bar(c(2 + i), 76, 76, 0.12 * (i.isEven ? 1 : -1),
              w - 120 + (i % 2) * 54, h * 0.16 + i * h * 0.13),
        dot(c(4), 20, w * 0.2, h * 0.8, 90, 2),
      ],
      Section.artists => <Widget>[
        dot(c(3), 34, w * 0.28, h * 0.3, 130, 2),
        dot(c(5), 22, w * 0.28, h * 0.3, 190, 1),
        bar(c(6), w * 0.8, 34, 0.35, w * 0.3, h * 0.78),
      ],
      Section.playlists || Section.folders || Section.genres => <Widget>[
        // Stacked list pills sliding behind capsule/rail.
        for (var i = 0; i < 3; i++)
          bar(c(2 + i), w * 0.68, 38, 0.03 * (i - 1.5), w * 0.34,
              h * (0.55 + i * 0.13)),
        dot(c(4), 24, w * 0.85, h * 0.25, 60, 3),
      ],
      Section.settings => <Widget>[
        dot(c(3), 28, w * 0.5, h * 0.88, 150, 2),
        dot(c(5), 18, w * 0.5, h * 0.88, 220, 1),
        bar(c(6), w * 0.7, 24, -0.3, w * 0.2, h * 0.22),
      ],
      _ => <Widget>[
        // Home/player: moons orbiting, crossing header/rail.
        dot(c(4), 30, w * 0.78, h * 0.2, 110, 2),
        dot(c(6), 20, w * 0.78, h * 0.2, 165, 1),
        dot(c(5), 24, w * 0.16, h * 0.82, 95, 3),
        bar(c(7), w * 0.65, 22, 0.42, w * 0.55, h * 0.66),
      ],
    };
    return Positioned.fill(
      child: Stack(clipBehavior: Clip.hardEdge, children: kids),
    );
  }

  Widget _lightSweep(double phase) {
    final size = MediaQuery.sizeOf(context);
    // One sweep per phase cycle, parked off-screen most of it.
    final t = (phase * 3) % 1;
    final x = -size.width * 0.7 + t * size.width * 2.0;
    return Positioned(
      left: x,
      top: -size.height * 0.3,
      child: IgnorePointer(
        child: Transform.rotate(
          angle: 0.5,
          child: Container(
            width: 130,
            height: size.height * 1.7,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.white.withValues(alpha: 0),
                  Colors.white.withValues(alpha: visual.isLight ? 0.16 : 0.05),
                  Colors.white.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }


  /// Every large shape colour of a concept background (base
  /// first). Text sits on these through near-clear glass, so
  /// the palette is contrast-tested against fg/sub tokens.
  /// Tiny star dots are excluded — no text rests on a 5px dot.
  static List<Color> shapeColors(BackgroundVisual bg) => switch (bg) {
    BackgroundVisual.lightGlass => const [
      Color(0xFFEAF0F7),
      Color(0xFFBFD9FF),
      Color(0xFFD8F3DC),
      Color(0xFFFFE3EC),
      Color(0xFFA9CFFF),
      Color(0xFFDCCBF8),
      Color(0xFFFFD6A5),
      Color(0xFFA7E8D8),
      Color(0xFFA5D3FD),
    ],
    // One step lighter than the greenlit render: the deep pink
    // disc read 3.8:1 under dark text and the brown disc 1.9:1
    // (transport icons vanished on it). Same sunset, readable.
    BackgroundVisual.sunsetVinyl => const [
      Color(0xFFFFE8D2),
      Color(0xFFFB923C),
      Color(0xFFE8A0B4),
      Color(0xFFFCD34D),
      Color(0xFFEA580C),
      Color(0xFFD97706),
      Color(0xFFF59E0B),
      Color(0xFFFDA4AF),
      Color(0xFFFDBA74),
    ],
    // Greys lifted one step: at the old values the scenery (and
    // therefore the glass bending it) was near-invisible.
    BackgroundVisual.midnightMono => const [
      Color(0xFF050506),
      Color(0xFF34343A),
      Color(0xFF4A4A52),
      Color(0xFF1F1F24),
      Color(0xFF24242A),
      Color(0xFF3F3F46),
      Color(0xFF1B1B20),
    ],
    // Teal slabs one step deeper: the brightest was 2.5:1
    // under white header/panel text.
    BackgroundVisual.aurora => const [
      Color(0xFF03141A),
      Color(0xFF084C40),
      Color(0xFF09473C),
      Color(0xFF084C40),
      Color(0xFF2E2A5E),
      Color(0xFF3B3573),
      Color(0xFF0B4F45),
    ],
    BackgroundVisual.darkOrbital => const [Color(0xFF0B0D14)],
    BackgroundVisual.amoled => const [Colors.black, Color(0xFF101012), Color(0xFF1A1A1E)],
    BackgroundVisual.solidLight => const [Color(0xFFF4F4F6), Colors.white, Color(0xFFE4E4E7)],
  };

  /// Picker swatches: shape colours, except Dark Orbital whose
  /// shapes are seed-built — show its default colour family.
  static List<Color> swatchColors(BackgroundVisual bg) =>
      bg == BackgroundVisual.darkOrbital
      ? const [Color(0xFF3B3573), Color(0xFFEC4899), Color(0xFFF59E0B)]
      : shapeColors(bg).skip(1).take(3).toList();

  /// Dark Orbital shape colours for a seed, in paint order.
  /// Fixed HSL lightness made yellow/green seeds luminous
  /// (white text at 1.6:1); cap luminance instead so every hue
  /// stays readable while blue/purple seeds keep their depth.
  static List<Color> darkOrbitalShapes(Color seed) {
    final hsl = HSLColor.fromColor(seed);
    Color shift(double hue, double sat, double light) {
      var l = light;
      Color at(double v) => hsl
          .withHue((hsl.hue + hue) % 360)
          .withSaturation(sat.clamp(0.0, 1.0))
          .withLightness(v.clamp(0.0, 1.0))
          .toColor();
      while (at(l).computeLuminance() > 0.075 && l > 0.04) {
        l -= 0.02;
      }
      return at(l);
    }

    return [
      shift(0, 0.38, 0.09), // base
      shift(0, 0.55, 0.20),
      shift(18, 0.52, 0.24),
      shift(-20, 0.50, 0.17),
      shift(34, 0.50, 0.27),
      shift(28, 0.48, 0.19),
      shift(-32, 0.52, 0.26),
      shift(42, 0.48, 0.24),
      shift(-40, 0.50, 0.25),
      shift(30, 0.48, 0.28),
      shift(-28, 0.50, 0.20),
      shift(38, 0.48, 0.22),
      shift(10, 0.48, 0.17),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: _phaseQ,
      builder: (context, _, _) => TweenAnimationBuilder<double>(
        // Playing breathes, paused settles — amplitude eases
        // between them instead of snapping.
        tween: Tween(end: widget.playing ? 1.0 : 0.35),
        duration: motionDuration(context, const Duration(milliseconds: 900)),
        curve: Curves.easeOutCubic,
        builder: (context, amp, _) {
          final phase = widget.living ? _phaseQ.value : 0.0;
          final a = widget.living ? amp : 0.0;
          return visual != BackgroundVisual.darkOrbital
              ? _concept(context, phase, a)
              : _darkOrbital(context, phase, a);
        },
      ),
    );
  }

  Widget _darkOrbital(BuildContext context, double phase, double amp) {
    final shapes = darkOrbitalShapes(seed);
    Color shift(int i) => shapes[i];
    final dur = motionDuration(context, const Duration(milliseconds: 900));
    var idx = 0;
    Widget drifted(Widget child, {bool pulse = false}) {
      final i = idx++;
      return Transform.translate(
        offset: _drift(i, phase, amp),
        child: pulse
            ? Transform.scale(scale: _pulse(i, phase, amp), child: child)
            : child,
      );
    }

    Widget disc(
      Color c,
      double size, {
      double? l,
      double? t,
      double? r,
      double? b,
    }) {
      return Positioned(
        left: l,
        top: t,
        right: r,
        bottom: b,
        child: drifted(
          AnimatedContainer(
            duration: dur,
            curve: Curves.easeInOut,
            width: size,
            height: size,
            decoration: BoxDecoration(color: c, shape: BoxShape.circle),
          ),
          pulse: true,
        ),
      );
    }

    Widget ring(
      Color c,
      double size,
      double width, {
      double? l,
      double? t,
      double? r,
      double? b,
    }) {
      return Positioned(
        left: l,
        top: t,
        right: r,
        bottom: b,
        child: drifted(
          AnimatedContainer(
            duration: dur,
            curve: Curves.easeInOut,
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: c, width: width),
            ),
          ),
        ),
      );
    }

    Widget squircle(
      Color c,
      double size,
      double angle, {
      double? l,
      double? t,
      double? r,
      double? b,
    }) {
      return Positioned(
        left: l,
        top: t,
        right: r,
        bottom: b,
        child: drifted(
          Transform.rotate(
            angle: angle + phase * 0.25 * amp,
            child: AnimatedContainer(
            duration: dur,
            curve: Curves.easeInOut,
            width: size,
            height: size,
            decoration: ShapeDecoration(
              color: c,
              shape: ContinuousRectangleBorder(
                borderRadius: BorderRadius.circular(size * 0.42),
              ),
            ),
            ),
          ),
        ),
      );
    }

    return ExcludeSemantics(
      child: _livingWrap(
        AnimatedContainer(
          duration: dur,
          curve: Curves.easeInOut,
          color: shift(0),
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            // Concentric target, top-right — the orbit the UI revolves around.
            disc(shift(1), 560, r: -240, t: -260),
            disc(shift(2), 420, r: -170, t: -190),
            disc(shift(3), 290, r: -105, t: -125),
            ring(shift(4), 640, 26, r: -280, t: -300),
            ring(context.fg.withValues(alpha: 0.20), 480, 2, r: -200, t: -220),
            // Lower-left satellite system behind the player capsule.
            disc(shift(5), 380, l: -190, b: -150),
            ring(shift(6), 470, 18, l: -235, b: -195),
            disc(shift(7), 120, l: 36, b: 210),
            // Mid-right small moons.
            disc(shift(8), 74, r: 30, t: 430),
            ring(shift(9), 110, 10, r: 12, t: 412),
            // Squircle slabs — Maximoff's preferred shape language,
            // superellipse corners give the glass rich curves to bend.
            squircle(shift(10), 240, 0.35, l: -90, t: 330),
            squircle(shift(11), 170, -0.28, r: 26, b: 300),
            squircle(shift(12), 300, 0.18, l: 90, b: -140),
            // Giant rotated word — typography as scenery for the glass.
            if (word.isNotEmpty)
              Positioned(
                left: -30,
                bottom: 150,
                child: Transform.rotate(
                  angle: -math.pi / 2,
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    word.toUpperCase(),
                    maxLines: 1,
                    // Scenery, not content: keep the giant word
                    // at its designed size regardless of the
                    // system text scale.
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      color: context.fg.withValues(alpha: 0.10),
                      fontSize: 92,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2,
                    ),
                  ),
                ),
              ),
          ],
          ),
        ),
        phase,
        amp,
      ),
    );
  }

  /// Greenlit concept backdrops (1.0.7) — same shape language as
  /// the rendered concepts Maximoff approved.
  Widget _concept(BuildContext context, double phase, double amp) {
    var idx = 0;
    Widget drifted(Widget child, {bool pulse = false}) {
      final i = idx++;
      return Transform.translate(
        offset: _drift(i, phase, amp),
        child: pulse
            ? Transform.scale(scale: _pulse(i, phase, amp), child: child)
            : child,
      );
    }
    Widget disc(
      Color c,
      double size, {
      double? l,
      double? t,
      double? r,
      double? b,
    }) => Positioned(
      left: l,
      top: t,
      right: r,
      bottom: b,
      child: drifted(
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        pulse: true,
      ),
    );
    Widget ring(
      Color c,
      double size,
      double w, {
      double? l,
      double? t,
      double? r,
      double? b,
    }) => Positioned(
      left: l,
      top: t,
      right: r,
      bottom: b,
      child: drifted(
        Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: c, width: w),
          ),
        ),
      ),
    );
    Widget squircle(
      Color c,
      double size,
      double a, {
      double? l,
      double? t,
      double? r,
      double? b,
    }) => Positioned(
      left: l,
      top: t,
      right: r,
      bottom: b,
      child: drifted(
        Transform.rotate(
          angle: a + phase * 0.25 * amp,
          child: Container(
          width: size,
          height: size,
          decoration: ShapeDecoration(
            color: c,
            shape: ContinuousRectangleBorder(
              borderRadius: BorderRadius.circular(size * 0.42),
            ),
          ),
          ),
        ),
      ),
    );
    final (base, kids, wordColor) = switch (visual) {
      BackgroundVisual.lightGlass => (
        const Color(0xFFEAF0F7),
        <Widget>[
          disc(const Color(0xFFBFD9FF), 520, r: -220, t: -240),
          disc(const Color(0xFFD8F3DC), 400, r: -150, t: -170),
          disc(const Color(0xFFFFE3EC), 280, r: -90, t: -110),
          ring(const Color(0xFFA9CFFF), 620, 22, r: -270, t: -290),
          disc(const Color(0xFFDCCBF8), 360, l: -180, b: -140),
          squircle(const Color(0xFFFFD6A5), 220, 0.35, l: -80, t: 340),
          squircle(const Color(0xFFA7E8D8), 170, -0.3, r: 20, b: 300),
          disc(const Color(0xFFA5D3FD), 90, l: 40, b: 220),
        ],
        const Color(0xFF14202E).withValues(alpha: 0.08),
      ),
      BackgroundVisual.sunsetVinyl => (
        const Color(0xFFFFE8D2),
        <Widget>[
          disc(const Color(0xFFFB923C), 480, r: -200, t: -220),
          disc(const Color(0xFFE8A0B4), 360, r: -140, t: -160),
          disc(const Color(0xFFFCD34D), 240, r: -80, t: -100),
          ring(const Color(0xFFEA580C), 600, 16, r: -260, t: -280),
          disc(const Color(0xFFD97706), 340, l: -170, b: -130),
          ring(const Color(0xFFF59E0B), 450, 20, l: -225, b: -185),
          squircle(const Color(0xFFFDA4AF), 210, 0.3, l: -70, t: 350),
          squircle(const Color(0xFFFDBA74), 160, -0.25, r: 24, b: 310),
        ],
        const Color(0xFF2B1408).withValues(alpha: 0.08),
      ),
      BackgroundVisual.midnightMono => (
        const Color(0xFF050506),
        <Widget>[
          ring(const Color(0xFF34343A), 560, 34, r: -240, t: -260),
          ring(const Color(0xFF4A4A52), 420, 18, r: -170, t: -190),
          disc(const Color(0xFF1F1F24), 300, r: -110, t: -130),
          ring(Colors.white24, 640, 2, r: -280, t: -300),
          disc(const Color(0xFF24242A), 380, l: -190, b: -150),
          ring(const Color(0xFF3F3F46), 470, 14, l: -235, b: -195),
          squircle(const Color(0xFF1B1B20), 240, 0.35, l: -90, t: 330),
          disc(Colors.white, 14, l: 60, t: 300),
          disc(Colors.white54, 8, r: 70, t: 470),
          disc(Colors.white54, 10, l: 120, b: 260),
        ],
        Colors.white.withValues(alpha: 0.08),
      ),
      BackgroundVisual.aurora => (
        const Color(0xFF03141A),
        <Widget>[
          squircle(const Color(0xFF084C40), 620, 0.6, l: -260, t: -320),
          squircle(const Color(0xFF09473C), 520, 0.6, l: -180, t: -300),
          squircle(const Color(0xFF084C40), 380, 0.6, l: -90, t: -290),
          squircle(const Color(0xFF2E2A5E), 560, -0.5, r: -300, b: -260),
          squircle(const Color(0xFF3B3573), 420, -0.5, r: -220, b: -240),
          disc(const Color(0xFF0B4F45), 180, r: -60, t: 360),
          disc(Colors.white, 5, l: 70, t: 240),
          disc(Colors.white54, 4, r: 90, t: 300),
          disc(Colors.white54, 6, l: 150, b: 330),
          disc(Colors.white54, 4, r: 60, b: 420),
        ],
        Colors.white.withValues(alpha: 0.08),
      ),
      BackgroundVisual.darkOrbital => (Colors.black, <Widget>[], Colors.white),
      BackgroundVisual.amoled => (Colors.black, <Widget>[], Colors.white),
      BackgroundVisual.solidLight => (const Color(0xFFF4F4F6), <Widget>[], Colors.black),
    };
    return ExcludeSemantics(
      child: _livingWrap(
        AnimatedContainer(
          duration: motionDuration(context, const Duration(milliseconds: 900)),
          curve: Curves.easeInOut,
          color: base,
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            ...kids,
            if (word.isNotEmpty)
              Positioned(
                left: -30,
                bottom: 150,
                child: Transform.rotate(
                  angle: -math.pi / 2,
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    word.toUpperCase(),
                    maxLines: 1,
                    // Scenery, not content: keep the giant word
                    // at its designed size regardless of the
                    // system text scale.
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      color: wordColor,
                      fontSize: 92,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2,
                    ),
                  ),
                ),
              ),
          ],
          ),
        ),
        phase,
        amp,
      ),
    );
  }
}

/// Small uppercase label.
class Kicker extends StatelessWidget {
  const Kicker(this.text, {super.key, this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      color: color ?? context.sub,
      fontSize: 11,
      fontWeight: FontWeight.w800,
      letterSpacing: 2.6,
    ),
  );
}

class Artwork extends StatefulWidget {
  const Artwork({
    super.key,
    required this.song,
    this.alternates = const [],
    this.size = 52,
    this.radius = 16,
  });
  final Song song;

  /// Other songs of the same group (album/artist/genre tile):
  /// if the representative track has no cover but a sibling
  /// does, the tile shows the sibling's instead of a blank
  /// fallback disc.
  final List<Song> alternates;
  final double size;
  final double radius;

  @override
  State<Artwork> createState() => _ArtworkState();
}

class _ArtworkState extends State<Artwork> {
  Song? _shown;
  var _loadToken = 0;
  String _signature = '';

  // Group entry lists are rebuilt every build; identity of the
  // list must not restart the load (and flicker the tile back
  // to the fallback disc) — the candidate songs are what count.
  String _signatureOf(Artwork w) => [
    w.song,
    ...w.alternates.take(6),
  ].map((s) => '${s.id}|${s.uri}|${s.path}|${s.cueStartMs}').join(';');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(Artwork old) {
    super.didUpdateWidget(old);
    if (_signatureOf(widget) != _signature) {
      _shown = null;
      _load();
    }
  }

  Future<void> _load() async {
    _signature = _signatureOf(widget);
    final token = ++_loadToken;
    final seen = <String>{};
    final candidates = <Song>[];
    for (final s in [widget.song, ...widget.alternates]) {
      final key = '${s.id}|${s.uri}|${s.path}|${s.cueStartMs}';
      if (seen.add(key)) candidates.add(s);
      if (candidates.length >= 6) break;
    }
    for (final candidate in candidates) {
      var art = candidate.artwork;
      if ((art == null || art.isEmpty) && !candidate.artworkTried) {
        art = await fetchArtwork(candidate);
        if (!mounted || token != _loadToken) return;
      }
      if (art != null && art.isNotEmpty) {
        if (mounted && token == _loadToken) {
          setState(() => _shown = candidate);
        }
        return;
      }
    }
    if (mounted && token == _loadToken) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown ?? widget.song;
    final art = shown.artwork;
    // Squircle clip (superellipse) — or a true circle at full radius.
    // 1.0.11 fallback artwork: theme container colour with
    // concentric orbit rings, not a hash-coloured solid disc
    // (bright blue slab fought every light/sunset theme).
    final scheme = Theme.of(context).colorScheme;
    final fallback = scheme.primaryContainer;
    final Widget clipped = Container(
      width: widget.size,
      height: widget.size,
      color: fallback,
      child: art != null && art.isNotEmpty
          ? Image.memory(
              art,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: (widget.size * 3).round(),
            )
          : Stack(
              alignment: Alignment.center,
              children: [
                for (final f in [0.86, 0.64, 0.42])
                  Container(
                    width: widget.size * f,
                    height: widget.size * f,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: scheme.onPrimaryContainer.withValues(
                          alpha: 0.28,
                        ),
                        width: math.max(1.5, widget.size * 0.012),
                      ),
                    ),
                  ),
                Icon(
                  Icons.music_note_rounded,
                  color: scheme.onPrimaryContainer.withValues(alpha: 0.92),
                  size: widget.size * 0.34,
                ),
              ],
            ),
    );
    if (widget.radius >= widget.size / 2) {
      return ExcludeSemantics(child: ClipOval(child: clipped));
    }
    return ExcludeSemantics(
      child: ClipPath(
        clipper: ShapeBorderClipper(
          shape: ContinuousRectangleBorder(
            borderRadius: BorderRadius.circular(widget.radius * 1.7),
          ),
        ),
        child: clipped,
      ),
    );
  }
}

/// Accessible tap target for the custom glass controls, which are
/// GestureDetectors (no Material button semantics/focus of their
/// own): one merged button node with a real label, TalkBack /
/// switch activation, custom actions for long-press-only routes,
/// and keyboard focus (Tab + Enter/Space) with a visible ring
/// that only appears for keyboard focus. Child semantics are
/// excluded so labels never double-announce; a null [onTap]
/// renders as plain labelled text (disabled/info chips), not a
/// dead button.
class A11yButton extends StatefulWidget {
  const A11yButton({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
    this.onLongPress,
    this.selected,
    this.toggled,
    this.disabled = false,
    this.radius = 26,
    this.ringColor,
    this.customActions = const {},
  });
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool? selected;
  final bool? toggled;

  /// Null onTap + disabled announces a disabled button;
  /// null onTap alone is plain info text.
  final bool disabled;
  final double radius;
  final Color? ringColor;
  final Map<String, VoidCallback> customActions;
  final Widget child;

  @override
  State<A11yButton> createState() => _A11yButtonState();
}

class _A11yButtonState extends State<A11yButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    // 48dp minimum target even when the visual is smaller
    // (capsule title text was 42 tall).
    final visual = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: Stack(
        alignment: Alignment.center,
        children: [
          widget.child,
          if (_focused)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.radius),
                    border: Border.all(
                      color: widget.ringColor ?? context.fg,
                      width: 2.5,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final onTap = widget.onTap;
    if (onTap == null) {
      return Semantics(
        container: true,
        button: widget.disabled,
        enabled: widget.disabled ? false : null,
        label: widget.label,
        child: ExcludeSemantics(child: visual),
      );
    }
    return Semantics(
      // Own node: without container, adjacent chips merged into
      // one 'Favorites\nRecent' stop and the Studio orb merged
      // into the header wordmark.
      container: true,
      button: true,
      selected: widget.selected,
      toggled: widget.toggled,
      label: widget.label,
      onTap: onTap,
      onLongPress: widget.onLongPress,
      customSemanticsActions: {
        for (final e in widget.customActions.entries)
          CustomSemanticsAction(label: e.key): e.value,
      },
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            onLongPress: widget.onLongPress,
            child: visual,
          ),
        ),
      ),
    );
  }
}

/// Symmetrical tune/settings icon (1.0.11). Material's
/// tune_rounded has knobs at three different x positions —
/// Maximoff: "The setting icon isn't symmetrical." This one
/// is bilaterally symmetric about the vertical axis AND the
/// horizontal axis: centre knob top/bottom, mirrored knob
/// pair in the middle row, equal line lengths.
class SymmetricalTuneIcon extends StatelessWidget {
  const SymmetricalTuneIcon({
    super.key,
    required this.size,
    required this.color,
  });
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _SymmetricalTunePainter(color)),
    );
  }
}

class _SymmetricalTunePainter extends CustomPainter {
  _SymmetricalTunePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final line = Paint()
      ..color = color
      ..strokeWidth = w * 0.09
      ..strokeCap = StrokeCap.round;
    final knobFill = Paint()..color = color;
    final rows = [0.24, 0.50, 0.76];
    for (final f in rows) {
      canvas.drawLine(Offset(w * 0.14, h * f), Offset(w * 0.86, h * f), line);
    }
    void knob(double cx, double cy) {
      canvas.drawCircle(Offset(w * cx, h * cy), w * 0.115, knobFill);
    }

    // All knobs dead-centre: offset slider knobs read as
    // asymmetrical even when mirror-paired (Maximoff).
    knob(0.50, rows[0]);
    knob(0.50, rows[1]);
    knob(0.50, rows[2]);
  }

  @override
  bool shouldRepaint(_SymmetricalTunePainter old) => old.color != color;
}

/// Circular glass button — an orb. Used for transport, header actions,
/// rail icons: glass everywhere, in the round.
class GlassOrb extends StatelessWidget {
  const GlassOrb({
    super.key,
    required this.state,
    required this.icon,
    required this.onTap,
    this.size = 56,
    this.iconSize = 26,
    this.active = false,
    this.toggled,
    this.tooltip,
    this.style,
    this.foreground,
    this.iconWidget,
  }) : assert(
         onTap == null || tooltip != null,
         'GlassOrb with onTap needs a tooltip as its accessible label',
       );
  final AppState state;
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool active;
  final bool? toggled;
  final String? tooltip;
  final GlassStyle? style;
  final Color? foreground;

  /// Custom-drawn icon (symmetrical tune icon, 1.0.11) in
  /// place of [icon]; receives size + resolved colour.
  final Widget Function(double size, Color color)? iconWidget;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final orb = GlassSurface(
      radius: size / 2,
      style: style ?? state.glass,
      child: SizedBox(
        width: size,
        height: size,
        // Active orb: one clean soft fill + hairline ring, inset
        // from the rim — no inner lens rectangle, no streaks.
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (active)
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: context.fg.withValues(alpha: 0.10),
                      border: Border.all(
                        color: context.fg.withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                ),
              ),
            if (iconWidget != null)
              iconWidget!(
                iconSize,
                foreground ?? (active ? scheme.primary : context.fg),
              )
            else
              Icon(
                icon,
                size: iconSize,
                color: foreground ?? (active ? scheme.primary : context.fg),
              ),
          ],
        ),
      ),
    );
    // Decorative orb (sheet-header icon, Studio preview): not a
    // button, nothing for TalkBack to land on.
    if (onTap == null) return ExcludeSemantics(child: orb);
    final squishy = PressSquish(child: orb);
    // Visual orb keeps its designed size; the tap/semantics
    // target is at least 48x48 (40/44px orbs were under it).
    final target = math.max(size, 48.0);
    return Tooltip(
      message: tooltip!,
      child: A11yButton(
        label: tooltip!,
        selected: toggled == null && active ? true : null,
        toggled: toggled,
        radius: target / 2,
        ringColor: foreground,
        onTap: onTap,
        child: SizedBox(
          width: target,
          height: target,
          child: Center(child: squishy),
        ),
      ),
    );
  }
}

/// Glass capsule chip with icon + label; [active] gets the zoom-lens
/// selected treatment from the shader. The lens is MEASURED to the
/// chip's real size (1.0.4): a fixed 104x38 lens inside bigger tiles
/// drew a streaky inner rectangle (Maximoff's Lyrics tile).
class GlassChip extends StatefulWidget {
  const GlassChip({
    super.key,
    required this.state,
    required this.label,
    required this.onTap,
    this.icon,
    this.active = false,
    this.expand = false,
    this.swatches = const [],
    this.info = false,
  });
  final AppState state;
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool active;

  /// Fill the available width with icon+label centred (equal-width
  /// chip rows, e.g. sleep/speed tiles).
  final bool expand;

  /// Mini palette dots over the label (background picker: the
  /// theme choices were text-only, nothing showed the colours).
  final List<Color> swatches;

  /// Informational chip (decade counts, match counts): not a
  /// disabled button, so it keeps full opacity — the fg
  /// contrast contracts were only verified undimmed.
  final bool info;

  @override
  State<GlassChip> createState() => _GlassChipState();
}

class _GlassChipState extends State<GlassChip> {
  final _key = GlobalKey();
  Size? _size;

  void _measure() {
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size != _size) {
      setState(() => _size = box.size);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final label = widget.label;
    final icon = widget.icon;
    final active = widget.active;
    final expand = widget.expand;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measure();
    });
    final size = _size;
    return PressSquish(
      squish: 0.96,
      child: ButterSpring(
        target: active ? 1.035 : 1.0,
        spring: Butter.pop,
        builder: (_, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: A11yButton(
      label: label,
      selected: active ? true : null,
      disabled: widget.onTap == null && !widget.info,
      radius: 26,
      onTap: widget.onTap,
      child: GlassSurface(
        key: _key,
        radius: 26,
        style: state.glass,
        shadow: false,
        // Lens fills the chip (inset 5) so its edge rides the chip
        // rim — clean glass, no inner streak rectangle.
        selectedCenter: active && size != null
            ? Offset(size.width / 2, size.height / 2)
            : null,
        selectedSize: active && size != null
            ? Size(size.width - 10, size.height - 10)
            : null,
        child: Container(
          // 48dp minimum target: compact chips were ~43 tall,
          // icon-less expanded chips ~36.
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Align(
            alignment: Alignment.center,
            widthFactor: expand ? null : 1,
            heightFactor: 1,
            child: Opacity(
              opacity: widget.onTap == null && !active && !widget.info
                  ? 0.55
                  : 1.0,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: expand ? 6 : 18,
                  vertical: expand ? 10 : 13,
                ),
                // Expanded chips are equal glass tiles: icon over label,
                // both centred, so a 4-up row stays symmetrical and never
                // overflows. Compact chips keep icon beside label.
                child: expand
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (widget.swatches.isNotEmpty) ...[
                            // Scale down in narrow slots (320px
                            // screens): 3 dots + margins are wider
                            // than a 3-up chip there and overflowed.
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final c in widget.swatches)
                                    Container(
                                      width: 13,
                                      height: 13,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: context.fg.withValues(
                                            alpha: 0.25,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 5),
                          ],
                          if (icon != null) ...[
                            Icon(icon, size: 21, color: context.fg),
                            const SizedBox(height: 4),
                          ],
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label,
                              maxLines: 1,
                              style: TextStyle(
                                color: context.fg,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (icon != null) ...[
                            Icon(icon, size: 19, color: context.fg),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                label,
                                maxLines: 1,
                                style: TextStyle(
                                  color: context.fg,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
        ),
        ),
      ),
    );
  }
}

/// A glass panel — settings blocks, lyrics, queue headers live in these.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.state,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = 32,
    this.style,
  });
  final AppState state;
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final GlassStyle? style;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: radius,
      style: style ?? state.glass,
      shadow: false,
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Every song row is its own piece of liquid glass.
class GlassSongRow extends StatelessWidget {
  const GlassSongRow({
    super.key,
    required this.state,
    required this.song,
    required this.playing,
    required this.onTap,
    this.onMore,
    this.railInset = true,
  });
  final AppState state;
  final Song song;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  /// 84px right inset clears the floating rail on shell screens.
  /// Pushed pages have no rail — rows there were lopsided
  /// (16 left, 84 right) for no reason.
  final bool railInset;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fav = state.player.favorites.contains(song.id);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, railInset ? 84 : 16, 10),
      // One button node for the row (the ⋯ IconButton inside is
      // visual/touch only; TalkBack reaches it as the custom
      // 'Song options' action, not a nested button).
      child: A11yButton(
        label:
            '${song.title} by ${song.artist}'
            '${playing ? ', now playing' : ', ${fmtDuration(song.duration)}'}'
            '${fav ? ', favorite' : ''}',
        selected: playing ? true : null,
        radius: 26,
        onTap: onTap,
        onLongPress: onMore,
        customActions: onMore == null ? const {} : {'Song options': onMore!},
        child: GlassSurface(
          radius: 26,
          style: state.glass,
          shadow: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
            child: Row(
              children: [
                Artwork(song: song, size: 52, radius: 18),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: playing ? scheme.primary : context.fg,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${song.artist} • ${song.album}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // sub token, not fg at alpha: sub is
                        // contrast-chosen per backdrop, alpha
                        // over bright shapes was not.
                        style: TextStyle(color: context.sub, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (fav)
                  Icon(Icons.favorite_rounded, color: context.fg, size: 18),
                const SizedBox(width: 8),
                if (playing)
                  Icon(Icons.graphic_eq_rounded, color: scheme.primary)
                else
                  Text(
                    fmtDuration(song.duration),
                    style: TextStyle(
                      color: context.sub,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (onMore != null)
                  IconButton(
                    tooltip: 'Song options',
                    icon: Icon(Icons.more_horiz_rounded, color: context.sub),
                    onPressed: onMore,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Modal sheet as frosted liquid glass over its own captured
/// backdrop. Modal routes live outside the screen's GlassBackdrop,
/// so a plain GlassSurface there has nothing to refract and
/// renders as a flat slab — every sheet carries its own backdrop
/// (player sheets since 1.0.3, menu/edit sheets now too).
Future<void> showGlassSheet(
  BuildContext context,
  AppState state,
  Widget child, {
  bool handle = false,
  EdgeInsets padding = const EdgeInsets.fromLTRB(20, 10, 20, 20),
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          12 + MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              // Wide/landscape: a full-width sheet stretches
              // rows/sliders across the screen; cap and centre.
              maxWidth: 640,
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(36),
              child: GlassBackdrop(
                living: !state.background.isSolid,
                captureKey: Object.hash(
                  state.background,
                  state.seed,
                  state.player.current?.artist,
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: GlassCaptureArea(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: OrbitalBackdrop(
                                seed: state.seed,
                                visual: state.background,
                                word: state.player.current?.artist ?? '',
                              ),
                            ),
                            // Dim the themed backdrop so frosted
                            // glass stays readable over any colours.
                            Positioned.fill(
                              child: ColoredBox(
                                color:
                                    (state.isLight
                                            ? Colors.white
                                            : Colors.black)
                                        .withValues(
                                          alpha: state.isLight ? 0.35 : 0.48,
                                        ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    GlassSurface(
                      radius: 36,
                      style: state.sheetGlass,
                      shadow: false,
                      child: Stack(
                        children: [
                          Padding(padding: padding, child: child),
                          if (handle)
                            Positioned(
                              top: 8,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: Container(
                                  width: 44,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: sheetContext.fg.withValues(
                                      alpha: 0.45,
                                    ),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
