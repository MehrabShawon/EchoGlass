import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart' show PlayerState;
import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'detail_header.dart';
import 'feature_screens.dart';
import 'glass.dart';
import 'library_sort.dart';
import 'models.dart';
import 'motion.dart';
import 'nav_config.dart';
import 'nav_pill.dart';
import 'more_screens.dart';
import 'player_screen.dart';
import 'playlist_identity.dart';
import 'theme.dart' show dominantColorFromImageBytes;
import 'widgets.dart';

/// Exact SongTile height (4+10 padding, 52 artwork, 10+4 padding) —
/// fixed extent makes letter fast-scroll jumps land precisely.
const kSongTileExtent = 80.0;

/// Bottom padding so list content scrolls clear of (and behind) the
/// floating navigation pill + now-playing circle.
const kBottomChromePadding = 218.0;

class LibraryScreen extends StatefulWidget {
  final AppController c;

  /// False when the shell already paints a full-screen backdrop behind
  /// the floating pill/circle (avoids a black strip at the bottom).
  final bool showBackdrop;

  /// False on wide two-pane layouts, where the player is already
  /// visible beside the library.
  final bool showNowPlayingCircle;

  /// Section shown first (nav element id). Used by screenshot previews.
  final String initialSection;
  const LibraryScreen(
    this.c, {
    super.key,
    this.showBackdrop = true,
    this.showNowPlayingCircle = true,
    this.initialSection = 'home',
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  String _query = '';
  bool _gridAlbums = true;

  /// Sort lives in the controller so it persists across restarts
  /// (v1.1.4, Auxio rational library).
  SortMode get _sort => sortModeFromName(c.sortModeName);

  final _songsScroll = ScrollController();

  /// Letter currently scrubbed on the fast-scroll rail (bubble).
  String? _railLetter;

  @override
  void dispose() {
    _songsScroll.dispose();
    super.dispose();
  }

  /// Selected navigation-pill element id. If the user removes it in the
  /// pill editor, build() falls back to the first remaining element.
  late String _selectedId = widget.initialSection;

  /// Adaptive pill state: compact while scrolling down (Eclipse 2
  /// bar behaviour), expanded scrolling up / on section change.
  bool _navCompact = false;
  double _scrollAccum = 0;

  bool _onScroll(ScrollNotification n) {
    if (!c.adaptiveNav || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification && n.scrollDelta != null) {
      _scrollAccum += n.scrollDelta!;
      if (_scrollAccum > 36 && !_navCompact) {
        setState(() => _navCompact = true);
        _scrollAccum = 0;
      } else if (_scrollAccum < -24 && _navCompact) {
        setState(() => _navCompact = false);
        _scrollAccum = 0;
      }
      if (_scrollAccum.abs() > 120) _scrollAccum = 0;
    }
    return false;
  }

  /// Music section sub-view: songs / artists / folders / playlists.
  String _musicSub = 'songs';

  /// Where the liquid-lens section transition grows from: the tapped
  /// nav-pill tab (below the section body, so y > 1) or a music chip.
  Alignment _lensOrigin = const Alignment(0, 1.18);

  /// Alignment of nav element [id]'s tab centre relative to the
  /// section body, so the incoming page grows out of that tab.
  Alignment _tabOrigin(BuildContext context, String id) {
    final screenW = MediaQuery.sizeOf(context).width;
    final elements = c.navElements;
    final index = elements.indexOf(id).clamp(0, elements.length - 1);
    final compact = c.adaptiveNav && _navCompact;
    final pillW = (elements.length * (compact ? 70.0 : 94.0) + 12).clamp(
      0.0,
      screenW - 24,
    );
    final itemW = (pillW - 12) / elements.length;
    final centerX = (screenW - pillW) / 2 + 6 + itemW * (index + 0.5);
    return Alignment(centerX / (screenW / 2) - 1, 1.18);
  }

  AppController get c => widget.c;

  bool _introShown = false;

  @override
  void initState() {
    super.initState();
    // First-setup onboarding only: the letter-synced-lyrics intro is
    // shown once on a fresh install, never as a permanent home card
    // (Maximoff, v1.1.2).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _introShown || c.lyricsIntroSeen) return;
      _introShown = true;
      _showLyricsIntro(context);
    });
  }

  void _showLyricsIntro(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.all(12),
        child: Glass(
          radius: 30,
          lens: true,
          reflectionStrength: 1.0,
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Artwork(c, demoSong, size: 56, radius: 18),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Text(
                      'Letter-synced lyrics',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'EchoGlass lights up every letter in time with the song. '
                'A demo track is included — tap any letter to jump '
                'straight there. You will only see this once; lyrics '
                'live in the player from now on.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () async {
                        c.markLyricsIntroSeen();
                        Navigator.pop(sheetContext);
                        await c.playQueue([demoSong], 0);
                        if (context.mounted) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => LyricsScreen(c)),
                          );
                        }
                      },
                      icon: const Icon(Icons.lyrics_rounded),
                      label: const Text('Try the demo'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        c.markLyricsIntroSeen();
                        Navigator.pop(sheetContext);
                      },
                      child: const Text('Got it'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(() => c.markLyricsIntroSeen());
  }

  List<Song> _sorted(List<Song> list) => sortSongs(
    list,
    _sort,
    descending: c.sortDescending,
    playCounts: c.playCounts,
  );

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
                    if (_effectiveId != 'settings') _searchBar(accent),
                    Expanded(
                      child: c.loadingLibrary
                          ? Center(
                              child: CircularProgressIndicator(color: accent),
                            )
                          : AnimatedSwitcher(
                              // Liquid-lens section switch (v1.1.1):
                              // incoming page grows out of the tapped
                              // pill tab as a warped circular lens
                              // over the outgoing page, which recedes.
                              duration: const Duration(milliseconds: 560),
                              switchInCurve: Curves.linear,
                              switchOutCurve: Curves.easeInCubic,
                              transitionBuilder: (child, anim) {
                                final incoming =
                                    child.key ==
                                    ValueKey('$_effectiveId/$_musicSub');
                                if (!incoming) {
                                  return FadeTransition(
                                    opacity: anim,
                                    child: ScaleTransition(
                                      scale: Tween<double>(
                                        begin: 0.985,
                                        end: 1,
                                      ).animate(anim),
                                      child: child,
                                    ),
                                  );
                                }
                                return LiquidLensReveal(
                                  animation: anim,
                                  origin: _lensOrigin,
                                  child: child,
                                );
                              },
                              child: KeyedSubtree(
                                key: ValueKey('$_effectiveId/$_musicSub'),
                                child: NotificationListener<ScrollNotification>(
                                  onNotification: _onScroll,
                                  child: _sectionBody(context),
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
              // Floating bottom chrome: navigation pill + now-playing
              // circle. No solid strip behind either — content scrolls
              // behind the glass so refraction/reflection is visible.
              Positioned(
                left: 12,
                right: 12,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: RepaintBoundary(
                      child: GlassNavPill(
                        elements: c.navElements,
                        selectedId: _effectiveId,
                        compact: c.adaptiveNav && _navCompact,
                        onSelect: (id) => setState(() {
                          _lensOrigin = _tabOrigin(context, id);
                          _selectedId = id;
                          _navCompact = false;
                          if (id == 'songs') _musicSub = 'songs';
                        }),
                        onLongPress: () => showNavPillEditor(context, c),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.showNowPlayingCircle)
                Positioned(
                  right: 18,
                  bottom: 0,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      // Above the pill (12 margin + 70 pill + 14 gap).
                      padding: const EdgeInsets.only(bottom: 96),
                      child: RepaintBoundary(child: NowPlayingCircle(c)),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// Selected element, or the first remaining one if it was removed
  /// from the pill in the editor.
  String get _effectiveId =>
      c.navElements.contains(_selectedId) ? _selectedId : c.navElements.first;

  Widget _sectionBody(BuildContext context) {
    final id = _effectiveId;
    if (isNavPlaylistId(id)) return _playlistSection(context, id);
    return switch (id) {
      'home' => _homeTab(context),
      'songs' => _musicSection(context),
      'albums' => _albumsTab(context),
      'artists' => _artistsTab(context),
      'folders' => _foldersTab(context),
      'playlists' => _playlistsTab(context),
      'settings' => SettingsScreen(c, embedded: true),
      _ => _homeTab(context),
    };
  }

  /// Music section: Songs by default, secondary chips keep Artists /
  /// Folders / Playlists reachable even when they are not in the pill.
  Widget _musicSection(BuildContext context) {
    final chips = <(String, String)>[
      ('songs', 'Songs'),
      ('artists', 'Artists'),
      ('folders', 'Folders'),
      ('playlists', 'Playlists'),
    ];
    return Column(
      children: [
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            children: [
              for (final (id, label) in chips)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: _musicSub == id,
                    onSelected: (_) => setState(() {
                      // Lens grows from the chip row at the top.
                      _lensOrigin = const Alignment(-0.55, -1.12);
                      _musicSub = id;
                    }),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: switch (_musicSub) {
            'artists' => _artistsTab(context),
            'folders' => _foldersTab(context),
            'playlists' => _playlistsTab(context),
            _ => _songsTab(context, _filtered),
          },
        ),
      ],
    );
  }

  /// A custom-playlist pill element opens that playlist inline.
  Widget _playlistSection(BuildContext context, String id) {
    final name = navPlaylistName(id);
    final playlist = c.playlists.where((p) => p.name == name).firstOrNull;
    if (playlist == null) return _homeTab(context);
    final songs = _sorted(c.playlistSongs(playlist));
    return ListView(
      scrollCacheExtent: const ScrollCacheExtent.pixels(700),
      padding: const EdgeInsets.only(bottom: kBottomChromePadding),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
          child: Row(
            children: [
              PlaylistCover(
                c,
                songs: songs,
                preset: coverPresetFor(playlist),
                size: 52,
              ),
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
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (playlist.description.isNotEmpty)
                      Text(
                        playlist.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70),
                      ),
                  ],
                ),
              ),
              Text(
                playlistMetaLabel(songs),
                style: const TextStyle(color: Colors.white70),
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
                    label: const Text('Play all'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      final list = List.of(songs)..shuffle(math.Random());
                      c.playQueue(list, 0);
                    },
                    icon: const Icon(Icons.shuffle_rounded),
                    label: const Text('Shuffle'),
                  ),
                ),
              ],
            ),
          ),
        if (songs.isEmpty)
          const Padding(
            padding: EdgeInsets.all(22),
            child: Text(
              'This playlist is empty. Add songs from any song menu.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70),
            ),
          ),
        for (final song in songs)
          SongTile(c, song, onTap: () => _playFrom(songs, song)),
      ],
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
          // Sort belongs to the Songs tab only (Maximoff, v1.1.2) —
          // Home search is search only, no filter button.
          if (_effectiveId == 'songs' && _musicSub == 'songs') ...[
            const SizedBox(width: 8),
            Glass(
              radius: 999,
              lens: true,
              reflectionStrength: 0.3,
              child: PopupMenuButton<String>(
                icon: const Icon(Icons.sort_rounded, color: Colors.white),
                tooltip: 'Sort',
                color: c.scheme.surfaceContainerHigh,
                onSelected: (v) {
                  if (v == 'direction') {
                    c.setSort(c.sortModeName, !c.sortDescending);
                  } else {
                    c.setSort(v, c.sortDescending);
                  }
                  if (_songsScroll.hasClients) _songsScroll.jumpTo(0);
                },
                itemBuilder: (_) => [
                  for (final mode in SortMode.values)
                    PopupMenuItem(
                      value: mode.prefName,
                      child: Row(
                        children: [
                          Icon(
                            _sort == mode
                                ? Icons.check_rounded
                                : Icons.remove_rounded,
                            size: 18,
                            color: _sort == mode ? accent : Colors.white24,
                          ),
                          const SizedBox(width: 10),
                          Text(
                            mode.label,
                            style: TextStyle(
                              color: _sort == mode ? accent : Colors.white,
                              fontWeight: _sort == mode
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'direction',
                    child: Row(
                      children: [
                        Icon(
                          c.sortDescending
                              ? Icons.arrow_downward_rounded
                              : Icons.arrow_upward_rounded,
                          size: 18,
                          color: accent,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          c.sortDescending ? 'Descending' : 'Ascending',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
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

  /// Home (v1.1.2, Metrolist/OuterTune-inspired sections): stats
  /// strip, Wrapped + Daily Mix glass cards, recently-added carousel,
  /// keep-listening, top artists, albums, quick picks, forgotten
  /// favourites, most played, favourites, folder shortcuts. The old
  /// "Try letter-synced lyrics" and "Smart playlists" cards are gone
  /// (Maximoff): lyrics intro is first-setup onboarding only, smart
  /// playlists stay reachable via Daily Mix + Playlists tab. Every
  /// element is liquid glass over the solid colour-block backdrop.
  Widget _homeTab(BuildContext context) {
    final albums = _groupBy((s) => s.album);
    final artists = _groupBy((s) => s.artist);
    final totalPlays = c.playCounts.values.fold(0, (a, b) => a + b);
    final recentlyAdded = [...c.songs]
      ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));
    final topArtists = artists.entries.toList()
      ..sort((a, b) {
        int plays(MapEntry<String, List<Song>> e) =>
            e.value.fold(0, (sum, s) => sum + (c.playCounts[s.id] ?? 0));
        return plays(b).compareTo(plays(a));
      });
    final forgotten = c.favoriteSongs
        .where((s) => !c.recentIds.contains(s.id))
        .toList();
    return ListView(
      padding: const EdgeInsets.only(bottom: kBottomChromePadding),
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
        // Listening stats strip — liquid glass, tap opens Your Wrapped.
        if (c.homeSections.contains('stats'))
          Entrance(
            index: 0,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
              child: Glass(
                radius: 24,
                lens: true,
                reflectionStrength: 0.9,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => StatsScreen(c)),
                ),
                child: Row(
                  children: [
                    Expanded(child: _stat('${c.songs.length}', 'songs')),
                    Expanded(child: _stat('${albums.length}', 'albums')),
                    Expanded(child: _stat('${artists.length}', 'artists')),
                    Expanded(child: _stat('$totalPlays', 'plays')),
                  ],
                ),
              ),
            ),
          ),
        // Wrapped + Daily Mix: liquid glass with unique solid hues
        // showing through (not solid slabs).
        if (c.homeSections.contains('features'))
          Entrance(
            index: 1,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Glass(
                      radius: 22,
                      solidTint: true,
                      tint: HSLColor.fromColor(c.scheme.secondary)
                          .withHue(
                            (HSLColor.fromColor(c.scheme.secondary).hue - 55) %
                                360,
                          )
                          .toColor(),
                      padding: const EdgeInsets.all(14),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => StatsScreen(c)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.bar_chart_rounded,
                            color: Colors.white,
                          ),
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
                              color: Colors.white.withValues(alpha: 0.75),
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
                      solidTint: true,
                      tint: HSLColor.fromColor(c.scheme.tertiary)
                          .withHue(
                            (HSLColor.fromColor(c.scheme.tertiary).hue + 45) %
                                360,
                          )
                          .toColor(),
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
                          const Icon(
                            Icons.auto_awesome_rounded,
                            color: Colors.white,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Daily Mix',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${c.todaysDailyMix.length} picks for today',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.75),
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
        if (c.homeSections.contains('features') && c.songs.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: Row(
              children: [
                Expanded(
                  child: Glass(
                    radius: 999,
                    lens: true,
                    reflectionStrength: 1.0,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    onTap: () {
                      final list = List.of(c.songs)..shuffle(math.Random());
                      _playFrom(list, list.first);
                    },
                    child: const Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.shuffle_rounded,
                              color: Colors.white,
                              size: 19,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Shuffle all',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Glass(
                    radius: 999,
                    lens: true,
                    reflectionStrength: 1.0,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    onTap: c.favoriteSongs.isEmpty
                        ? null
                        : () {
                            final list = List.of(c.favoriteSongs)
                              ..shuffle(math.Random());
                            _playFrom(list, list.first);
                          },
                    child: const Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.favorite_rounded,
                              color: Colors.white,
                              size: 19,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'Favorites mix',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (c.homeSections.contains('recent'))
          Entrance(
            index: 2,
            child: _carousel(
              context,
              'Recently added',
              Icons.new_releases_rounded,
              110,
              [
                for (final s in recentlyAdded.take(10))
                  _songCard(context, s, recentlyAdded),
              ],
            ),
          ),
        if (c.homeSections.contains('keep'))
          Entrance(
            index: 3,
            child: _section(
              context,
              'Keep listening',
              c.recentSongs,
              Icons.history_rounded,
              hueShift: 0,
            ),
          ),
        if (c.homeSections.contains('artists'))
          Entrance(
            index: 4,
            child: _carousel(
              context,
              'Top artists',
              Icons.person_rounded,
              -40,
              [
                for (final e in topArtists.take(10))
                  _groupCard(context, e, circle: true, kind: GroupKind.artist),
              ],
            ),
          ),
        if (c.homeSections.contains('albums'))
          Entrance(
            index: 5,
            child: _carousel(context, 'Albums', Icons.album_rounded, 70, [
              for (final e in albums.entries.take(10))
                _groupCard(context, e, kind: GroupKind.album),
            ]),
          ),
        if (c.homeSections.contains('quick'))
          Entrance(
            index: 6,
            child: _section(
              context,
              'Quick picks',
              c.todaysDailyMix,
              Icons.bolt_rounded,
              hueShift: 140,
            ),
          ),
        if (c.homeSections.contains('forgotten'))
          Entrance(
            index: 7,
            child: _section(
              context,
              'Forgotten favourites',
              forgotten,
              Icons.favorite_border_rounded,
              hueShift: -110,
            ),
          ),
        if (c.homeSections.contains('most'))
          Entrance(
            index: 8,
            child: _section(
              context,
              'Most played',
              c.mostPlayed,
              Icons.trending_up_rounded,
              hueShift: 55,
            ),
          ),
        if (c.homeSections.contains('favorites'))
          Entrance(
            index: 9,
            child: _section(
              context,
              'Favorites',
              c.favoriteSongs,
              Icons.favorite_rounded,
              hueShift: -60,
            ),
          ),
        if (c.songs.length > 1 && c.homeSections.contains('folders'))
          _folderShortcuts(context),
        if (c.recentSongs.isEmpty &&
            c.mostPlayed.isEmpty &&
            c.favoriteSongs.isEmpty)
          Padding(
            padding: const EdgeInsets.all(22),
            child: Text(
              'Play something and your home fills up — keep listening, '
              'quick picks and your Wrapped live here. '
              '${c.songs.length} songs in your library.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
            ),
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
          fontSize: 19,
          fontWeight: FontWeight.w900,
        ),
      ),
      Text(
        label,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.65),
          fontSize: 11.5,
        ),
      ),
    ],
  );

  /// Section header in its own liquid-glass pill with a solid unique
  /// colour chip — glass frontal even on headers (v1.1.2).
  Widget _sectionHeader(String title, IconData icon, double hueShift) {
    final base = HSLColor.fromColor(c.scheme.primary);
    final chipColor = base
        .withHue((base.hue + hueShift) % 360)
        .withSaturation(0.72)
        .withLightness(0.46)
        .toColor();
    // Full-width symmetrical header (v1.1.3): chip left, centred
    // title, equal spacer right — mirrored left/right balance.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Glass(
        radius: 999,
        lens: true,
        reflectionStrength: 0.7,
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: chipColor,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: Colors.white, size: 17),
            ),
            Expanded(
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(width: 28, height: 28),
          ],
        ),
      ),
    );
  }

  /// Horizontal liquid-glass carousel (OuterTune home rows).
  Widget _carousel(
    BuildContext context,
    String title,
    IconData icon,
    double hueShift,
    List<Widget> cards,
  ) {
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(title, icon, hueShift),
        SizedBox(
          height: 178,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (var i = 0; i < cards.length; i++)
                Padding(
                  padding: EdgeInsets.only(
                    right: i == cards.length - 1 ? 0 : 12,
                  ),
                  child: cards[i],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _songCard(BuildContext context, Song s, List<Song> queue) {
    return SizedBox(
      width: 128,
      child: Glass(
        radius: 22,
        blur: false,
        reflectionStrength: 0.8,
        padding: const EdgeInsets.all(10),
        onTap: () => _playFrom(queue, s),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Artwork(c, s, size: 108, radius: 16),
            const SizedBox(height: 8),
            Text(
              s.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
              ),
            ),
            Text(
              s.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupCard(
    BuildContext context,
    MapEntry<String, List<Song>> e, {
    bool circle = false,
    GroupKind kind = GroupKind.generic,
  }) {
    return SizedBox(
      width: 128,
      child: Glass(
        radius: 22,
        blur: false,
        reflectionStrength: 0.8,
        padding: const EdgeInsets.all(10),
        onTap: () => _openGroup(context, e.key, e.value, kind: kind),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Artwork(
                c,
                e.value.first,
                size: 108,
                radius: circle ? 54 : 16,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              e.key,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 13.5,
              ),
            ),
            Text(
              '${e.value.length} songs',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Folder shortcut chips in liquid glass.
  Widget _folderShortcuts(BuildContext context) {
    final folders = _groupBy(
      (s) => s.folder.isEmpty ? 'Unknown folder' : s.folder,
    );
    if (folders.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader('Folders', Icons.folder_rounded, 190),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in folders.entries.take(8))
                Glass(
                  radius: 999,
                  blur: false,
                  reflectionStrength: 0.6,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  onTap: () => _openGroup(
                    context,
                    e.key.split('/').where((p) => p.isNotEmpty).lastOrNull ??
                        e.key,
                    e.value,
                    kind: GroupKind.folder,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.folder_rounded,
                        color: Colors.white70,
                        size: 17,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        '${e.key.split('/').where((p) => p.isNotEmpty).lastOrNull ?? e.key} • ${e.value.length}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Home song section with a liquid-glass header pill.
  Widget _section(
    BuildContext context,
    String title,
    List<Song> list,
    IconData icon, {
    double hueShift = 0,
  }) {
    if (list.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(title, icon, hueShift),
        for (final s in list.take(6))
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
            : 'Nothing matches \u201c$_query\u201d. Try another search.',
      );
    }
    // Auxio fast-scroll rail: only for alphabetical sorts on a list
    // long enough to need it. Floating liquid glass over the rows.
    final letters = (_sort.isAlphabetical && list.length >= 30)
        ? letterIndexFor(list, _sort)
        : const <String, int>{};
    final showRail = letters.length > 1;
    return Column(
      children: [
        _librarySummary(list),
        Expanded(
          child: Stack(
            children: [
              ListView.builder(
                controller: _songsScroll,
                padding: EdgeInsets.only(
                  top: 2,
                  right: showRail ? 30 : 0,
                  bottom: kBottomChromePadding,
                ),
                itemExtent: kSongTileExtent,
                itemCount: list.length,
                itemBuilder: (context, i) =>
                    SongTile(c, list[i], onTap: () => _playFrom(list, list[i])),
              ),
              if (showRail) _letterRail(letters),
              if (_railLetter != null)
                Positioned(
                  right: 46,
                  top: 0,
                  bottom: kBottomChromePadding,
                  child: Center(
                    child: AnimatedScale(
                      scale: 1,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutBack,
                      child: Glass(
                        lens: true,
                        radius: 999,
                        reflectionStrength: 1.2,
                        child: SizedBox(
                          width: 64,
                          height: 64,
                          child: Center(
                            child: Text(
                              _railLetter!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 28,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// Rational at-a-glance library totals + shuffle-all (Auxio:
  /// shuffle reachable everywhere), symmetrical solid-colour dots.
  Widget _librarySummary(List<Song> list) {
    final stats = libraryStats(_query.isEmpty ? c.songs : list);
    final accent = accentOf(c);
    Widget stat(String value, String label, double hueShift) {
      final dot = HSLColor.fromColor(accent)
          .withHue((HSLColor.fromColor(accent).hue + hueShift) % 360)
          .withSaturation(0.78)
          .withLightness(0.58)
          .toColor();
      return Expanded(
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      value,
                      maxLines: 1,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 1),
            Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.66),
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Glass(
        radius: 22,
        blur: false,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          children: [
            stat('${stats.songs}', _query.isEmpty ? 'songs' : 'matches', 0),
            stat('${stats.albums}', 'albums', 70),
            stat('${stats.artists}', 'artists', 150),
            stat(fmtTotal(stats.total), 'total', 230),
            Glass(
              lens: true,
              radius: 999,
              reflectionStrength: 1.0,
              onTap: () {
                final shuffled = List.of(list)..shuffle(math.Random());
                c.playQueue(shuffled, 0);
              },
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Icon(
                  Icons.shuffle_rounded,
                  color: Colors.white,
                  size: 21,
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  /// Floating liquid-glass letter rail. Drag or tap a letter to jump;
  /// the bubble shows where you are. Letters present in the list only.
  Widget _letterRail(Map<String, int> letters) {
    final keys = letters.keys.toList();
    void scrub(double dy, double height) {
      if (height <= 0) return;
      final i = (dy / height * keys.length).floor().clamp(0, keys.length - 1);
      final letter = keys[i];
      if (_railLetter != letter) setState(() => _railLetter = letter);
      if (_songsScroll.hasClients) {
        final max = _songsScroll.position.maxScrollExtent;
        _songsScroll.jumpTo(
          (letters[letter]! * kSongTileExtent).clamp(0.0, max),
        );
      }
    }

    return Positioned(
      right: 5,
      top: 6,
      bottom: kBottomChromePadding - 60,
      child: Center(
        child: LayoutBuilder(
          builder: (context, box) {
            // Fit the rail to the space: shrink letter height on
            // short screens instead of overflowing.
            final letterH = math.min(17.0, box.maxHeight / keys.length);
            final railH = letterH * keys.length + 16;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => scrub(d.localPosition.dy - 8, railH - 16),
              onVerticalDragStart: (d) =>
                  scrub(d.localPosition.dy - 8, railH - 16),
              onVerticalDragUpdate: (d) =>
                  scrub(d.localPosition.dy - 8, railH - 16),
              onTapUp: (_) => setState(() => _railLetter = null),
              onVerticalDragEnd: (_) => setState(() => _railLetter = null),
              onVerticalDragCancel: () => setState(() => _railLetter = null),
              child: Glass(
                lens: true,
                radius: 999,
                reflectionStrength: 1.1,
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final letter in keys)
                      SizedBox(
                        height: letterH,
                        child: Center(
                          child: Text(
                            letter,
                            style: TextStyle(
                              color: _railLetter == letter
                                  ? accentOf(c)
                                  : Colors.white.withValues(alpha: 0.82),
                              fontSize: 10.5,
                              fontWeight: _railLetter == letter
                                  ? FontWeight.w900
                                  : FontWeight.w700,
                              height: 1.0,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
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
                  padding: const EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    kBottomChromePadding,
                  ),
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
                      onTap: () => _openGroup(
                        context,
                        e.key,
                        e.value,
                        kind: GroupKind.album,
                      ),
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
              : _groupList(
                  context,
                  entries,
                  Icons.album_rounded,
                  kind: GroupKind.album,
                ),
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
    return _groupList(
      context,
      artists.entries.toList(),
      Icons.person_rounded,
      kind: GroupKind.artist,
    );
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
      kind: GroupKind.folder,
    );
  }

  Widget _groupList(
    BuildContext context,
    List<MapEntry<String, List<Song>>> entries,
    IconData icon, {
    bool folderStyle = false,
    GroupKind kind = GroupKind.generic,
  }) {
    return ListView.builder(
      padding: const EdgeInsets.only(top: 6, bottom: kBottomChromePadding),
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
            onTap: () => _openGroup(context, name, e.value, kind: kind),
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

  void _openGroup(
    BuildContext context,
    String title,
    List<Song> list, {
    String description = '',
    PlaylistCoverPreset? coverPreset,
    IconData coverIcon = Icons.queue_music_rounded,
    GroupKind kind = GroupKind.generic,
  }) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GroupScreen(
          c,
          title: title,
          songs: _sorted(list),
          description: description,
          coverPreset: coverPreset,
          coverIcon: coverIcon,
          kind: kind,
        ),
      ),
    );
  }

  /// Edit cover & description sheet (v1.1.7): description field plus
  /// symmetrical solid-colour swatches; glass sheet over the backdrop.
  void _editPlaylistIdentity(BuildContext context, Playlist playlist) {
    final ctrl = TextEditingController(text: playlist.description);
    var selected = effectiveCoverIndex(playlist.name, playlist.coverIndex);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            14,
            0,
            14,
            18 + MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: Glass(
            lens: true,
            radius: 28,
            reflectionStrength: 1.2,
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    PlaylistCover(
                      c,
                      songs: c.playlistSongs(playlist),
                      preset: playlistCoverPresets[selected],
                      size: 56,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            playlist.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            playlistCoverPresets[selected].name,
                            style: const TextStyle(color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: ctrl,
                  maxLength: 120,
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Description',
                    hintText: 'What is this playlist for?',
                    counterStyle: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Cover colours',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                // 4 + 4 symmetrical swatch rows, solid colours only.
                for (var row = 0; row < 2; row++) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (var col = 0; col < 4; col++)
                        _coverSwatch(
                          row * 4 + col,
                          selected,
                          (i) => setSheetState(() => selected = i),
                        ),
                    ],
                  ),
                  if (row == 0) const SizedBox(height: 10),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: const Text('Cancel'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          c.updatePlaylistIdentity(
                            playlist,
                            description: ctrl.text,
                            coverIndex: selected,
                          );
                          Navigator.pop(sheetContext);
                        },
                        child: const Text('Save'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _coverSwatch(int index, int selected, ValueChanged<int> onPick) {
    final preset = playlistCoverPresets[index];
    final isSelected = index == selected;
    return Semantics(
      button: true,
      selected: isSelected,
      label: preset.name,
      child: GestureDetector(
        onTap: () => onPick(index),
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected ? Colors.white : Colors.white24,
              width: isSelected ? 2.5 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: ColoredBox(color: preset.quadrants[0])),
                    Expanded(child: ColoredBox(color: preset.quadrants[1])),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: ColoredBox(color: preset.quadrants[2])),
                    Expanded(child: ColoredBox(color: preset.quadrants[3])),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _playlistsTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: kBottomChromePadding),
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
        // Favorites as a built-in smart playlist, with the same
        // mosaic cover identity as user playlists (v1.1.7).
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Glass(
            radius: 22,
            blur: false,
            tint: c.scheme.tertiaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            onTap: () => _openGroup(
              context,
              'Favorites',
              c.favoriteSongs,
              description: 'Songs you marked with a heart.',
              coverPreset: playlistCoverPresets[3],
              coverIcon: Icons.favorite_rounded,
            ),
            child: Row(
              children: [
                PlaylistCover(
                  c,
                  songs: c.favoriteSongs,
                  preset: playlistCoverPresets[3],
                  size: 64,
                  badgeIcon: Icons.favorite_rounded,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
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
                      const Text(
                        'Songs you marked with a heart.',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white70),
                      ),
                      Text(
                        playlistMetaLabel(c.favoriteSongs),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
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
              onTap: () => _openGroup(
                context,
                p.name,
                c.playlistSongs(p),
                description: p.description,
                coverPreset: coverPresetFor(p),
              ),
              child: Row(
                children: [
                  PlaylistCover(
                    c,
                    songs: c.playlistSongs(p),
                    preset: coverPresetFor(p),
                    size: 64,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (p.description.isNotEmpty)
                          Text(
                            p.description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70),
                          ),
                        Text(
                          playlistMetaLabel(c.playlistSongs(p)),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.55),
                            fontSize: 12.5,
                          ),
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
                      if (v == 'identity') {
                        _editPlaylistIdentity(context, p);
                      } else if (v == 'rename') {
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
                        value: 'identity',
                        child: Text(
                          'Edit cover & description',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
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

/// Album / artist / folder / genre / playlist detail with play-all +
/// shuffle.
///
/// v1.1.8 (Phonograph Plus inspiration): non-playlist pages open with
/// a classic colour header — a solid saturated band derived from the
/// first track's artwork dominant colour (stable per-title colour
/// when the artwork has none), large centred artwork, title/subtitle
/// and count/time chips on the band, and floating liquid-glass
/// Play all / Shuffle pills overlapping the band's bottom edge so
/// saturated colour passes behind the glass. Playlists keep their
/// v1.1.7 mosaic-cover header. Glass surfaces are the existing lens
/// widgets, untouched — single uniform outline, no ash, no tint.
class GroupScreen extends StatefulWidget {
  final AppController c;
  final String title;
  final List<Song> songs;

  /// Playlist identity (v1.1.7): when a cover preset is given, a
  /// centred mosaic cover + description header sits above the list.
  final String description;
  final PlaylistCoverPreset? coverPreset;
  final IconData coverIcon;

  /// Which collection this is; drives the colour-header label,
  /// subtitle and artwork shape (artist = circle).
  final GroupKind kind;
  const GroupScreen(
    this.c, {
    super.key,
    required this.title,
    required this.songs,
    this.description = '',
    this.coverPreset,
    this.coverIcon = Icons.queue_music_rounded,
    this.kind = GroupKind.generic,
  });

  @override
  State<GroupScreen> createState() => _GroupScreenState();
}

class _GroupScreenState extends State<GroupScreen> {
  AppController get c => widget.c;
  String get title => widget.title;
  List<Song> get songs => widget.songs;
  String get description => widget.description;
  PlaylistCoverPreset? get coverPreset => widget.coverPreset;
  IconData get coverIcon => widget.coverIcon;
  GroupKind get kind => widget.kind;

  /// Artwork dominant colour for the header band, resolved once.
  /// Null (no artwork / grey art) falls back to a per-title colour.
  late final Future<Color?> _artworkSeed = _resolveArtworkSeed();

  Future<Color?> _resolveArtworkSeed() async {
    final first = songs.firstOrNull;
    if (first == null) return null;
    final bytes = await c.artwork(first);
    if (bytes == null) return null;
    return dominantColorFromImageBytes(bytes);
  }

  void _shuffleAll() {
    final list = List.of(songs)..shuffle(math.Random());
    c.playQueue(list, 0);
  }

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
                    if (coverPreset != null) ...[
                      _plainTitleRow(context),
                      _playlistHeader(),
                      if (songs.isNotEmpty) _buttonRow(),
                    ] else
                      _colourHeader(context),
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
                              padding: const EdgeInsets.only(bottom: 40),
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

  Widget _backButton(BuildContext context) => Glass(
    radius: 18,
    lens: true,
    child: IconButton(
      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
      onPressed: () => Navigator.maybePop(context),
    ),
  );

  /// Pre-v1.1.8 title row, kept for playlist pages.
  Widget _plainTitleRow(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Row(
        children: [
          _backButton(context),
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
    );
  }

  /// v1.1.7 playlist mosaic header, unchanged.
  Widget _playlistHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: Glass(
        radius: 26,
        blur: false,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          children: [
            PlaylistCover(
              c,
              songs: songs,
              preset: coverPreset!,
              size: 104,
              badgeIcon: coverIcon,
            ),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                description,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              playlistMetaLabel(songs),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buttonRow() {
    return Padding(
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
              onPressed: _shuffleAll,
              icon: const Icon(Icons.shuffle_rounded),
              label: const Text('Shuffle'),
            ),
          ),
        ],
      ),
    );
  }

  /// Solid colour band + floating glass actions overlapping its edge,
  /// then a band-tinted "Songs" section chip above the list.
  Widget _colourHeader(BuildContext context) {
    return FutureBuilder<Color?>(
      future: _artworkSeed,
      builder: (context, snap) {
        final seed = snap.data ?? fallbackDetailSeed(c.scheme.primary, title);
        final band = detailBandColor(seed, title: title);
        final chip = detailChipColor(band);
        final subtitle = detailSubtitle(kind, title, songs);
        return Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  key: const Key('detail-header-band'),
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: band,
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(30),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 44),
                  child: Column(
                    children: [
                      // Back button left, kind chip centred, matching
                      // spacer right — symmetrical header row.
                      Row(
                        children: [
                          _backButton(context),
                          Expanded(
                            child: Center(child: _chip(chip, kind.headerLabel)),
                          ),
                          const SizedBox(width: 48),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (songs.isNotEmpty)
                        Artwork(
                          c,
                          songs.first,
                          size: 148,
                          radius: kind == GroupKind.artist ? 74 : 26,
                        )
                      else
                        Container(
                          width: 148,
                          height: 148,
                          decoration: BoxDecoration(
                            color: chip,
                            borderRadius: BorderRadius.circular(
                              kind == GroupKind.artist ? 74 : 26,
                            ),
                          ),
                          child: const Icon(
                            Icons.music_note_rounded,
                            color: Colors.white,
                            size: 56,
                          ),
                        ),
                      const SizedBox(height: 16),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          height: 1.15,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 5),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.88),
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _chip(chip, detailCountLabel(songs)),
                          const SizedBox(width: 8),
                          _chip(chip, detailDurationLabel(songs)),
                        ],
                      ),
                    ],
                  ),
                ),
                // Floating glass actions straddling the band edge:
                // saturated band colour behind the top half, backdrop
                // behind the bottom half — refraction has colour to
                // bend. Equal widths, centred as a pair.
                if (songs.isNotEmpty)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: -26,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _glassAction(
                          Icons.play_arrow_rounded,
                          'Play all',
                          () => c.playQueue(songs, 0),
                        ),
                        const SizedBox(width: 12),
                        _glassAction(
                          Icons.shuffle_rounded,
                          'Shuffle',
                          _shuffleAll,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            SizedBox(height: songs.isEmpty ? 14 : 40),
            if (songs.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: band,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Text(
                        'Songs',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      detailDurationLabel(songs),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _chip(Color color, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
        ),
      ),
    );
  }

  Widget _glassAction(IconData icon, String label, VoidCallback onTap) {
    return Glass(
      key: Key('detail-action-$label'),
      lens: true,
      radius: 999,
      reflectionStrength: 1.1,
      onTap: onTap,
      child: SizedBox(
        width: 148,
        height: 52,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 22),
            const SizedBox(width: 8),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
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

/// Floating now-playing circle (FAB-style, bottom-right above the nav
/// pill): one glass circle, artwork disc inset inside it with
/// breathing room, progress ring around the disc, play/pause badge
/// fully inside the bounds. Tap pops up the full-screen player,
/// expanding from the circle. Always shown — with nothing playing it
/// shows the demo/empty state and tap still opens the player.
///
/// v1.1.0 crop fix: the artwork used to fill the circle edge-to-edge
/// with BoxFit.cover, so wide waveform artwork was cut at the left/
/// right edges and the badge hung half outside (Maximoff's v1.0.9
/// screenshot). Now the disc is inset 8px from the glass edge and the
/// artwork is contained whole inside the disc — no cropping at any
/// artwork aspect ratio.
class NowPlayingCircle extends StatelessWidget {
  final AppController c;
  const NowPlayingCircle(this.c, {super.key});

  /// Outer glass diameter; artwork disc diameter (inset, uncropped).
  static const double outerSize = 70;
  static const double discSize = 50;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final song = c.current;
        final accent = accentOf(c);
        final shown = song ?? demoSong;
        return Semantics(
          button: true,
          label: song == null
              ? 'Open player'
              : 'Now playing: ${song.title}. Open player',
          child: Glass(
            radius: 999,
            lens: true,
            reflectionStrength: 1.2,
            onTap: () => Navigator.push(
              context,
              expandRoute(
                NowPlayingScreen(c),
                // The circle sits bottom-right above the pill; the
                // player lens grows out of that spot.
                alignment: const Alignment(0.80, 0.72),
              ),
            ),
            child: SizedBox(
              width: outerSize,
              height: outerSize,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Artwork disc, inset from the glass edge. Artwork is
                  // contained whole (never cover-cropped) on a deep
                  // solid ground so waveform art keeps both edges.
                  Container(
                    key: const Key('now-playing-disc'),
                    width: discSize,
                    height: discSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: HSLColor.fromColor(c.scheme.primary)
                          .withSaturation(0.42)
                          .withLightness(0.10)
                          .toColor(),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: FutureBuilder<Uint8List?>(
                      future: c.artwork(shown),
                      builder: (context, snap) {
                        final bytes = snap.data;
                        if (bytes != null) {
                          return Padding(
                            padding: const EdgeInsets.all(5),
                            child: Image.memory(
                              key: const Key('now-playing-artwork'),
                              bytes,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              cacheWidth: 140,
                            ),
                          );
                        }
                        return Icon(
                          Icons.music_note_rounded,
                          color: accent,
                          size: 26,
                        );
                      },
                    ),
                  ),
                  // Progress ring around the disc, inside the glass.
                  SizedBox(
                    width: discSize + 7,
                    height: discSize + 7,
                    child: song != null && c.playerReady
                        ? StreamBuilder<Duration>(
                            stream: c.player.createPositionStream(
                              minPeriod: const Duration(milliseconds: 250),
                            ),
                            builder: (context, snap) {
                              final dur = c.player.duration ?? song.duration;
                              final pos = snap.data ?? c.player.position;
                              final f = dur.inMilliseconds <= 0
                                  ? 0.0
                                  : (pos.inMilliseconds / dur.inMilliseconds)
                                        .clamp(0.0, 1.0);
                              return CircularProgressIndicator(
                                value: f,
                                strokeWidth: 2.5,
                                backgroundColor: Colors.white.withValues(
                                  alpha: 0.22,
                                ),
                                valueColor: AlwaysStoppedAnimation(accent),
                              );
                            },
                          )
                        : CircularProgressIndicator(
                            value: 0,
                            strokeWidth: 2.5,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.22,
                            ),
                            valueColor: AlwaysStoppedAnimation(accent),
                          ),
                  ),
                  // Play/pause badge, fully inside the outer bounds.
                  // Badge centre must stay inside the ring: at
                  // right/bottom 3 its edge reached 40.7px from centre
                  // vs the 35px ring radius, so the circular clip cut
                  // it (flagged twice). At 10/10 the farthest badge
                  // point is ~32px — fully inside with margin.
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      key: const Key('now-playing-badge'),
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent,
                        border: Border.all(
                          color: Colors.black.withValues(alpha: 0.35),
                          width: 1,
                        ),
                      ),
                      child: c.playerReady
                          ? StreamBuilder<PlayerState>(
                              stream: c.player.playerStateStream,
                              builder: (context, snap) => Icon(
                                (snap.data?.playing ?? false)
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: c.scheme.onPrimary,
                                size: 15,
                              ),
                            )
                          : Icon(
                              Icons.play_arrow_rounded,
                              color: c.scheme.onPrimary,
                              size: 15,
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
