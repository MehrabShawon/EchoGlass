import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app.dart';
import 'glass.dart';
import 'models.dart';
import 'player_screen.dart';

void openPlayer(BuildContext context, AppState state) {
  Navigator.of(context).push(
    PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (_, anim, __) => PlayerScreen(state: state),
      transitionsBuilder: (_, anim, __, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween(begin: 0.92, end: 1.0).animate(curved),
            alignment: Alignment.bottomRight,
            child: child,
          ),
        );
      },
    ),
  );
}

void songMenu(BuildContext context, AppState state, Song song) {
  showModalBottomSheet(
    context: context,
    backgroundColor: const Color(0xFF14161D),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Artwork(song: song, size: 44),
            title: Text(
              song.title,
              style: const TextStyle(color: Colors.white),
            ),
            subtitle: Text(
              '${song.artist} • ${song.album}',
              style: const TextStyle(color: Colors.white60),
            ),
          ),
          ListTile(
            leading: Icon(
              state.player.favorites.contains(song.id)
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              color: Colors.white,
            ),
            title: const Text(
              'Favorite',
              style: TextStyle(color: Colors.white),
            ),
            onTap: () {
              state.player.toggleFavorite(song.id);
              state.saveFavorites();
              Navigator.pop(sheetCtx);
            },
          ),
          ListTile(
            leading: const Icon(
              Icons.playlist_add_rounded,
              color: Colors.white,
            ),
            title: const Text(
              'Add to playlist',
              style: TextStyle(color: Colors.white),
            ),
            onTap: () {
              Navigator.pop(sheetCtx);
              addToPlaylist(context, state, song);
            },
          ),
          ListTile(
            leading: const Icon(
              Icons.info_outline_rounded,
              color: Colors.white,
            ),
            title: const Text(
              'Song details',
              style: TextStyle(color: Colors.white),
            ),
            onTap: () {
              Navigator.pop(sheetCtx);
              showDialog(
                context: context,
                builder: (_) => AlertDialog(
                  backgroundColor: const Color(0xFF14161D),
                  title: Text(
                    song.title,
                    style: const TextStyle(color: Colors.white),
                  ),
                  content: Text(
                    'Artist: ${song.artist}\nAlbum: ${song.album}\n'
                    'Duration: ${fmtDuration(song.duration)}\n'
                    '${song.genre.isNotEmpty ? 'Genre: ${song.genre}\n' : ''}'
                    '${song.year > 0 ? 'Year: ${song.year}\n' : ''}'
                    'Folder: ${song.folder}',
                    style: const TextStyle(color: Colors.white70),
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
    backgroundColor: const Color(0xFF14161D),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetCtx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Add to playlist',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            for (final p in state.playlists)
              ListTile(
                leading: const Icon(
                  Icons.queue_music_rounded,
                  color: Colors.white,
                ),
                title: Text(
                  p.name,
                  style: const TextStyle(color: Colors.white),
                ),
                subtitle: Text(
                  '${p.songIds.length} songs',
                  style: const TextStyle(color: Colors.white60),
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
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      hintText: 'New playlist name',
                      hintStyle: TextStyle(color: Colors.white38),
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

Widget sectionHeader(String title, IconData icon, Color color) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 30, 20, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 26,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.5,
            ),
          ),
        ),
        Container(width: 34, height: 5, color: color),
      ],
    ),
  );
}

/// Big editorial screen title block.
Widget bigTitle(String kicker, String title, {Widget? trailing}) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 22, 20, 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Kicker(kicker),
              const SizedBox(height: 6),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 46,
                  height: 1.0,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -1.2,
                ),
              ),
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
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
    final scheme = Theme.of(context).colorScheme;
    final hero =
        state.player.current ?? (recent.isNotEmpty ? recent.first : null);
    final width = MediaQuery.sizeOf(context).width;
    return ListView(
      padding: const EdgeInsets.only(bottom: 180),
      children: [
        bigTitle(
          'Offline library • ${songs.length} songs',
          'Echo\nGlass.',
          trailing: IconButton(
            icon: const Icon(
              Icons.shuffle_rounded,
              color: Colors.white,
              size: 28,
            ),
            tooltip: 'Shuffle all',
            onPressed: songs.isEmpty
                ? null
                : () => state.player.playQueue([...songs]..shuffle(), 0),
          ),
        ),
        if (hero != null) ...[
          const SizedBox(height: 14),
          // Artwork-forward hero with a floating glass play bar over it.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Stack(
              children: [
                Artwork(song: hero, size: width - 40, radius: 4),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 14,
                  child: GlassSurface(
                    radius: 30,
                    style: state.glass,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 10, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Kicker(
                                  state.player.current != null
                                      ? 'Now playing'
                                      : 'Start here',
                                ),
                                Text(
                                  hero.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  hero.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                          StreamBuilder<bool>(
                            stream: state.player.playing,
                            builder: (_, snap) => IconButton(
                              iconSize: 34,
                              icon: Icon(
                                (snap.data ?? false) &&
                                        state.player.current?.id == hero.id
                                    ? Icons.pause_circle_filled_rounded
                                    : Icons.play_circle_filled_rounded,
                                color: Colors.white,
                              ),
                              onPressed: () {
                                if (state.player.current?.id == hero.id) {
                                  state.player.toggle();
                                } else {
                                  state.player.playQueue(recent, 0);
                                }
                              },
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
        ],
        // Solid colour quick-action strip.
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          child: Row(
            children: [
              _quick(
                context,
                'Shuffle',
                Icons.shuffle_rounded,
                scheme.primary,
                songs.isEmpty
                    ? null
                    : () => state.player.playQueue([...songs]..shuffle(), 0),
              ),
              const SizedBox(width: 10),
              _quick(
                context,
                'Favorites',
                Icons.favorite_rounded,
                const Color(0xFFEC4899),
                () {
                  final favs = songs
                      .where((s) => state.player.favorites.contains(s.id))
                      .toList();
                  if (favs.isNotEmpty) state.player.playQueue(favs, 0);
                },
              ),
              const SizedBox(width: 10),
              _quick(
                context,
                'Recent',
                Icons.history_rounded,
                scheme.tertiary,
                recent.isEmpty ? null : () => state.player.playQueue(recent, 0),
              ),
            ],
          ),
        ),
        if (albums.isNotEmpty) ...[
          sectionHeader('Albums', Icons.album_rounded, scheme.secondary),
          SizedBox(
            height: 216,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: albums.length,
              itemBuilder: (_, i) {
                final entry = albums.entries.elementAt(i);
                final first = entry.value.first;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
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
                      width: 156,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Artwork(song: first, size: 156, radius: 4),
                          const SizedBox(height: 8),
                          Text(
                            entry.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${first.artist} • ${entry.value.length}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white60,
                              fontSize: 13,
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
        sectionHeader('The chart', Icons.bolt_rounded, scheme.tertiary),
        for (var i = 0; i < math.min(songs.length, 10); i++)
          SongRow(
            song: songs[i],
            index: i,
            playing: state.player.current?.id == songs[i].id,
            onTap: () => state.player.playQueue(songs, i),
            onMore: () => songMenu(context, state, songs[i]),
          ),
      ],
    );
  }

  Widget _quick(
    BuildContext context,
    String label,
    IconData icon,
    Color color,
    VoidCallback? onTap,
  ) {
    return Expanded(
      child: Material(
        color: color,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(
              children: [
                Icon(icon, color: Colors.white),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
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

class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key, required this.state});
  final AppState state;

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  String sort = 'Title';

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    var songs = [...state.filtered]
      ..sort(
        (a, b) => switch (sort) {
          'Artist' => a.artist.compareTo(b.artist),
          'Album' => a.album.compareTo(b.album),
          'Duration' => b.durationMs.compareTo(a.durationMs),
          'Recently added' => b.dateAdded.compareTo(a.dateAdded),
          _ => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        },
      );
    return Column(
      children: [
        bigTitle('${songs.length} tracks • swipe right to favorite', 'Songs'),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
          child: GlassSurface(
            radius: 30,
            style: state.glass,
            child: TextField(
              style: const TextStyle(color: Colors.white, fontSize: 16),
              decoration: const InputDecoration(
                hintText: 'Search songs, artists, albums…',
                hintStyle: TextStyle(color: Colors.white54),
                prefixIcon: Icon(Icons.search_rounded, color: Colors.white70),
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(vertical: 16),
              ),
              onChanged: (v) => setState(() => state.query = v),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              const Kicker('Sort'),
              const Spacer(),
              PopupMenuButton<String>(
                initialValue: sort,
                onSelected: (v) => setState(() => sort = v),
                itemBuilder: (_) => [
                  for (final s in [
                    'Title',
                    'Artist',
                    'Album',
                    'Duration',
                    'Recently added',
                  ])
                    PopupMenuItem(value: s, child: Text(s)),
                ],
                child: Row(
                  children: [
                    Text(
                      sort,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Icon(
                      Icons.arrow_drop_down_rounded,
                      color: Colors.white70,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 180, top: 6),
            itemCount: songs.length,
            itemBuilder: (_, i) {
              final song = songs[i];
              final fav = state.player.favorites.contains(song.id);
              return Dismissible(
                key: ValueKey('song-${song.id}'),
                direction: DismissDirection.startToEnd,
                background: Container(
                  color: const Color(0xFFEC4899),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.only(left: 24),
                  child: Icon(
                    fav
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
                confirmDismiss: (_) async {
                  state.player.toggleFavorite(song.id);
                  state.saveFavorites();
                  return false;
                },
                child: SongRow(
                  song: song,
                  index: i,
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

class GroupScreen extends StatelessWidget {
  const GroupScreen({super.key, required this.state, required this.byAlbum});
  final AppState state;
  final bool byAlbum;

  @override
  Widget build(BuildContext context) {
    final groups =
        state.groupBy((s) => byAlbum ? s.album : s.artist).entries.toList()
          ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    final width = MediaQuery.sizeOf(context).width;
    final tile = (width - 52) / 2;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: bigTitle(
            '${groups.length} ${byAlbum ? 'albums' : 'artists'}',
            byAlbum ? 'Albums' : 'Artists',
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 180),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 22,
              crossAxisSpacing: 12,
              mainAxisExtent: tile + 52,
            ),
            itemCount: groups.length,
            itemBuilder: (_, i) {
              final entry = groups[i];
              final first = entry.value.first;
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      children: [
                        Artwork(song: first, size: tile, radius: 4),
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            color: Colors.black.withValues(alpha: 0.65),
                            child: Text(
                              '${entry.value.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      entry.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      byAlbum ? first.artist : '${entry.value.length} songs',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 13,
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
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned.fill(child: ColourBackdrop(seed: state.player.seed)),
          GlassBackdrop(
            child: SafeArea(
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                              ),
                              onPressed: () => Navigator.pop(context),
                            ),
                            const Kicker('Collection'),
                          ],
                        ),
                        if (songs.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Stack(
                              children: [
                                Artwork(
                                  song: songs.first,
                                  size: width - 40,
                                  radius: 4,
                                ),
                                Positioned(
                                  left: 14,
                                  right: 14,
                                  bottom: 14,
                                  child: GlassSurface(
                                    radius: 30,
                                    style: state.glass,
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceEvenly,
                                      children: [
                                        TextButton.icon(
                                          onPressed: () =>
                                              state.player.playQueue(songs, 0),
                                          icon: const Icon(
                                            Icons.play_arrow_rounded,
                                            color: Colors.white,
                                          ),
                                          label: const Text(
                                            'Play all',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                        TextButton.icon(
                                          onPressed: () =>
                                              state.player.playQueue(
                                                [...songs]..shuffle(),
                                                0,
                                              ),
                                          icon: const Icon(
                                            Icons.shuffle_rounded,
                                            color: Colors.white,
                                          ),
                                          label: const Text(
                                            'Shuffle',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
                          child: Text(
                            title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 38,
                              height: 1.05,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.8,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Kicker('${songs.length} songs'),
                        ),
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                  SliverList.builder(
                    itemCount: songs.length,
                    itemBuilder: (_, i) => SongRow(
                      song: songs[i],
                      index: i,
                      playing: state.player.current?.id == songs[i].id,
                      onTap: () => state.player.playQueue(songs, i),
                      onMore: () => songMenu(context, state, songs[i]),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 60)),
                ],
              ),
            ),
          ),
        ],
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
    void open(String title, List<Song> songs) => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SongListScreen(state: state, title: title, songs: songs),
      ),
    );
    Widget row(
      String title,
      int count,
      Color color,
      IconData icon,
      VoidCallback? onTap, {
      VoidCallback? onDelete,
    }) {
      return Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  color: color,
                  child: Icon(icon, color: Colors.white, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        '$count songs',
                        style: const TextStyle(color: Colors.white60),
                      ),
                    ],
                  ),
                ),
                if (onDelete != null)
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.white60,
                    ),
                    onPressed: onDelete,
                  ),
                const Icon(Icons.arrow_forward_rounded, color: Colors.white54),
              ],
            ),
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 180),
      children: [
        bigTitle('Your collections', 'Playlists'),
        const SizedBox(height: 16),
        row(
          'Favorites',
          favorites.length,
          const Color(0xFFEC4899),
          Icons.favorite_rounded,
          favorites.isEmpty ? null : () => open('Favorites', favorites),
        ),
        for (final p in state.playlists)
          row(
            p.name,
            p.songIds.length,
            Theme.of(context).colorScheme.primary,
            Icons.queue_music_rounded,
            () => open(
              p.name,
              p.songIds.map((id) => byId[id]).whereType<Song>().toList(),
            ),
            onDelete: () {
              state.playlists.remove(p);
              state.savePlaylists();
            },
          ),
        if (state.playlists.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 28, 20, 0),
            child: Text(
              'No playlists yet. Use a song\'s menu → Add to playlist.',
              style: TextStyle(color: Colors.white60),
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
    Widget block(String kicker, Widget child) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [Kicker(kicker), const SizedBox(height: 10), child],
      ),
    );
    return ListView(
      padding: const EdgeInsets.only(bottom: 180),
      children: [
        bigTitle('EchoGlass v2.0.0', 'Settings'),
        block(
          'Liquid glass',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${(state.glassIntensity * 100).round()}% — '
                '${state.glassIntensity < 0.35 ? 'clear liquid' : 'frosted'}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Slider(
                value: state.glassIntensity,
                min: 0.05,
                max: 1.0,
                onChanged: state.setGlass,
              ),
              Text(
                'Glass engine: $glassStatus',
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
            ],
          ),
        ),
        block(
          'Navigation pill — choose 2–5, long-press pill anytime',
          Column(
            children: [
              for (final s in Section.values)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(s.icon, color: Colors.white),
                  title: Text(
                    s.label,
                    style: const TextStyle(
                      color: Colors.white,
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
        block(
          'Library',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${state.songs.length} songs • 100% offline',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: state.rescan,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Rescan library'),
              ),
            ],
          ),
        ),
        block(
          'About',
          const Text(
            'Rebuilt from scratch. Liquid glass optics translated from '
            'Morphe (GPL-3.0): Snell refraction, Cauchy dispersion, '
            'Schlick Fresnel over a captured backdrop.',
            style: TextStyle(color: Colors.white60),
          ),
        ),
      ],
    );
  }
}
