import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'glass.dart';
import 'models.dart';
import 'player.dart';

enum Section { home, music, albums, artists, playlists, settings }

extension SectionX on Section {
  String get label => switch (this) {
    Section.home => 'Home',
    Section.music => 'Music',
    Section.albums => 'Albums',
    Section.artists => 'Artists',
    Section.playlists => 'Playlists',
    Section.settings => 'Settings',
  };
  IconData get icon => switch (this) {
    Section.home => Icons.home_rounded,
    Section.music => Icons.music_note_rounded,
    Section.albums => Icons.album_rounded,
    Section.artists => Icons.person_rounded,
    Section.playlists => Icons.queue_music_rounded,
    Section.settings => Icons.settings_rounded,
  };
}

class AppState extends ChangeNotifier {
  AppState(this.player);
  final PlayerController player;

  List<Song> songs = [];
  bool loading = true;
  bool permission = false;
  double glassIntensity = 0.05;
  List<Section> pill = [
    Section.home,
    Section.music,
    Section.albums,
    Section.settings,
  ];
  List<Playlist> playlists = [];
  String query = '';
  SharedPreferences? _prefs;

  GlassStyle get glass => GlassStyle(
    intensity: glassIntensity,
    tint: player.seed,
    tintAmount: 0.35,
  );

  Future<void> init({List<Song>? demoSongs}) async {
    _prefs = await SharedPreferences.getInstance();
    glassIntensity = _prefs!.getDouble('glass') ?? 0.05;
    final pillNames = _prefs!.getStringList('pill');
    if (pillNames != null && pillNames.length >= 2) {
      pill = pillNames
          .map((n) => Section.values.where((s) => s.name == n).firstOrNull)
          .whereType<Section>()
          .toList();
    }
    playlists = Playlist.decodeAll(_prefs!.getString('playlists'));
    player.favorites.addAll(_prefs!.getStringList('favorites') ?? []);
    if (demoSongs != null) {
      songs = demoSongs;
      permission = true;
      loading = false;
      notifyListeners();
      return;
    }
    permission = await hasAudioPermission();
    if (permission) await rescan();
    loading = false;
    notifyListeners();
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

  void setPill(List<Section> p) {
    pill = p;
    _prefs?.setStringList('pill', p.map((s) => s.name).toList());
    notifyListeners();
  }

  void savePlaylists() {
    _prefs?.setString('playlists', Playlist.encodeAll(playlists));
    notifyListeners();
  }

  void saveFavorites() {
    _prefs?.setStringList('favorites', player.favorites.toList());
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

/// Editorial poster backdrop: sharp solid colour slabs (no blobs, no
/// gradients) that morph with each song's artwork seed. Hard edges give
/// the liquid glass something definite to bend.
class ColourBackdrop extends StatelessWidget {
  const ColourBackdrop({super.key, required this.seed});
  final Color seed;

  @override
  Widget build(BuildContext context) {
    final hsl = HSLColor.fromColor(seed);
    Color shift(double hue, double sat, double light) => hsl
        .withHue((hsl.hue + hue) % 360)
        .withSaturation(sat.clamp(0.0, 1.0))
        .withLightness(light.clamp(0.0, 1.0))
        .toColor();
    const dur = Duration(milliseconds: 900);
    Widget slab(
      Color c, {
      double? l,
      double? t,
      double? r,
      double? b,
      required double w,
      required double h,
      double angle = 0,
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
            width: w,
            height: h,
            color: c,
          ),
        ),
      );
    }

    return AnimatedContainer(
      duration: dur,
      curve: Curves.easeInOut,
      color: shift(0, 0.45, 0.06),
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          // Top poster slab, angled cut.
          slab(
            shift(0, 0.82, 0.30),
            l: -80,
            t: -190,
            w: 640,
            h: 330,
            angle: -0.10,
          ),
          // Right vertical stripe.
          slab(shift(55, 0.85, 0.34), r: -46, t: 180, w: 120, h: 560),
          // Mid-left block.
          slab(
            shift(-55, 0.80, 0.26),
            l: -150,
            t: 470,
            w: 300,
            h: 300,
            angle: 0.06,
          ),
          // Bottom band behind the pill — saturated, so refraction reads.
          slab(
            shift(140, 0.78, 0.28),
            l: -60,
            b: -70,
            w: 640,
            h: 210,
            angle: 0.05,
          ),
          slab(shift(210, 0.85, 0.36), r: 40, b: 96, w: 90, h: 90),
        ],
      ),
    );
  }
}

/// Uppercase editorial kicker label.
class Kicker extends StatelessWidget {
  const Kicker(this.text, {super.key, this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: TextStyle(
      color: color ?? Colors.white.withValues(alpha: 0.65),
      fontSize: 12,
      fontWeight: FontWeight.w800,
      letterSpacing: 2.4,
    ),
  );
}

class Artwork extends StatefulWidget {
  const Artwork({
    super.key,
    required this.song,
    this.size = 52,
    this.radius = 14,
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
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: Container(
        width: widget.size,
        height: widget.size,
        color: fallbackColor(widget.song.album + widget.song.artist),
        child: art != null
            ? Image.memory(art, fit: BoxFit.cover, gaplessPlayback: true)
            : Icon(
                Icons.music_note_rounded,
                color: Colors.white.withValues(alpha: 0.9),
                size: widget.size * 0.45,
              ),
      ),
    );
  }
}

/// Flat editorial panel — sharp corners, hairline edge, no card chrome.
class SolidCard extends StatelessWidget {
  const SolidCard({super.key, required this.child, this.onTap, this.padding});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.32),
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: padding ?? const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
              width: 1,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.song,
    required this.playing,
    required this.onTap,
    this.onMore,
    this.index,
  });
  final Song song;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback? onMore;
  final int? index;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: playing
          ? scheme.primary.withValues(alpha: 0.20)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: Colors.white.withValues(alpha: 0.09),
                width: 1,
              ),
            ),
          ),
          child: Row(
            children: [
              if (index != null) ...[
                SizedBox(
                  width: 34,
                  child: Text(
                    '${index! + 1}'.padLeft(2, '0'),
                    style: TextStyle(
                      color: playing
                          ? scheme.primary
                          : Colors.white.withValues(alpha: 0.45),
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
              Artwork(song: song, size: 50, radius: 6),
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
                        fontWeight: FontWeight.w700,
                        color: playing ? scheme.primary : Colors.white,
                      ),
                    ),
                    Text(
                      '${song.artist} — ${song.album}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              if (playing)
                Icon(Icons.graphic_eq_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                fmtDuration(song.duration),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (onMore != null)
                IconButton(
                  icon: const Icon(
                    Icons.more_horiz_rounded,
                    color: Colors.white70,
                  ),
                  onPressed: onMore,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
