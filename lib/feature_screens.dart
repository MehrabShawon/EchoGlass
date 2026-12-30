import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'detail_header.dart';
import 'glass.dart';
import 'library_screen.dart';
import 'models.dart';
import 'widgets.dart';

Widget _page(BuildContext context, AppController c, String title, Widget body) {
  return Scaffold(
    backgroundColor: Colors.black,
    body: Stack(
      fit: StackFit.expand,
      children: [
        GlowBackdrop(song: c.current, accent: accentOf(c)),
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
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _entry(
  BuildContext context,
  AppController c,
  IconData icon,
  String title,
  String subtitle,
  List<Song> songs, {
  Color? tint,
  GroupKind kind = GroupKind.generic,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Glass(
      radius: 20,
      blur: false,
      tint: tint ?? Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              GroupScreen(c, title: title, songs: songs, kind: kind),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, color: tint ?? accentOf(c), size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.68),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '${songs.length} songs',
            style: const TextStyle(color: Colors.white70),
          ),
        ],
      ),
    ),
  );
}

/// Spotify-style smart playlists, computed locally from the library and
/// play history. Nothing leaves the device.
class SmartPlaylistsScreen extends StatelessWidget {
  final AppController c;
  const SmartPlaylistsScreen(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) => _page(
        context,
        c,
        'Smart playlists',
        ListView(
          padding: const EdgeInsets.only(top: 6, bottom: 28),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Glass(
                radius: 20,
                blur: false,
                tint: Theme.of(context).colorScheme.secondaryContainer,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                onTap: c.playDailyMix,
                child: Row(
                  children: [
                    Icon(
                      Icons.auto_awesome_rounded,
                      color: Theme.of(context).colorScheme.secondary,
                      size: 30,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Daily Mix',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'Fresh every day, seeded by what you play',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.68),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.play_arrow_rounded, color: Colors.white),
                  ],
                ),
              ),
            ),
            _entry(
              context,
              c,
              Icons.new_releases_rounded,
              'Recently Added',
              'Newest files in your library',
              c.smartRecentlyAdded,
            ),
            _entry(
              context,
              c,
              Icons.trending_up_rounded,
              'Most Played',
              'Your all-time heavy rotation',
              c.mostPlayed,
            ),
            _entry(
              context,
              c,
              Icons.repeat_rounded,
              'On Repeat',
              'Most played in the last 30 days',
              c.smartOnRepeat,
            ),
            _entry(
              context,
              c,
              Icons.hourglass_empty_rounded,
              'Never Played',
              'Songs still waiting for a first listen',
              c.smartNeverPlayed,
            ),
            if (c.smartByDecade.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 18, 18, 4),
                child: Text(
                  'By decade',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              for (final e in c.smartByDecade.entries)
                _entry(
                  context,
                  c,
                  Icons.calendar_month_rounded,
                  e.key,
                  'Released in the ${e.key}',
                  e.value,
                ),
            ],
            if (c.smartByGenre.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 18, 18, 4),
                child: Text(
                  'By genre',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              for (final e in c.smartByGenre.entries)
                _entry(
                  context,
                  c,
                  Icons.theater_comedy_rounded,
                  e.key,
                  'Genre from your file tags',
                  e.value,
                  kind: GroupKind.genre,
                ),
            ],
            if (c.smartByDecade.isEmpty && c.smartByGenre.isEmpty)
              Padding(
                padding: const EdgeInsets.all(22),
                child: Text(
                  'Decade and genre playlists appear when your files carry year/genre tags.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Listening stats / mini-Wrapped, all from local play history.
class StatsScreen extends StatelessWidget {
  final AppController c;
  const StatsScreen(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final st = c.stats;
        final accent = accentOf(c);
        final minutes = st.totalListenedMs ~/ 60000;
        final summary =
            'My EchoGlass Wrapped: ${st.totalPlays} plays, '
            '$minutes minutes listened, '
            '${st.currentStreakDays}-day streak'
            '${st.topSongs.isEmpty ? '' : ', top song: ${st.topSongs.first.$1.title}'}'
            '${st.topArtists.isEmpty ? '' : ', top artist: ${st.topArtists.first.$1}'}.';
        Widget stat(String label, String value, IconData icon) => Expanded(
          child: Glass(
            radius: 22,
            padding: const EdgeInsets.all(14),
            // Full-width centred column (same left-hug fix as player
            // tiles: bare Column shrink-wraps inside the Glass stack).
            child: SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(icon, color: accent, size: 26),
                  const SizedBox(height: 6),
                  Text(
                    value,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.68),
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        return _page(
          context,
          c,
          'Your Wrapped',
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
            children: [
              // Shareable card (screenshot-friendly; Copy shares the text).
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  color: c.scheme.surfaceContainerHigh,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'EchoGlass Wrapped',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      summary,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: summary));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Wrapped summary copied.'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_rounded),
                      label: const Text('Copy summary'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  stat(
                    'total plays',
                    '${st.totalPlays}',
                    Icons.play_circle_rounded,
                  ),
                  const SizedBox(width: 10),
                  stat('minutes listened', '$minutes', Icons.timer_rounded),
                  const SizedBox(width: 10),
                  stat(
                    'plays (30 days)',
                    '${st.playsLast30Days}',
                    Icons.calendar_month_rounded,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  stat(
                    'current streak',
                    '${st.currentStreakDays}d',
                    Icons.local_fire_department_rounded,
                  ),
                  const SizedBox(width: 10),
                  stat(
                    'longest streak',
                    '${st.longestStreakDays}d',
                    Icons.emoji_events_rounded,
                  ),
                  const SizedBox(width: 10),
                  stat(
                    'songs in library',
                    '${c.songs.length}',
                    Icons.library_music_rounded,
                  ),
                ],
              ),
              if (st.topSongs.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(2, 20, 2, 6),
                  child: Text(
                    'Top songs',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                for (var i = 0; i < st.topSongs.length; i++)
                  ListTile(
                    leading: Text(
                      '${i + 1}',
                      style: TextStyle(
                        color: accent,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    title: Text(
                      st.topSongs[i].$1.title,
                      style: const TextStyle(color: Colors.white),
                    ),
                    subtitle: Text(
                      st.topSongs[i].$1.artist,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.68),
                      ),
                    ),
                    trailing: Text(
                      '${st.topSongs[i].$2} plays',
                      style: const TextStyle(color: Colors.white70),
                    ),
                    onTap: () =>
                        c.playQueue(st.topSongs.map((e) => e.$1).toList(), i),
                  ),
              ],
              if (st.topArtists.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(2, 20, 2, 6),
                  child: Text(
                    'Top artists',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                for (final a in st.topArtists)
                  ListTile(
                    leading: Icon(Icons.person_rounded, color: accent),
                    title: Text(
                      a.$1,
                      style: const TextStyle(color: Colors.white),
                    ),
                    trailing: Text(
                      '${a.$2} plays',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
              ],
              if (st.totalPlays == 0)
                Padding(
                  padding: const EdgeInsets.all(22),
                  child: Text(
                    'Play some songs and your Wrapped will grow here — top songs, minutes and streaks, all offline.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Duplicate finder + storage-by-folder view.
class LibraryToolsScreen extends StatelessWidget {
  final AppController c;
  const LibraryToolsScreen(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final accent = accentOf(c);
        final dupes = c.duplicateGroups;
        final folders = c.storageFolders;
        final totalBytes = folders.values.fold<int>(0, (a, b) => a + b);
        return _page(
          context,
          c,
          'Library tools',
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
            children: [
              Glass(
                radius: 24,
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(Icons.storage_rounded, color: accent, size: 30),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${c.songs.length} songs • ${fmtSize(totalBytes)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'Total library size on this device',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.68),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(2, 20, 2, 6),
                child: Text(
                  'Storage by folder',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (folders.isEmpty)
                Text(
                  'No folders yet.',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
                ),
              for (final e in folders.entries)
                ListTile(
                  leading: Icon(Icons.folder_rounded, color: accent),
                  title: Text(
                    e.key.isEmpty ? '(root)' : e.key,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white),
                  ),
                  trailing: Text(
                    fmtSize(e.value),
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(2, 20, 2, 6),
                child: Text(
                  'Possible duplicates',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              if (dupes.isEmpty)
                Text(
                  'No duplicates found — same title, artist and length would show up here. EchoGlass never deletes files; review and remove copies in your files app.',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
                ),
              for (final group in dupes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Glass(
                    radius: 20,
                    blur: false,
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${group.first.title} — ${group.first.artist} (${group.length} copies)',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final s in group)
                          Text(
                            '• ${s.path.isEmpty ? s.uri : s.path} • ${fmtSize(s.sizeBytes)}',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontSize: 12.5,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
