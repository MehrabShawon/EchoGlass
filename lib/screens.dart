import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'glass.dart';
import 'models.dart';
import 'player.dart';
import 'player_screen.dart';

void openPlayer(BuildContext context, AppState state) {
  Navigator.of(context).push(
    PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 460),
      reverseTransitionDuration: const Duration(milliseconds: 340),
      pageBuilder: (_, anim, __) => PlayerScreen(state: state),
      transitionsBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween(begin: 0.9, end: 1.0).animate(curved),
            alignment: Alignment.bottomCenter,
            child: child,
          ),
        );
      },
    ),
  );
}

const _sheetShape = ContinuousRectangleBorder(
  borderRadius: BorderRadius.vertical(top: Radius.circular(72)),
);

void songMenu(BuildContext context, AppState state, Song song) {
  showModalBottomSheet(
    context: context,
    backgroundColor: state.isLight
        ? const Color(0xFFF4F7FB)
        : const Color(0xFF14161D),
    shape: _sheetShape,
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Artwork(song: song, size: 44),
            title: Text(song.title, style: TextStyle(color: context.fg)),
            subtitle: Text(
              '${song.artist} • ${song.album}',
              style: TextStyle(color: context.sub),
            ),
          ),
          ListTile(
            leading: Icon(
              state.player.favorites.contains(song.id)
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              color: context.fg,
            ),
            title: Text('Favorite', style: TextStyle(color: context.fg)),
            onTap: () {
              state.player.toggleFavorite(song.id);
              state.saveFavorites();
              Navigator.pop(sheetCtx);
            },
          ),
          ListTile(
            leading: Icon(Icons.playlist_add_rounded, color: context.fg),
            title: Text('Add to playlist', style: TextStyle(color: context.fg)),
            onTap: () {
              Navigator.pop(sheetCtx);
              addToPlaylist(context, state, song);
            },
          ),
          ListTile(
            leading: Icon(Icons.info_outline_rounded, color: context.fg),
            title: Text('Song details', style: TextStyle(color: context.fg)),
            onTap: () {
              Navigator.pop(sheetCtx);
              showDialog(
                context: context,
                builder: (_) => AlertDialog(
                  backgroundColor: state.isLight
                      ? const Color(0xFFF4F7FB)
                      : const Color(0xFF14161D),
                  shape: ContinuousRectangleBorder(
                    borderRadius: BorderRadius.circular(64),
                  ),
                  title: Text(song.title, style: TextStyle(color: context.fg)),
                  content: Text(
                    'Artist: ${song.artist}\nAlbum: ${song.album}\n'
                    'Duration: ${fmtDuration(song.duration)}\n'
                    '${song.genre.isNotEmpty ? 'Genre: ${song.genre}\n' : ''}'
                    '${song.year > 0 ? 'Year: ${song.year}\n' : ''}'
                    'Folder: ${song.folder}',
                    style: TextStyle(color: context.sub),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
}

void addToPlaylist(BuildContext context, AppState state, Song song) {
  final controller = TextEditingController();
  showModalBottomSheet(
    context: context,
    backgroundColor: state.isLight
        ? const Color(0xFFF4F7FB)
        : const Color(0xFF14161D),
    shape: _sheetShape,
    builder: (sheetCtx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Add to playlist',
              style: TextStyle(
                color: context.fg,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            for (final p in state.playlists)
              ListTile(
                leading: Icon(Icons.layers_rounded, color: context.fg),
                title: Text(p.name, style: TextStyle(color: context.fg)),
                subtitle: Text(
                  '${p.songIds.length} songs',
                  style: TextStyle(color: context.sub),
                ),
                onTap: () {
                  if (!p.songIds.contains(song.id)) p.songIds.add(song.id);
                  state.savePlaylists();
                  Navigator.pop(sheetCtx);
                },
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    style: TextStyle(color: context.fg),
                    decoration: InputDecoration(
                      hintText: 'New playlist name',
                      hintStyle: TextStyle(color: context.sub),
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: () {
                    final name = controller.text.trim();
                    if (name.isEmpty) return;
                    state.playlists.add(
                      Playlist(name: name, songIds: [song.id]),
                    );
                    state.savePlaylists();
                    Navigator.pop(sheetCtx);
                  },
                  child: const Text('Create'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// Screen heading: kicker + title, with a circle accent.
Widget orbitTitle(BuildContext context, String kicker, String title) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 8, 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Kicker(kicker),
              const SizedBox(height: 4),
              Text(
                title,
                style: TextStyle(
                  color: context.fg,
                  fontSize: 40,
                  height: 1.0,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -1.0,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget sectionLabel(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.fromLTRB(22, 26, 8, 12),
  child: Row(
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: context.fg, shape: BoxShape.circle),
      ),
      const SizedBox(width: 10),
      Text(
        text,
        style: TextStyle(
          color: context.fg,
          fontSize: 21,
          fontWeight: FontWeight.w900,
          letterSpacing: -0.4,
        ),
      ),
    ],
  ),
);

/// Rotating artwork disc with a glass centre orb — the orbit stage.
class DiscStage extends StatefulWidget {
  const DiscStage({
    super.key,
    required this.state,
    required this.song,
    this.size = 250,
  });
  final AppState state;
  final Song song;
  final double size;

  @override
  State<DiscStage> createState() => _DiscStageState();
}

class _DiscStageState extends State<DiscStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 28),
  )..repeat();

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Orbit rings around the disc.
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: context.fg.withValues(alpha: 0.35),
                width: 2,
              ),
            ),
          ),
          Container(
            width: size - 26,
            height: size - 26,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: context.fg.withValues(alpha: 0.18),
                width: 10,
              ),
            ),
          ),
          StreamBuilder<bool>(
            stream: widget.state.player.playing,
            builder: (_, snap) {
              final playing =
                  (snap.data ?? false) &&
                  widget.state.player.current?.id == widget.song.id;
              if (playing && !_spin.isAnimating) _spin.repeat();
              if (!playing && _spin.isAnimating) _spin.stop();
              return RotationTransition(
                turns: _spin,
                child: Artwork(
                  song: widget.song,
                  size: size - 44,
                  radius: (size - 44) / 2,
                ),
              );
            },
          ),
          // Glass centre orb: play / pause.
          StreamBuilder<bool>(
            stream: widget.state.player.playing,
            builder: (_, snap) {
              final playing =
                  (snap.data ?? false) &&
                  widget.state.player.current?.id == widget.song.id;
              return GlassOrb(
                state: widget.state,
                icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 72,
                iconSize: 36,
                onTap: () {
                  HapticFeedback.mediumImpact();
                  if (widget.state.player.current?.id == widget.song.id) {
                    widget.state.player.toggle();
                  } else {
                    widget.state.player.playQueue([widget.song], 0);
                  }
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final songs = state.songs;
    final recent = [...songs]
      ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
    final albums = state.groupBy((s) => s.album);
    final hero =
        state.player.current ?? (recent.isNotEmpty ? recent.first : null);
    final favs = songs
        .where((s) => state.player.favorites.contains(s.id))
        .toList();
    return ListView(
      padding: const EdgeInsets.only(bottom: 170),
      children: [
        if (hero != null) ...[
          const SizedBox(height: 6),
          Center(
            child: DiscStage(state: state, song: hero),
          ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                Kicker(
                  state.player.current != null ? 'Now orbiting' : 'Start here',
                ),
                const SizedBox(height: 6),
                Text(
                  hero.title,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.fg,
                    fontSize: 27,
                    height: 1.1,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${hero.artist} • ${hero.album}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.fg.withValues(alpha: 0.65),
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          // Glass transport orbs. Shifted left clear of the
          // floating rail (64 wide + 12 margin) and spanning the
          // exact same left/right extent as the Favorites/Recent
          // row below (1.0.6).
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 84, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                GlassOrb(
                  state: state,
                  icon: Icons.shuffle_rounded,
                  size: 54,
                  active: state.player.shuffle,
                  onTap: () => state.player.setShuffle(!state.player.shuffle),
                ),
                GlassOrb(
                  state: state,
                  icon: Icons.skip_previous_rounded,
                  size: 62,
                  iconSize: 32,
                  onTap: state.player.previous,
                ),
                GlassOrb(
                  state: state,
                  icon: Icons.skip_next_rounded,
                  size: 62,
                  iconSize: 32,
                  onTap: state.player.next,
                ),
                GlassOrb(
                  state: state,
                  icon: state.player.favorites.contains(hero.id)
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 54,
                  active: state.player.favorites.contains(hero.id),
                  onTap: () {
                    state.player.toggleFavorite(hero.id);
                    state.saveFavorites();
                  },
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 22),
        // Glass quick chips: same left/right extent as the
        // transport row above, clear of the rail (1.0.6).
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 84, 0),
          child: Row(
            children: [
              Expanded(
                child: GlassChip(
                  state: state,
                  label: 'Favorites',
                  icon: Icons.favorite_rounded,
                  expand: true,
                  onTap: favs.isEmpty
                      ? null
                      : () => state.player.playQueue(favs, 0),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassChip(
                  state: state,
                  label: 'Recent',
                  icon: Icons.history_rounded,
                  expand: true,
                  onTap: recent.isEmpty
                      ? null
                      : () => state.player.playQueue(recent, 0),
                ),
              ),
            ],
          ),
        ),
        if (albums.isNotEmpty) ...[
          sectionLabel(context, 'Album orbits'),
          SizedBox(
            height: 196,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: albums.length,
              itemBuilder: (_, i) {
                final entry = albums.entries.elementAt(i);
                final first = entry.value.first;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: GestureDetector(
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SongListScreen(
                          state: state,
                          title: entry.key,
                          songs: entry.value,
                        ),
                      ),
                    ),
                    child: SizedBox(
                      width: 150,
                      child: Stack(
                        children: [
                          Artwork(song: first, size: 150, radius: 34),
                          Positioned(
                            left: 8,
                            right: 8,
                            bottom: 8,
                            child: GlassSurface(
                              radius: 24,
                              style: state.glass,
                              shadow: false,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.key,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: context.fg,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 14,
                                      ),
                                    ),
                                    Text(
                                      '${entry.value.length} songs',
                                      style: TextStyle(
                                        color: context.fg.withValues(
                                          alpha: 0.7,
                                        ),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        sectionLabel(context, 'Up next'),
        for (var i = 0; i < math.min(songs.length, 10); i++)
          GlassSongRow(
            state: state,
            song: songs[i],
            playing: state.player.current?.id == songs[i].id,
            onTap: () => state.player.playQueue(songs, i),
            onMore: () => songMenu(context, state, songs[i]),
          ),
      ],
    );
  }
}

class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key, required this.state});
  final AppState state;

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  String sort = 'Title';
  static const sorts = ['Title', 'Artist', 'Album', 'Duration', 'Recent'];

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    var songs = [...state.filtered]
      ..sort(
        (a, b) => switch (sort) {
          'Artist' => a.artist.compareTo(b.artist),
          'Album' => a.album.compareTo(b.album),
          'Duration' => b.durationMs.compareTo(a.durationMs),
          'Recent' => b.dateAdded.compareTo(a.dateAdded),
          _ => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        },
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        orbitTitle(
          context,
          '${songs.length} tracks • swipe right to favorite',
          'Songs',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: GlassSurface(
            radius: 32,
            style: state.glass,
            shadow: false,
            child: TextField(
              style: TextStyle(color: context.fg, fontSize: 16),
              decoration: InputDecoration(
                hintText: 'Search songs, artists, albums…',
                hintStyle: TextStyle(color: context.sub),
                prefixIcon: Icon(Icons.search_rounded, color: context.sub),
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: 17),
              ),
              onChanged: (v) => setState(() => state.query = v),
            ),
          ),
        ),
        // Glass sort chips.
        SizedBox(
          height: 64,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
            children: [
              for (final s in sorts)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: GlassChip(
                    state: state,
                    label: s,
                    active: sort == s,
                    onTap: () => setState(() => sort = s),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 170, top: 4),
            itemCount: songs.length,
            itemBuilder: (_, i) {
              final song = songs[i];
              final fav = state.player.favorites.contains(song.id);
              return Dismissible(
                key: ValueKey('song-${song.id}'),
                direction: DismissDirection.startToEnd,
                background: Container(
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  decoration: ShapeDecoration(
                    color: const Color(0xFFEC4899),
                    shape: ContinuousRectangleBorder(
                      borderRadius: BorderRadius.circular(64),
                    ),
                  ),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.only(left: 26),
                  child: Icon(
                    fav
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: context.fg,
                    size: 28,
                  ),
                ),
                confirmDismiss: (_) async {
                  state.player.toggleFavorite(song.id);
                  state.saveFavorites();
                  return false;
                },
                child: GlassSongRow(
                  state: state,
                  song: song,
                  playing: state.player.current?.id == song.id,
                  onTap: () => state.player.playQueue(songs, i),
                  onMore: () => songMenu(context, state, song),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

enum GroupMode { albums, artists, folders, genres }

class GroupScreen extends StatelessWidget {
  const GroupScreen({super.key, required this.state, required this.mode});
  final AppState state;
  final GroupMode mode;

  String _key(Song s) => switch (mode) {
    GroupMode.albums => s.album,
    GroupMode.artists => s.artist,
    GroupMode.folders =>
      s.folder.isEmpty
          ? 'Unknown folder'
          : s.folder.split('/').where((e) => e.isNotEmpty).lastOrNull ??
                s.folder,
    GroupMode.genres => s.genre.isEmpty ? 'Unknown genre' : s.genre,
  };

  String get _title => switch (mode) {
    GroupMode.albums => 'Albums',
    GroupMode.artists => 'Artists',
    GroupMode.folders => 'Folders',
    GroupMode.genres => 'Genres',
  };

  @override
  Widget build(BuildContext context) {
    final groups = state.groupBy(_key).entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    final width = MediaQuery.sizeOf(context).width - 78;
    final tile = (width - 44) / 2;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: orbitTitle(
            context,
            '${groups.length} ${_title.toLowerCase()}',
            _title,
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 84, 170),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 14,
              crossAxisSpacing: 12,
              mainAxisExtent: tile + 8,
            ),
            itemCount: groups.length,
            itemBuilder: (_, i) {
              final entry = groups[i];
              final first = entry.value.first;
              // Squircle tile, glass label bar, glass count badge.
              return GestureDetector(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SongListScreen(
                      state: state,
                      title: entry.key,
                      songs: entry.value,
                    ),
                  ),
                ),
                child: Stack(
                  children: [
                    Artwork(song: first, size: tile, radius: 38),
                    Positioned(
                      top: 10,
                      right: 10,
                      child: GlassSurface(
                        radius: 20,
                        style: state.glass,
                        shadow: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 5,
                          ),
                          child: Text(
                            '${entry.value.length}',
                            style: TextStyle(
                              color: context.fg,
                              fontWeight: FontWeight.w900,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 9,
                      right: 9,
                      bottom: 9,
                      child: GlassSurface(
                        radius: 26,
                        style: state.glass,
                        shadow: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.key,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: context.fg,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                mode == GroupMode.albums
                                    ? first.artist
                                    : '${entry.value.length} songs',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: context.fg.withValues(alpha: 0.7),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class SongListScreen extends StatelessWidget {
  const SongListScreen({
    super.key,
    required this.state,
    required this.title,
    required this.songs,
  });
  final AppState state;
  final String title;
  final List<Song> songs;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GlassBackdrop(
        captureKey: Object.hash(state.background, state.seed, title),
        child: Stack(
          children: [
            // Capture ONLY backdrop shapes (1.0.6) — see glass.dart.
            Positioned.fill(
              child: GlassCaptureArea(
                child: OrbitalBackdrop(
                  seed: state.seed,
                  visual: state.background,
                  word: title,
                ),
              ),
            ),
            Positioned.fill(
              child: SafeArea(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          const SizedBox(height: 8),
                          if (songs.isNotEmpty)
                            DiscStage(
                              state: state,
                              song: songs.first,
                              size: 220,
                            ),
                          const SizedBox(height: 16),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              title,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: context.fg,
                                fontSize: 34,
                                height: 1.05,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.8,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Kicker('${songs.length} songs'),
                          const SizedBox(height: 18),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              GlassChip(
                                state: state,
                                label: 'Play all',
                                icon: Icons.play_arrow_rounded,
                                onTap: songs.isEmpty
                                    ? null
                                    : () => state.player.playQueue(songs, 0),
                              ),
                              const SizedBox(width: 12),
                              GlassChip(
                                state: state,
                                label: 'Shuffle',
                                icon: Icons.shuffle_rounded,
                                onTap: songs.isEmpty
                                    ? null
                                    : () => state.player.playQueue(
                                        [...songs]..shuffle(),
                                        0,
                                      ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                        ],
                      ),
                    ),
                    SliverList.builder(
                      itemCount: songs.length,
                      itemBuilder: (_, i) => GlassSongRow(
                        state: state,
                        song: songs[i],
                        playing: state.player.current?.id == songs[i].id,
                        onTap: () => state.player.playQueue(songs, i),
                        onMore: () => songMenu(context, state, songs[i]),
                      ),
                    ),
                    const SliverToBoxAdapter(child: SizedBox(height: 70)),
                  ],
                ),
              ),
            ),
            // Glass back orb.
            Positioned(
              top: 0,
              left: 16,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: GlassOrb(
                    state: state,
                    icon: Icons.arrow_back_rounded,
                    size: 52,
                    onTap: () => Navigator.pop(context),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PlaylistsScreen extends StatelessWidget {
  const PlaylistsScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final byId = {for (final s in state.songs) s.id: s};
    final favorites = state.songs
        .where((s) => state.player.favorites.contains(s.id))
        .toList();
    final mostPlayed =
        state.songs
            .where((s) => (state.player.playCounts[s.id] ?? 0) > 0)
            .toList()
          ..sort(
            (a, b) => (state.player.playCounts[b.id] ?? 0).compareTo(
              state.player.playCounts[a.id] ?? 0,
            ),
          );
    final recent = [...state.songs]
      ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
    final recentTop = recent.take(50).toList();
    void open(String title, List<Song> songs) => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SongListScreen(state: state, title: title, songs: songs),
      ),
    );

    Widget glassCard({
      required String title,
      required int count,
      required Color color,
      required IconData icon,
      required VoidCallback? onTap,
      VoidCallback? onDelete,
    }) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: GestureDetector(
          onTap: onTap,
          child: GlassSurface(
            radius: 34,
            style: state.glass,
            shadow: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: ShapeDecoration(
                      color: color,
                      shape: ContinuousRectangleBorder(
                        borderRadius: BorderRadius.circular(48),
                      ),
                    ),
                    child: Icon(icon, color: context.fg, size: 30),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: context.fg,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          '$count songs',
                          style: TextStyle(
                            color: context.fg.withValues(alpha: 0.65),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onDelete != null)
                    IconButton(
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: context.sub,
                      ),
                      onPressed: onDelete,
                    ),
                  Icon(Icons.arrow_forward_rounded, color: context.sub),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 170),
      children: [
        orbitTitle(context, 'Your collections', 'Lists'),
        const SizedBox(height: 18),
        glassCard(
          title: 'Most played',
          count: mostPlayed.length,
          color: const Color(0xFFF59E0B),
          icon: Icons.local_fire_department_rounded,
          onTap: mostPlayed.isEmpty
              ? null
              : () => open('Most played', mostPlayed),
        ),
        glassCard(
          title: 'Recently added',
          count: recentTop.length,
          color: const Color(0xFF0EA5E9),
          icon: Icons.new_releases_rounded,
          onTap: recentTop.isEmpty
              ? null
              : () => open('Recently added', recentTop),
        ),
        glassCard(
          title: 'Favorites',
          count: favorites.length,
          color: const Color(0xFFEC4899),
          icon: Icons.favorite_rounded,
          onTap: favorites.isEmpty ? null : () => open('Favorites', favorites),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(
            children: [
              GlassChip(
                state: state,
                label: 'Import .m3u',
                icon: Icons.file_open_rounded,
                onTap: () async {
                  final text = await pickTextFile();
                  if (text == null || !context.mounted) return;
                  final songs = parseM3u(text, state.songs);
                  if (songs.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('No matching songs in that .m3u'),
                      ),
                    );
                    return;
                  }
                  state.playlists.add(
                    Playlist(
                      name: 'Imported ${state.playlists.length + 1}',
                      songIds: songs.map((e) => e.id).toList(),
                    ),
                  );
                  state.savePlaylists();
                },
              ),
            ],
          ),
        ),
        for (final p in state.playlists)
          glassCard(
            title: p.name,
            count: p.songIds.length,
            color: Theme.of(context).colorScheme.primary,
            icon: Icons.layers_rounded,
            onTap: () => open(
              p.name,
              p.songIds.map((id) => byId[id]).whereType<Song>().toList(),
            ),
            onDelete: () {
              state.playlists.remove(p);
              state.savePlaylists();
            },
          ),
        for (final p in state.playlists)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: GlassChip(
              state: state,
              label: 'Export ${p.name} (.m3u)',
              icon: Icons.ios_share_rounded,
              onTap: () async {
                final songs = p.songIds
                    .map((id) => byId[id])
                    .whereType<Song>()
                    .toList();
                await saveTextFile(
                  '${p.name}.m3u',
                  exportM3u(songs, name: p.name),
                );
              },
            ),
          ),
        if (state.playlists.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: GlassPanel(
              state: state,
              child: Text(
                'No playlists yet. Long-press a song → Add to playlist.',
                style: TextStyle(color: context.sub),
              ),
            ),
          ),
      ],
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    Widget panel(String kicker, Widget child) => Padding(
      // Right inset clears the floating rail so toggles/sliders
      // at the panel's right edge stay tappable (1.0.6).
      padding: const EdgeInsets.fromLTRB(16, 0, 84, 14),
      child: GlassPanel(
        state: state,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Kicker(kicker), const SizedBox(height: 12), child],
        ),
      ),
    );
    return ListView(
      padding: const EdgeInsets.only(bottom: 170),
      children: [
        orbitTitle(context, 'Orbital v1.0.7', 'Studio'),
        const SizedBox(height: 18),

        panel(
          'Appearance',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final m in AppearanceMode.values)
                    GlassChip(
                      state: state,
                      label: m.name[0].toUpperCase() + m.name.substring(1),
                      active: state.appearanceMode == m,
                      onTap: () => state.setAppearanceMode(m),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Kicker(state.isLight ? 'Light background' : 'Dark background'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final b
                      in (state.isLight ? lightBackgrounds : darkBackgrounds))
                    GlassChip(
                      state: state,
                      label: b.label,
                      active: state.background == b,
                      onTap: () => state.setBackground(b),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Per-song theming',
                  style: TextStyle(
                    color: context.fg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  'Colours follow each song',
                  style: TextStyle(color: context.sub),
                ),
                value: state.perSongTheming,
                onChanged: state.setPerSongTheming,
              ),
              const SizedBox(height: 4),
              const Kicker('Accent'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  GlassChip(
                    state: state,
                    label: 'Auto',
                    active: state.fixedAccent == null,
                    onTap: () => state.setFixedAccent(null),
                  ),
                  for (final c in const [
                    Color(0xFF7C3AED),
                    Color(0xFF2563EB),
                    Color(0xFF0EA5E9),
                    Color(0xFF14B8A6),
                    Color(0xFF22C55E),
                    Color(0xFFF59E0B),
                    Color(0xFFEA580C),
                    Color(0xFFEC4899),
                  ])
                    GestureDetector(
                      onTap: () => state.setFixedAccent(c),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: state.fixedAccent == c
                                ? context.fg
                                : Colors.transparent,
                            width: 3,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        panel(
          'Liquid glass',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  GlassOrb(
                    state: state,
                    icon: Icons.blur_circular_rounded,
                    size: 58,
                    iconSize: 30,
                    onTap: () {},
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      '${(state.glassIntensity * 100).round()}% — '
                      '${state.glassIntensity < 0.35 ? 'clear liquid' : 'frosted'}',
                      style: TextStyle(
                        color: context.fg,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              Slider(
                value: state.glassIntensity,
                min: 0.05,
                max: 1.0,
                onChanged: state.setGlass,
              ),
              Text(
                'Glass engine: $glassStatus',
                style: TextStyle(color: context.sub, fontSize: 13),
              ),
            ],
          ),
        ),
        panel(
          'Glass rail — choose 2–5 · Studio always in the header',
          Column(
            children: [
              for (final s in Section.values.where(
                (s) => s != Section.settings,
              ))
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(s.icon, color: context.fg),
                  title: Text(
                    s.label,
                    style: TextStyle(
                      color: context.fg,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  value: state.pill.contains(s),
                  onChanged: (v) {
                    final next = [...state.pill];
                    if (v) {
                      if (next.length >= 5) return;
                      next.add(s);
                    } else {
                      if (next.length <= 2) return;
                      next.remove(s);
                    }
                    state.setPill(next);
                  },
                ),
            ],
          ),
        ),
        panel(
          'Library',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${state.songs.length} songs • 100% offline',
                style: TextStyle(color: context.sub),
              ),
              const SizedBox(height: 14),
              GlassChip(
                state: state,
                label: 'Rescan library',
                icon: Icons.refresh_rounded,
                onTap: state.rescan,
              ),
            ],
          ),
        ),
        panel(
          'Playback',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                state.player.crossfadeSecs == 0
                    ? 'Crossfade off (gapless queue)'
                    : 'Crossfade ${state.player.crossfadeSecs.toStringAsFixed(0)}s',
                style: TextStyle(
                  color: context.fg,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Slider(
                value: state.player.crossfadeSecs,
                min: 0,
                max: 12,
                divisions: 12,
                onChanged: state.setCrossfade,
              ),
            ],
          ),
        ),
        panel(
          'Your Orbital',
          Builder(
            builder: (context) {
              final plays = state.player.playCounts.values.fold<int>(
                0,
                (a, b) => a + b,
              );
              final albums = state.songs.map((s) => s.album).toSet().length;
              final artists = state.songs.map((s) => s.artist).toSet().length;
              Song? top;
              var topCount = 0;
              for (final s in state.songs) {
                final c = state.player.playCounts[s.id] ?? 0;
                if (c > topCount) {
                  topCount = c;
                  top = s;
                }
              }
              return Text(
                '${state.songs.length} songs • $albums albums • $artists artists\n'
                '$plays plays${top == null ? '' : ' • Top: ${top.title} ($topCount)'}',
                style: TextStyle(color: context.sub, height: 1.5),
              );
            },
          ),
        ),
        panel(
          'About',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Orbital — liquid glass, letter-synced lyrics, '
                '100% offline.',
                style: TextStyle(color: context.sub, height: 1.4),
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () =>
                    openExternalUrl('https://github.com/MehrabShawon/Orbital'),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.open_in_new_rounded,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'github.com/MehrabShawon/Orbital',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
