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
    padding: const EdgeInsets.fromLTRB(16, 22, 16, 10),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
        const SizedBox(width: 12),
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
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
    final artists = state.groupBy((s) => s.artist);
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.only(bottom: 170),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.graphic_eq_rounded,
                  color: Colors.white,
                  size: 30,
                ),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'EchoGlass',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'Offline • Liquid glass',
                      style: TextStyle(color: Colors.white60),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.shuffle_rounded, color: Colors.white),
                tooltip: 'Shuffle all',
                onPressed: songs.isEmpty
                    ? null
                    : () {
                        final shuffled = [...songs]..shuffle();
                        state.player.playQueue(shuffled, 0);
                      },
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: SolidCard(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _stat('${songs.length}', 'songs'),
                _stat('${albums.length}', 'albums'),
                _stat('${artists.length}', 'artists'),
                _stat(
                  '${state.player.playCounts.values.fold(0, (a, b) => a + b)}',
                  'plays',
                ),
              ],
            ),
          ),
        ),
        if (recent.isNotEmpty) ...[
          sectionHeader(
            'Recently added',
            Icons.new_releases_rounded,
            scheme.secondary,
          ),
          SizedBox(
            height: 190,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: math.min(recent.length, 12),
              itemBuilder: (_, i) {
                final s = recent[i];
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: SizedBox(
                    width: 140,
                    child: SolidCard(
                      padding: const EdgeInsets.all(12),
                      onTap: () => state.player.playQueue(recent, i),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Artwork(song: s, size: 112, radius: 16),
                          const SizedBox(height: 10),
                          Text(
                            s.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            s.artist,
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
        sectionHeader('Quick picks', Icons.bolt_rounded, scheme.tertiary),
        for (var i = 0; i < math.min(songs.length, 8); i++)
          SongRow(
            song: songs[i],
            playing: state.player.current?.id == songs[i].id,
            onTap: () => state.player.playQueue(songs, i),
            onMore: () => songMenu(context, state, songs[i]),
          ),
      ],
    );
  }

  Widget _stat(String value, String label) => Column(
    children: [
      Text(
        value,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 24,
          fontWeight: FontWeight.w900,
        ),
      ),
      Text(label, style: const TextStyle(color: Colors.white60)),
    ],
  );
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
    var songs = state.filtered;
    songs = [...songs]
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: GlassSurface(
            radius: 28,
            style: state.glass,
            child: TextField(
              style: const TextStyle(color: Colors.white),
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
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Text(
                '${songs.length} songs',
                style: const TextStyle(color: Colors.white70),
              ),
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
                    const Icon(Icons.sort_rounded, color: Colors.white70),
                    const SizedBox(width: 6),
                    Text(sort, style: const TextStyle(color: Colors.white70)),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 170, top: 8),
            itemCount: songs.length,
            itemBuilder: (_, i) => SongRow(
              song: songs[i],
              playing: state.player.current?.id == songs[i].id,
              onTap: () => state.player.playQueue(songs, i),
              onMore: () => songMenu(context, state, songs[i]),
            ),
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
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 170),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.82,
      ),
      itemCount: groups.length,
      itemBuilder: (_, i) {
        final entry = groups[i];
        final first = entry.value.first;
        return SolidCard(
          padding: const EdgeInsets.all(14),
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
              Expanded(
                child: Center(
                  child: Artwork(song: first, size: 110, radius: 20),
                ),
              ),
              const SizedBox(height: 10),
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
                '${entry.value.length} songs${byAlbum ? ' • ${first.artist}' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 13),
              ),
            ],
          ),
        );
      },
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
      body: Stack(
        children: [
          Positioned.fill(child: ColourBackdrop(seed: state.player.seed)),
          GlassBackdrop(
            child: SafeArea(
              child: Column(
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
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                        ),
                        tooltip: 'Play all',
                        onPressed: () => state.player.playQueue(songs, 0),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.shuffle_rounded,
                          color: Colors.white,
                        ),
                        tooltip: 'Shuffle',
                        onPressed: () =>
                            state.player.playQueue([...songs]..shuffle(), 0),
                      ),
                    ],
                  ),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.only(bottom: 40),
                      itemCount: songs.length,
                      itemBuilder: (_, i) => SongRow(
                        song: songs[i],
                        playing: state.player.current?.id == songs[i].id,
                        onTap: () => state.player.playQueue(songs, i),
                        onMore: () => songMenu(context, state, songs[i]),
                      ),
                    ),
                  ),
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 170),
      children: [
        SolidCard(
          onTap: favorites.isEmpty
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SongListScreen(
                      state: state,
                      title: 'Favorites',
                      songs: favorites,
                    ),
                  ),
                ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEC4899),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(Icons.favorite_rounded, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Favorites',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    '${favorites.length} songs',
                    style: const TextStyle(color: Colors.white60),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (final p in state.playlists)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SolidCard(
              onTap: () {
                final songs = p.songIds
                    .map((id) => byId[id])
                    .whereType<Song>()
                    .toList();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SongListScreen(
                      state: state,
                      title: p.name,
                      songs: songs,
                    ),
                  ),
                );
              },
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(
                      Icons.queue_music_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${p.songIds.length} songs',
                          style: const TextStyle(color: Colors.white60),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: Colors.white60,
                    ),
                    onPressed: () {
                      state.playlists.remove(p);
                      state.savePlaylists();
                    },
                  ),
                ],
              ),
            ),
          ),
        if (state.playlists.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: Text(
              'No playlists yet. Use a song\'s ••• menu → Add to playlist.',
              style: TextStyle(color: Colors.white60),
              textAlign: TextAlign.center,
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 170),
      children: [
        const Text(
          'Settings',
          style: TextStyle(
            color: Colors.white,
            fontSize: 28,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 16),
        SolidCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Liquid glass',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${(state.glassIntensity * 100).round()}% — '
                '${state.glassIntensity < 0.35 ? 'clear liquid' : 'frosted'}',
                style: const TextStyle(color: Colors.white60),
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
        const SizedBox(height: 12),
        SolidCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Navigation pill',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Text(
                'Choose 2–5 sections. Long-press the pill anytime.',
                style: TextStyle(color: Colors.white60),
              ),
              const SizedBox(height: 8),
              for (final s in Section.values)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(s.icon, color: Colors.white),
                  title: Text(
                    s.label,
                    style: const TextStyle(color: Colors.white),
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
        const SizedBox(height: 12),
        SolidCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Library',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                '${state.songs.length} songs • 100% offline',
                style: const TextStyle(color: Colors.white60),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: state.rescan,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Rescan library'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const SolidCard(
          child: Text(
            'EchoGlass v2.0.0 — rebuilt from scratch. Liquid glass '
            'optics translated from Morphe (GPL-3.0): Snell refraction, '
            'Cauchy dispersion, Schlick Fresnel over a captured backdrop.',
            style: TextStyle(color: Colors.white60),
          ),
        ),
      ],
    );
  }
}
