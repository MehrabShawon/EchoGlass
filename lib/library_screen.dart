import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'feature_screens.dart';
import 'glass.dart';
import 'models.dart';
import 'motion.dart';
import 'more_screens.dart';
import 'player_screen.dart';
import 'widgets.dart';

enum SortMode { title, artist, album, duration, dateAdded, plays }

class LibraryScreen extends StatefulWidget {
  final AppController c;

  /// False when the shell already paints a full-screen backdrop behind
  /// the floating mini-player (avoids a black strip at the bottom).
  final bool showBackdrop;
  const LibraryScreen(this.c, {super.key, this.showBackdrop = true});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 6, vsync: this);
  String _query = '';
  SortMode _sort = SortMode.title;
  bool _gridAlbums = true;

  AppController get c => widget.c;

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  List<Song> _sorted(List<Song> list) {
    final out = List.of(list);
    switch (_sort) {
      case SortMode.title:
        out.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case SortMode.artist:
        out.sort(
          (a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
        );
      case SortMode.album:
        out.sort(
          (a, b) => a.album.toLowerCase().compareTo(b.album.toLowerCase()),
        );
      case SortMode.duration:
        out.sort((a, b) => a.durationMs.compareTo(b.durationMs));
      case SortMode.dateAdded:
        out.sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
      case SortMode.plays:
        out.sort(
          (a, b) =>
              (c.playCounts[b.id] ?? 0).compareTo(c.playCounts[a.id] ?? 0),
        );
    }
    return out;
  }

  List<Song> get _filtered {
    if (_query.trim().isEmpty) return _sorted(c.songs);
    final q = _query.toLowerCase();
    return _sorted(
      c.songs
          .where(
            (s) =>
                s.title.toLowerCase().contains(q) ||
                s.artist.toLowerCase().contains(q) ||
                s.album.toLowerCase().contains(q) ||
                s.folder.toLowerCase().contains(q),
          )
          .toList(),
    );
  }

  void _playFrom(List<Song> list, Song song) {
    final idx = list.indexOf(song);
    c.playQueue(
      list,
      idx < 0 ? 0 : idx,
      resume: (c.resumeMs[song.id] ?? 0) > 15000,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final accent = accentOf(c);
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            fit: StackFit.expand,
            children: [
              if (widget.showBackdrop)
                GlowBackdrop(song: c.current, accent: accent),
              SafeArea(
                child: Column(
                  children: [
                    _header(context, accent),
                    _searchBar(accent),
                    TabBar(
                      controller: _tabs,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 18),
                      labelColor: Colors.white,
                      unselectedLabelColor: c.scheme.onSurfaceVariant
                          .withValues(alpha: 0.75),
                      indicator: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: c.scheme.secondaryContainer,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                      ),
                      indicatorSize: TabBarIndicatorSize.tab,
                      dividerColor: Colors.transparent,
                      labelStyle: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                      tabs: const [
                        Tab(text: 'Home'),
                        Tab(text: 'Songs'),
                        Tab(text: 'Albums'),
                        Tab(text: 'Artists'),
                        Tab(text: 'Folders'),
                        Tab(text: 'Playlists'),
                      ],
                    ),
                    Expanded(
                      child: c.loadingLibrary
                          ? Center(
                              child: CircularProgressIndicator(color: accent),
                            )
                          : TabBarView(
                              controller: _tabs,
                              children: [
                                TabPage(
                                  controller: _tabs,
                                  index: 0,
                                  child: _homeTab(context),
                                ),
                                TabPage(
                                  controller: _tabs,
                                  index: 1,
                                  child: _songsTab(context, _filtered),
                                ),
                                TabPage(
                                  controller: _tabs,
                                  index: 2,
                                  child: _albumsTab(context),
                                ),
                                TabPage(
                                  controller: _tabs,
                                  index: 3,
                                  child: _artistsTab(context),
                                ),
                                TabPage(
                                  controller: _tabs,
                                  index: 4,
                                  child: _foldersTab(context),
                                ),
                                TabPage(
                                  controller: _tabs,
                                  index: 5,
                                  child: _playlistsTab(context),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context, Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 12, 4),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              color: c.scheme.primaryContainer,
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Icon(
              Icons.graphic_eq_rounded,
              color: c.scheme.onPrimaryContainer,
              size: 27,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'EchoGlass',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.4,
                  ),
                ),
                Text(
                  'Offline • Material You • Liquid glass',
                  style: TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
              ],
            ),
          ),
          Glass(
            radius: 18,
            lens: true,
            reflectionStrength: 0.3,
            child: IconButton(
              icon: const Icon(Icons.shuffle_rounded, color: Colors.white),
              tooltip: 'Shuffle all',
              onPressed: () async {
                final list = List.of(_filtered)..shuffle(math.Random());
                if (list.isNotEmpty) await c.playQueue(list, 0);
              },
            ),
          ),
          const SizedBox(width: 8),
          Glass(
            radius: 18,
            lens: true,
            reflectionStrength: 0.3,
            child: IconButton(
              icon: const Icon(Icons.settings_rounded, color: Colors.white),
              tooltip: 'Settings',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => SettingsScreen(c)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchBar(Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Glass(
              radius: 999,
              lens: true,
              reflectionStrength: 0.4,
              child: SizedBox(
                height: 56,
                child: TextField(
                  onChanged: (v) => setState(() => _query = v),
                  textAlignVertical: TextAlignVertical.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    height: 1.0,
                  ),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isCollapsed: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 18,
                    ),
                    hintText: 'Search songs, artists, albums…',
                    hintStyle: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 16,
                      height: 1.0,
                    ),
                    prefixIcon: Icon(Icons.search_rounded, color: accent),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 52,
                      minHeight: 56,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Glass(
            radius: 999,
            lens: true,
            reflectionStrength: 0.3,
            child: PopupMenuButton<SortMode>(
              icon: const Icon(Icons.sort_rounded, color: Colors.white),
              tooltip: 'Sort',
              color: c.scheme.surfaceContainerHigh,
              initialValue: _sort,
              onSelected: (v) => setState(() => _sort = v),
              itemBuilder: (_) => [
                for (final (mode, label) in [
                  (SortMode.title, 'Title'),
                  (SortMode.artist, 'Artist'),
                  (SortMode.album, 'Album'),
                  (SortMode.duration, 'Duration'),
                  (SortMode.dateAdded, 'Recently added'),
                  (SortMode.plays, 'Most played'),
                ])
                  PopupMenuItem(
                    value: mode,
                    child: Text(
                      label,
                      style: TextStyle(
                        color: _sort == mode ? accent : Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _permissionCard(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Glass(
        radius: 28,
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.library_music_rounded,
              color: Colors.white,
              size: 46,
            ),
            const SizedBox(height: 12),
            const Text(
              'Let EchoGlass see your music',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'EchoGlass is fully offline. It only reads audio files already on this device — nothing leaves your phone.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.78)),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => c.loadLibrary(),
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Allow music access'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _homeTab(BuildContext context) {
    final accent = accentOf(c);
    return ListView(
      padding: const EdgeInsets.only(bottom: 132),
      children: [
        if (!c.permissionGranted) _permissionCard(context),
        if (c.libraryError.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              c.libraryError,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        Entrance(
          index: 0,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Glass(
              radius: 28,
              reflectionStrength: 1.5,
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Artwork(c, demoSong, size: 64, radius: 20),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Try letter-synced lyrics',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          'Demo track included — every letter lights up in time. Tap any letter to jump there.',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () async {
                      await c.playQueue([demoSong], 0);
                      if (context.mounted) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => LyricsScreen(c)),
                        );
                      }
                    },
                    icon: const Icon(Icons.lyrics_rounded),
                    label: const Text('Lyrics'),
                  ),
                ],
              ),
            ),
          ),
        ),
        Entrance(
          index: 1,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: Row(
              children: [
                Expanded(
                  child: Glass(
                    radius: 22,
                    padding: const EdgeInsets.all(14),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SmartPlaylistsScreen(c),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.auto_awesome_rounded, color: accent),
                        const SizedBox(height: 8),
                        const Text(
                          'Smart playlists',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Daily Mix, On Repeat & more',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.68),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Glass(
                    radius: 22,
                    padding: const EdgeInsets.all(14),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => StatsScreen(c)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.bar_chart_rounded, color: accent),
                        const SizedBox(height: 8),
                        const Text(
                          'Your Wrapped',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Stats, streaks & top songs',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.68),
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Entrance(
          index: 2,
          child: _section(
            context,
            'Recently played',
            c.recentSongs,
            Icons.history_rounded,
          ),
        ),
        Entrance(
          index: 3,
          child: _section(
            context,
            'Most played',
            c.mostPlayed,
            Icons.trending_up_rounded,
          ),
        ),
        Entrance(
          index: 4,
          child: _section(
            context,
            'Favorites',
            c.favoriteSongs,
            Icons.favorite_rounded,
          ),
        ),
        if (c.recentSongs.isEmpty &&
            c.mostPlayed.isEmpty &&
            c.favoriteSongs.isEmpty)
          Padding(
            padding: const EdgeInsets.all(22),
            child: Text(
              'Your recently played, most played and favorite songs will live here. ${c.songs.length} songs in your library.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(Icons.queue_music_rounded, color: accent),
              const SizedBox(width: 8),
              Text(
                '${c.songs.length} songs • ${c.playlists.length} playlists',
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _section(
    BuildContext context,
    String title,
    List<Song> list,
    IconData icon,
  ) {
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 6),
          child: Row(
            children: [
              Icon(icon, color: accentOf(c), size: 21),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
        for (final s in list.take(8))
          SongTile(c, s, onTap: () => _playFrom(list, s)),
      ],
    );
  }

  Widget _songsTab(BuildContext context, List<Song> list) {
    if (list.isEmpty) {
      return _emptyState(
        icon: Icons.music_off_rounded,
        title: _query.isEmpty ? 'No songs found' : 'No matches',
        body: _query.isEmpty
            ? 'No audio files were found on this device yet. Add some music, then rescan from Settings.'
            : 'Nothing matches “$_query”. Try another search.',
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(top: 6, bottom: 132),
      itemCount: list.length,
      itemBuilder: (context, i) =>
          SongTile(c, list[i], onTap: () => _playFrom(list, list[i])),
    );
  }

  Map<String, List<Song>> _groupBy(String Function(Song) key) {
    final map = <String, List<Song>>{};
    for (final s in _filtered) {
      map.putIfAbsent(key(s), () => []).add(s);
    }
    return Map.fromEntries(
      map.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
  }

  Widget _albumsTab(BuildContext context) {
    final albums = _groupBy((s) => s.album);
    if (albums.isEmpty) {
      return _emptyState(
        icon: Icons.album_rounded,
        title: 'No albums',
        body: 'Albums from your library will appear here.',
      );
    }
    final entries = albums.entries.toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: [
              Text(
                '${entries.length} albums',
                style: const TextStyle(color: Colors.white70),
              ),
              const Spacer(),
              IconButton(
                icon: Icon(
                  _gridAlbums
                      ? Icons.view_list_rounded
                      : Icons.grid_view_rounded,
                  color: Colors.white,
                ),
                tooltip: _gridAlbums ? 'List view' : 'Grid view',
                onPressed: () => setState(() => _gridAlbums = !_gridAlbums),
              ),
            ],
          ),
        ),
        Expanded(
          child: _gridAlbums
              ? GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 132),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 190,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    childAspectRatio: 0.78,
                  ),
                  itemCount: entries.length,
                  itemBuilder: (context, i) {
                    final e = entries[i];
                    return Glass(
                      radius: 24,
                      blur: false,
                      padding: const EdgeInsets.all(12),
                      onTap: () => _openGroup(context, e.key, e.value),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, box) => Artwork(
                                c,
                                e.value.first,
                                size: box.maxWidth,
                                radius: 18,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            e.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 15.5,
                            ),
                          ),
                          Text(
                            '${e.value.first.artist} • ${e.value.length} songs',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.68),
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                )
              : _groupList(context, entries, Icons.album_rounded),
        ),
      ],
    );
  }

  Widget _artistsTab(BuildContext context) {
    final artists = _groupBy((s) => s.artist);
    if (artists.isEmpty) {
      return _emptyState(
        icon: Icons.person_rounded,
        title: 'No artists',
        body: 'Artists from your library will appear here.',
      );
    }
    return _groupList(context, artists.entries.toList(), Icons.person_rounded);
  }

  Widget _foldersTab(BuildContext context) {
    final folders = _groupBy(
      (s) => s.folder.isEmpty ? 'Unknown folder' : s.folder,
    );
    if (folders.isEmpty) {
      return _emptyState(
        icon: Icons.folder_rounded,
        title: 'No folders',
        body: 'Browse your music by the folder it lives in.',
      );
    }
    return _groupList(
      context,
      folders.entries.toList(),
      Icons.folder_rounded,
      folderStyle: true,
    );
  }

  Widget _groupList(
    BuildContext context,
    List<MapEntry<String, List<Song>>> entries,
    IconData icon, {
    bool folderStyle = false,
  }) {
    return ListView.builder(
      padding: const EdgeInsets.only(top: 6, bottom: 132),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        final name = folderStyle
            ? e.key.split('/').where((p) => p.isNotEmpty).lastOrNull ?? e.key
            : e.key;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Glass(
            radius: 20,
            blur: false,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onTap: () => _openGroup(context, name, e.value),
            child: Row(
              children: [
                Artwork(c, e.value.first, size: 52, radius: 15),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        folderStyle
                            ? '${e.value.length} songs • ${e.key}'
                            : '${e.value.length} songs',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.68),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(icon, color: Colors.white38),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openGroup(BuildContext context, String title, List<Song> list) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupScreen(c, title: title, songs: _sorted(list)),
      ),
    );
  }

  Widget _playlistsTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 132),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Glass(
            radius: 24,
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Your playlists',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: () async {
                    final name = await promptText(
                      context,
                      'New playlist',
                      'Name',
                    );
                    if (name != null && name.trim().isNotEmpty) {
                      c.createPlaylist(name);
                    }
                  },
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('New'),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => SmartPlaylistsScreen(c)),
                  ),
                  icon: const Icon(Icons.auto_awesome_rounded),
                  label: const Text('Smart playlists'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final msg = await c.importM3uPlaylist();
                    if (msg != null && context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text(msg)));
                    }
                  },
                  icon: const Icon(Icons.file_upload_rounded),
                  label: const Text('Import M3U'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        // Favorites as a built-in smart playlist
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Glass(
            radius: 20,
            blur: false,
            tint: c.scheme.tertiaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            onTap: () => _openGroup(context, 'Favorites', c.favoriteSongs),
            child: Row(
              children: [
                Icon(
                  Icons.favorite_rounded,
                  color: c.scheme.tertiary,
                  size: 30,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Favorites',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  '${c.favoriteSongs.length} songs',
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ),
          ),
        ),
        for (final p in c.playlists)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Glass(
              radius: 20,
              blur: false,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              onTap: () => _openGroup(context, p.name, c.playlistSongs(p)),
              child: Row(
                children: [
                  Icon(Icons.queue_music_rounded, color: accentOf(c), size: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${p.songIds.length} songs',
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(
                      Icons.more_vert_rounded,
                      color: Colors.white70,
                    ),
                    color: c.scheme.surfaceContainerHigh,
                    onSelected: (v) async {
                      if (v == 'rename') {
                        final name = await promptText(
                          context,
                          'Rename playlist',
                          'Name',
                        );
                        if (name != null) c.renamePlaylist(p, name);
                      } else if (v == 'delete') {
                        c.deletePlaylist(p);
                      } else if (v == 'export') {
                        final msg = await c.exportPlaylistM3u(p);
                        if (msg != null && context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(msg)));
                        }
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'rename',
                        child: Text(
                          'Rename',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'export',
                        child: Text(
                          'Export as M3U',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(
                          'Delete',
                          style: TextStyle(color: Colors.redAccent),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (c.playlists.isEmpty)
          const Padding(
            padding: EdgeInsets.all(22),
            child: Text(
              'No playlists yet. Create one, then add songs from any song menu.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70),
            ),
          ),
      ],
    );
  }

  Widget _emptyState({
    required IconData icon,
    required String title,
    required String body,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(26),
        child: Glass(
          radius: 30,
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: accentOf(c), size: 50),
              const SizedBox(height: 12),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                body,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.78)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Album / artist / folder / playlist detail with play-all + shuffle.
class GroupScreen extends StatelessWidget {
  final AppController c;
  final String title;
  final List<Song> songs;
  const GroupScreen(
    this.c, {
    super.key,
    required this.title,
    required this.songs,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final accent = accentOf(c);
        return Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            fit: StackFit.expand,
            children: [
              GlowBackdrop(song: songs.firstOrNull, accent: accent),
              SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                      child: Row(
                        children: [
                          Glass(
                            radius: 18,
                            child: IconButton(
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                              ),
                              onPressed: () => Navigator.maybePop(context),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 23,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (songs.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: () => c.playQueue(songs, 0),
                                icon: const Icon(Icons.play_arrow_rounded),
                                label: Text('Play all • ${songs.length}'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  final list = List.of(songs)
                                    ..shuffle(math.Random());
                                  c.playQueue(list, 0);
                                },
                                icon: const Icon(Icons.shuffle_rounded),
                                label: const Text('Shuffle'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: songs.isEmpty
                          ? const Center(
                              child: Text(
                                'Nothing here yet.',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 17,
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 132),
                              itemCount: songs.length,
                              itemBuilder: (context, i) => SongTile(
                                c,
                                songs[i],
                                onTap: () => c.playQueue(songs, i),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
