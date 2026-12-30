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

/// Animated solid-colour backdrop. Every song morphs these colours
/// (artwork seed), so the whole app changes appearance per song and
/// the glass always has saturated colour to bend. No gradients.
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
    final base = shift(0, 0.55, 0.07);
    final shapes = [
      (shift(0, 0.85, 0.32), const Offset(-90, -70), 340.0),
      (shift(55, 0.80, 0.30), const Offset(230, 90), 300.0),
      (shift(-55, 0.85, 0.28), const Offset(-120, 430), 320.0),
      (shift(130, 0.75, 0.26), const Offset(250, 620), 340.0),
      (shift(200, 0.80, 0.30), const Offset(40, 860), 300.0),
    ];
    return AnimatedContainer(
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeInOut,
      color: base,
      child: Stack(
        children: [
          for (final (color, offset, size) in shapes)
            Positioned(
              left: offset.dx,
              top: offset.dy,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeInOut,
                width: size,
                height: size,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ),
        ],
      ),
    );
  }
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

/// Translucent solid card (content layer; floating chrome is glass).
class SolidCard extends StatelessWidget {
  const SolidCard({super.key, required this.child, this.onTap, this.padding});
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(22),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Container(
          padding: padding ?? const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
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
  });
  final Song song;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: SolidCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Artwork(song: song),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: playing ? scheme.primary : Colors.white,
                    ),
                  ),
                  Text(
                    '${song.artist} • ${song.album}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            if (playing) Icon(Icons.graphic_eq_rounded, color: scheme.primary),
            Text(
              fmtDuration(song.duration),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 13,
              ),
            ),
            if (onMore != null)
              IconButton(
                icon: const Icon(
                  Icons.more_vert_rounded,
                  color: Colors.white70,
                ),
                onPressed: onMore,
              ),
          ],
        ),
      ),
    );
  }
}
