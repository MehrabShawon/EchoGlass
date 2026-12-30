import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'glass.dart';
import 'models.dart';
import 'player.dart';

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
    Section.settings => Icons.tune_rounded,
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
}

extension BackgroundVisualX on BackgroundVisual {
  String get label => switch (this) {
    BackgroundVisual.darkOrbital => 'Dark Orbital',
    BackgroundVisual.midnightMono => 'Midnight Mono',
    BackgroundVisual.aurora => 'Aurora',
    BackgroundVisual.lightGlass => 'Light Glass',
    BackgroundVisual.sunsetVinyl => 'Sunset Vinyl',
  };
  bool get isLight =>
      this == BackgroundVisual.lightGlass ||
      this == BackgroundVisual.sunsetVinyl;
}

const lightBackgrounds = [
  BackgroundVisual.lightGlass,
  BackgroundVisual.sunsetVinyl,
];
const darkBackgrounds = [
  BackgroundVisual.darkOrbital,
  BackgroundVisual.midnightMono,
  BackgroundVisual.aurora,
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
  AppState(this.player);
  final PlayerController player;

  List<Song> songs = [];
  bool loading = true;
  bool permission = false;
  double glassIntensity = 0.05;
  AppearanceMode appearanceMode = AppearanceMode.dark;
  BackgroundVisual lightBackground = BackgroundVisual.lightGlass;
  BackgroundVisual darkBackground = BackgroundVisual.darkOrbital;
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
  };

  /// Effective seed: fixed accent wins; else per-song seed when
  /// theming on; else the background's own accent.
  Color get seed =>
      fixedAccent ?? (perSongTheming ? player.seed : variantAccent);

  /// Contrast-safe accent (1.0.8): artwork seeds are often pale
  /// blue, unreadable as text/icons on light glass. Darken in
  /// light mode, lighten in dark, keeping hue.
  static Color contrastAccent(Color c, bool light) {
    final hsl = HSLColor.fromColor(c);
    return hsl
        .withSaturation(hsl.saturation.clamp(0.55, 1.0))
        .withLightness(light ? hsl.lightness.clamp(0.18, 0.32) : hsl.lightness.clamp(0.68, 0.82))
        .toColor();
  }
  Color get accent => contrastAccent(seed, isLight);
  OrbitalTokens get tokens => switch (background) {
    BackgroundVisual.lightGlass => const OrbitalTokens(
      fg: Color(0xFF14202E),
      sub: Color(0xFF5A6B7C),
      brightness: Brightness.light,
    ),
    BackgroundVisual.sunsetVinyl => const OrbitalTokens(
      fg: Color(0xFF2B1408),
      sub: Color(0xFF7A4A2B),
      brightness: Brightness.light,
    ),
    BackgroundVisual.aurora => const OrbitalTokens(
      fg: Colors.white,
      sub: Color(0xFFB9E7DD),
      brightness: Brightness.dark,
    ),
    _ => const OrbitalTokens(
      fg: Colors.white,
      sub: Colors.white70,
      brightness: Brightness.dark,
    ),
  };

  /// Sections shown on the glass rail (2–5), user-customizable.
  List<Section> pill = [
    Section.home,
    Section.music,
    Section.albums,
    Section.settings,
  ];
  List<Playlist> playlists = [];
  String query = '';

  /// Per-song lyrics timing offset (ms) and user-edited LRC text,
  /// ported from EchoGlass; same preference keys so they carry over.
  Map<String, int> lyricsOffsets = {};
  Map<String, String> editedLyrics = {};
  SharedPreferences? _prefs;

  GlassStyle get glass => switch (background) {
    BackgroundVisual.lightGlass => GlassStyle(
      // 1.0.9: no forced frost/white veil in light mode — it
      // erased the refraction. Clear liquid at 5% like dark.
      intensity: glassIntensity,
      tint: Colors.white,
      tintAmount: 0.55,
      tintStrength: 0.26,
      light: true,
    ),
    BackgroundVisual.sunsetVinyl => GlassStyle(
      intensity: glassIntensity,
      tint: const Color(0xFFFFF3E2),
      tintAmount: 0.55,
      tintStrength: 0.26,
      light: true,
    ),
    BackgroundVisual.midnightMono => GlassStyle(
      intensity: glassIntensity,
      tint: const Color(0xFF0A0A0C),
      tintAmount: 0.35,
      tintStrength: 0.35,
    ),
    BackgroundVisual.aurora => GlassStyle(
      intensity: glassIntensity,
      tint: const Color(0xFF06231F),
      tintAmount: 0.35,
    ),
    BackgroundVisual.darkOrbital => GlassStyle(
      intensity: glassIntensity,
      tint: seed,
      tintAmount: 0.35,
    ),
  };

  /// Deep navy glass (1.0.6): bottom player capsule + player
  /// play/pause button — dark blue, not bright royal.
  GlassStyle get navyGlass => GlassStyle(
    intensity: glassIntensity,
    tint: const Color(0xFF0A1E4A),
    tintAmount: 1.0,
    tintStrength: 0.8,
  );

  Future<void> init({List<Song>? demoSongs}) async {
    _prefs = await SharedPreferences.getInstance();
    glassIntensity = _prefs!.getDouble('glass') ?? 0.05;
    appearanceMode =
        AppearanceMode.values
            .where((e) => e.name == _prefs!.getString('appearanceMode'))
            .firstOrNull ??
        AppearanceMode.dark;
    lightBackground =
        lightBackgrounds
            .where((e) => e.name == _prefs!.getString('lightBackground'))
            .firstOrNull ??
        BackgroundVisual.lightGlass;
    darkBackground =
        darkBackgrounds
            .where((e) => e.name == _prefs!.getString('darkBackground'))
            .firstOrNull ??
        BackgroundVisual.darkOrbital;
    perSongTheming = _prefs!.getBool('perSongTheming') ?? true;
    final fa = _prefs!.getInt('fixedAccent');
    fixedAccent = fa == null ? null : Color(fa);
    final pillNames = _prefs!.getStringList('pill');
    if (pillNames != null && pillNames.length >= 2) {
      pill = pillNames
          .map((n) => Section.values.where((s) => s.name == n).firstOrNull)
          .whereType<Section>()
          .toList();
    }
    playlists = Playlist.decodeAll(_prefs!.getString('playlists'));
    player.favorites.addAll(_prefs!.getStringList('favorites') ?? []);
    try {
      lyricsOffsets = (jsonDecode(
        _prefs!.getString('lyricsOffsets') ?? '{}',
      ) as Map).map((k, v) => MapEntry(k as String, (v as num).toInt()));
      editedLyrics = (jsonDecode(
        _prefs!.getString('editedLyrics') ?? '{}',
      ) as Map).map((k, v) => MapEntry(k as String, v as String));
    } catch (_) {}
    try {
      player.playCounts.addAll(
        (jsonDecode(_prefs!.getString('playCounts') ?? '{}') as Map).map(
          (k, v) => MapEntry(k as String, (v as num).toInt()),
        ),
      );
    } catch (_) {}
    player.crossfadeSecs = _prefs!.getDouble('crossfadeSecs') ?? 0;
    player.onPlayCount = () =>
        _prefs?.setString('playCounts', jsonEncode(player.playCounts));
    player.onResumeSave = () {
      _prefs?.setStringList(
        'resumeQueue',
        player.queueSongs.map((s) => s.id).toList(),
      );
      _prefs?.setInt('resumeIndex', player.currentIndex);
      _prefs?.setInt('resumePosMs', player.positionMs);
    };
    if (demoSongs != null) {
      songs = demoSongs;
      permission = true;
      loading = false;
      notifyListeners();
      return;
    }
    permission = await hasAudioPermission();
    if (permission) await rescan();
    await _restoreResume();
    loading = false;
    notifyListeners();
  }

  /// Resume where you left off: last queue, track and position,
  /// restored paused on launch.
  Future<void> _restoreResume() async {
    final ids = _prefs?.getStringList('resumeQueue') ?? [];
    if (ids.isEmpty || songs.isEmpty) return;
    final byId = {for (final s in songs) s.id: s};
    final queue = ids.map((id) => byId[id]).whereType<Song>().toList();
    if (queue.isEmpty) return;
    final index = (_prefs?.getInt('resumeIndex') ?? 0).clamp(
      0,
      queue.length - 1,
    );
    final pos = Duration(milliseconds: _prefs?.getInt('resumePosMs') ?? 0);
    await player.restoreQueue(queue, index, pos);
  }

  Future<void> requestAndScan() async {
    permission = await requestAudioPermission();
    if (permission) await rescan();
    notifyListeners();
  }

  Future<void> rescan() async {
    songs = await queryLibrary();
    notifyListeners();
  }

  void setGlass(double v) {
    glassIntensity = v;
    _prefs?.setDouble('glass', v);
    notifyListeners();
  }

  void setAppearanceMode(AppearanceMode m) {
    appearanceMode = m;
    _prefs?.setString('appearanceMode', m.name);
    notifyListeners();
  }

  void setBackground(BackgroundVisual b) {
    if (b.isLight) {
      lightBackground = b;
      _prefs?.setString('lightBackground', b.name);
    } else {
      darkBackground = b;
      _prefs?.setString('darkBackground', b.name);
    }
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
    pill = p;
    _prefs?.setStringList('pill', p.map((s) => s.name).toList());
    notifyListeners();
  }

  void savePlaylists() {
    _prefs?.setString('playlists', Playlist.encodeAll(playlists));
    notifyListeners();
  }

  void setCrossfade(double secs) {
    player.setCrossfade(secs);
    _prefs?.setDouble('crossfadeSecs', player.crossfadeSecs);
    notifyListeners();
  }

  void saveFavorites() {
    _prefs?.setStringList('favorites', player.favorites.toList());
  }

  int lyricsOffsetMs(Song? s) => s == null ? 0 : (lyricsOffsets[s.id] ?? 0);

  void setLyricsOffset(Song s, int ms) {
    lyricsOffsets[s.id] = ms.clamp(-10000, 10000);
    _prefs?.setString('lyricsOffsets', jsonEncode(lyricsOffsets));
    notifyListeners();
  }

  void saveEditedLyrics(Song s, String text) {
    editedLyrics[s.id] = text;
    _prefs?.setString('editedLyrics', jsonEncode(editedLyrics));
    notifyListeners();
  }

  void clearEditedLyrics(Song s) {
    editedLyrics.remove(s.id);
    _prefs?.setString('editedLyrics', jsonEncode(editedLyrics));
    notifyListeners();
  }

  List<Song> get filtered {
    if (query.isEmpty) return songs;
    final q = query.toLowerCase();
    return songs
        .where(
          (s) =>
              s.title.toLowerCase().contains(q) ||
              s.artist.toLowerCase().contains(q) ||
              s.album.toLowerCase().contains(q),
        )
        .toList();
  }

  Map<String, List<Song>> groupBy(String Function(Song) key) {
    final map = <String, List<Song>>{};
    for (final s in songs) {
      map.putIfAbsent(key(s), () => []).add(s);
    }
    return map;
  }
}

/// v2.1 "Orbital" backdrop: concentric solid colour rings + discs +
/// a giant rotated word, all morphing with each song's artwork seed.
/// Hard circular edges everywhere give the liquid glass definite
/// curves to bend. No gradients, no ash.
class OrbitalBackdrop extends StatelessWidget {
  const OrbitalBackdrop({
    super.key,
    required this.seed,
    this.word = '',
    this.visual = BackgroundVisual.darkOrbital,
  });
  final Color seed;
  final String word;
  final BackgroundVisual visual;

  @override
  Widget build(BuildContext context) {
    if (visual != BackgroundVisual.darkOrbital) return _concept();
    final hsl = HSLColor.fromColor(seed);
    Color shift(double hue, double sat, double light) => hsl
        .withHue((hsl.hue + hue) % 360)
        .withSaturation(sat.clamp(0.0, 1.0))
        .withLightness(light.clamp(0.0, 1.0))
        .toColor();
    const dur = Duration(milliseconds: 900);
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
        child: AnimatedContainer(
          duration: dur,
          curve: Curves.easeInOut,
          width: size,
          height: size,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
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
        child: AnimatedContainer(
          duration: dur,
          curve: Curves.easeInOut,
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: c, width: width),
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
        child: Transform.rotate(
          angle: angle,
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
      );
    }

    return AnimatedContainer(
      duration: dur,
      curve: Curves.easeInOut,
      color: shift(0, 0.5, 0.05),
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          // Concentric target, top-right — the orbit the UI revolves around.
          disc(shift(0, 0.85, 0.30), 560, r: -240, t: -260),
          disc(shift(32, 0.85, 0.36), 420, r: -170, t: -190),
          disc(shift(-34, 0.82, 0.26), 290, r: -105, t: -125),
          ring(shift(64, 0.85, 0.42), 640, 26, r: -280, t: -300),
          ring(context.fg.withValues(alpha: 0.20), 480, 2, r: -200, t: -220),
          // Lower-left satellite system behind the player capsule.
          disc(shift(52, 0.80, 0.28), 380, l: -190, b: -150),
          ring(shift(-58, 0.85, 0.40), 470, 18, l: -235, b: -195),
          disc(shift(84, 0.85, 0.38), 120, l: 36, b: 210),
          // Mid-right small moons.
          disc(shift(-72, 0.85, 0.40), 74, r: 30, t: 430),
          ring(shift(60, 0.85, 0.45), 110, 10, r: 12, t: 412),
          // Squircle slabs — Maximoff's preferred shape language,
          // superellipse corners give the glass rich curves to bend.
          squircle(shift(-52, 0.82, 0.30), 240, 0.35, l: -90, t: 330),
          squircle(shift(72, 0.82, 0.34), 170, -0.28, r: 26, b: 300),
          squircle(shift(18, 0.80, 0.26), 300, 0.18, l: 90, b: -140),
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
    );
  }

  /// Greenlit concept backdrops (1.0.7) — same shape language as
  /// the rendered concepts Maximoff approved.
  Widget _concept() {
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
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: c, shape: BoxShape.circle),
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
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c, width: w),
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
      child: Transform.rotate(
        angle: a,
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
    );
    final (base, kids, wordColor) = switch (visual) {
      BackgroundVisual.lightGlass => (
        const Color(0xFFEAF0F7),
        <Widget>[
          disc(const Color(0xFFBFD9FF), 520, r: -220, t: -240),
          disc(const Color(0xFFD8F3DC), 400, r: -150, t: -170),
          disc(const Color(0xFFFFE3EC), 280, r: -90, t: -110),
          ring(const Color(0xFF9CC4FF), 620, 22, r: -270, t: -290),
          disc(const Color(0xFFCDB4F6), 360, l: -180, b: -140),
          squircle(const Color(0xFFFFD6A5), 220, 0.35, l: -80, t: 340),
          squircle(const Color(0xFFA7E8D8), 170, -0.3, r: 20, b: 300),
          disc(const Color(0xFF8EC5FC), 90, l: 40, b: 220),
        ],
        const Color(0xFF14202E).withValues(alpha: 0.08),
      ),
      BackgroundVisual.sunsetVinyl => (
        const Color(0xFFFFE8D2),
        <Widget>[
          disc(const Color(0xFFF97316), 480, r: -200, t: -220),
          disc(const Color(0xFFDB2777), 360, r: -140, t: -160),
          disc(const Color(0xFFFBBF24), 240, r: -80, t: -100),
          ring(const Color(0xFF9A3412), 600, 16, r: -260, t: -280),
          disc(const Color(0xFF7C2D12), 340, l: -170, b: -130),
          ring(const Color(0xFFF59E0B), 450, 20, l: -225, b: -185),
          squircle(const Color(0xFFFDA4AF), 210, 0.3, l: -70, t: 350),
          squircle(const Color(0xFFFB923C), 160, -0.25, r: 24, b: 310),
        ],
        const Color(0xFF2B1408).withValues(alpha: 0.08),
      ),
      BackgroundVisual.midnightMono => (
        const Color(0xFF050506),
        <Widget>[
          ring(const Color(0xFF2A2A2E), 560, 34, r: -240, t: -260),
          ring(const Color(0xFF3D3D42), 420, 18, r: -170, t: -190),
          disc(const Color(0xFF17171A), 300, r: -110, t: -130),
          ring(Colors.white24, 640, 2, r: -280, t: -300),
          disc(const Color(0xFF1C1C20), 380, l: -190, b: -150),
          ring(const Color(0xFF333338), 470, 14, l: -235, b: -195),
          squircle(const Color(0xFF141417), 240, 0.35, l: -90, t: 330),
          disc(Colors.white, 14, l: 60, t: 300),
          disc(Colors.white54, 8, r: 70, t: 470),
          disc(Colors.white54, 10, l: 120, b: 260),
        ],
        Colors.white.withValues(alpha: 0.08),
      ),
      BackgroundVisual.aurora => (
        const Color(0xFF03141A),
        <Widget>[
          squircle(const Color(0xFF0B5C4D), 620, 0.6, l: -260, t: -320),
          squircle(const Color(0xFF0E7C66), 520, 0.6, l: -180, t: -300),
          squircle(const Color(0xFF14B8A6), 380, 0.6, l: -90, t: -290),
          squircle(const Color(0xFF5B21B6), 560, -0.5, r: -300, b: -260),
          squircle(const Color(0xFF7C3AED), 420, -0.5, r: -220, b: -240),
          disc(const Color(0xFF0F766E), 180, r: -60, t: 360),
          disc(Colors.white, 5, l: 70, t: 240),
          disc(Colors.white54, 4, r: 90, t: 300),
          disc(Colors.white54, 6, l: 150, b: 330),
          disc(Colors.white54, 4, r: 60, b: 420),
        ],
        Colors.white.withValues(alpha: 0.08),
      ),
      BackgroundVisual.darkOrbital => (Colors.black, <Widget>[], Colors.white),
    };
    return AnimatedContainer(
      duration: const Duration(milliseconds: 900),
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
    style: TextStyle(
      color: color ?? context.fg.withValues(alpha: 0.65),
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
    this.size = 52,
    this.radius = 16,
  });
  final Song song;
  final double size;
  final double radius;

  @override
  State<Artwork> createState() => _ArtworkState();
}

class _ArtworkState extends State<Artwork> {
  @override
  void initState() {
    super.initState();
    if (widget.song.artwork == null) {
      fetchArtwork(widget.song).then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final art = widget.song.artwork;
    // Squircle clip (superellipse) — or a true circle at full radius.
    final Widget clipped = Container(
      width: widget.size,
      height: widget.size,
      color: fallbackColor(widget.song.album + widget.song.artist),
      child: art != null
          ? Image.memory(art, fit: BoxFit.cover, gaplessPlayback: true)
          : Icon(
              Icons.music_note_rounded,
              color: context.fg.withValues(alpha: 0.9),
              size: widget.size * 0.45,
            ),
    );
    if (widget.radius >= widget.size / 2) {
      return ClipOval(child: clipped);
    }
    return ClipPath(
      clipper: ShapeBorderClipper(
        shape: ContinuousRectangleBorder(
          borderRadius: BorderRadius.circular(widget.radius * 1.7),
        ),
      ),
      child: clipped,
    );
  }
}

/// Squircle-shaped solid card (superellipse corners).
class SquircleCard extends StatelessWidget {
  const SquircleCard({
    super.key,
    required this.child,
    required this.color,
    this.onTap,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final Color color;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(64)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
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
    this.tooltip,
    this.style,
    this.foreground,
  });
  final AppState state;
  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool active;
  final String? tooltip;
  final GlassStyle? style;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final orb = GestureDetector(
      onTap: onTap,
      child: GlassSurface(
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
              Icon(
                icon,
                size: iconSize,
                color: foreground ?? (active ? scheme.primary : context.fg),
              ),
            ],
          ),
        ),
      ),
    );
    return tooltip == null ? orb : Tooltip(message: tooltip!, child: orb);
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
  });
  final AppState state;
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool active;

  /// Fill the available width with icon+label centred (equal-width
  /// chip rows, e.g. sleep/speed tiles).
  final bool expand;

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
    final scheme = Theme.of(context).colorScheme;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measure();
    });
    final size = _size;
    return GestureDetector(
      onTap: widget.onTap,
      child: GlassSurface(
        key: _key,
        radius: 26,
        style: state.glass,
        shadow: false,
        // Lens fills the chip (inset 5) so its edge rides the chip
        // rim — clean glass, no inner streak rectangle.
        selectedCenter: active && !state.isLight && size != null
            ? Offset(size.width / 2, size.height / 2)
            : null,
        selectedSize: active && !state.isLight && size != null
            ? Size(size.width - 10, size.height - 10)
            : null,
        child: Container(
          decoration: active
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  color: scheme.primary.withValues(alpha: state.isLight ? 0.20 : 0.16),
                  border: Border.all(color: scheme.primary.withValues(alpha: 0.65), width: 1.4),
                )
              : null,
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
                  children: [
                    if (icon != null)
                      Icon(
                        icon,
                        size: 21,
                        color: context.fg,
                      ),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.fg,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (icon != null) ...[
                      Icon(
                        icon,
                        size: 19,
                        color: context.fg,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      label,
                      style: TextStyle(
                        color: context.fg,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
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
  });
  final AppState state;
  final Widget child;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      radius: radius,
      style: state.glass,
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
  });
  final AppState state;
  final Song song;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fav = state.player.favorites.contains(song.id);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 84, 10), // clear of rail
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onMore,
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
                        style: TextStyle(
                          color: context.fg.withValues(alpha: 0.62),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                if (fav)
                  Icon(
                    Icons.favorite_rounded,
                    color: Color(0xFFEC4899),
                    size: 18,
                  ),
                const SizedBox(width: 8),
                if (playing)
                  Icon(Icons.graphic_eq_rounded, color: scheme.primary)
                else
                  Text(
                    fmtDuration(song.duration),
                    style: TextStyle(
                      color: context.fg.withValues(alpha: 0.55),
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (onMore != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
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
