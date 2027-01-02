import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app.dart';
import 'glass.dart';
import 'motion.dart';
import 'models.dart';
import 'player.dart';
import 'player_screen.dart';
import 'replay_gain.dart';
import 'smart.dart';
import 'tag_edit.dart';

/// Bottom scroll clearance for shell lists: 170 clears the
/// floating player capsule (top at 105) with room to spare.
/// The capsule floats above the system navigation bar, so
/// the clearance grows by the same viewPadding inset —
/// otherwise the last rows would hide behind the raised
/// capsule under 3-button navigation. Inset 0 (gesture nav)
/// keeps the old 170 exactly.
double capsuleClearance(BuildContext context) =>
    170 + MediaQuery.viewPaddingOf(context).bottom;

void openPlayer(BuildContext context, AppState state) {
  Navigator.of(context).push(
    PageRouteBuilder(
      transitionDuration: motionDuration(
        context,
        const Duration(milliseconds: 460),
      ),
      reverseTransitionDuration: motionDuration(
        context,
        const Duration(milliseconds: 340),
      ),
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

void songMenu(BuildContext context, AppState state, Song song) {
  showGlassSheet(
    context,
    state,
    // Scrollable: 7 rows overflow the 85% sheet cap in
    // landscape / large text.
    SingleChildScrollView(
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
            title: Text(
              state.player.favorites.contains(song.id)
                  ? 'Remove from favorites'
                  : 'Add to favorites',
              style: TextStyle(color: context.fg),
            ),
            onTap: () {
              state.player.toggleFavorite(song.id);
              state.saveFavorites();
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: Icon(Icons.skip_next_rounded, color: context.fg),
            title: Text('Play next', style: TextStyle(color: context.fg)),
            onTap: () {
              state.player.playNext(song);
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: Icon(Icons.queue_music_rounded, color: context.fg),
            title: Text('Add to queue', style: TextStyle(color: context.fg)),
            onTap: () {
              state.player.addToQueue(song);
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: Icon(Icons.playlist_add_rounded, color: context.fg),
            title: Text('Add to playlist', style: TextStyle(color: context.fg)),
            onTap: () {
              Navigator.pop(context);
              addToPlaylist(context, state, song);
            },
          ),
          if (!song.isCue && tagEditSupportedPath(song.path))
            ListTile(
              leading: Icon(Icons.sell_outlined, color: context.fg),
              title: Text('Edit tags', style: TextStyle(color: context.fg)),
              subtitle: Text(
                'Saves a tagged copy — original untouched',
                style: TextStyle(color: context.sub),
              ),
              onTap: () {
                Navigator.pop(context);
                editTags(context, state, song);
              },
            ),
          ListTile(
            leading: Icon(Icons.info_outline_rounded, color: context.fg),
            title: Text('Song details', style: TextStyle(color: context.fg)),
            onTap: () {
              Navigator.pop(context);
              showDialog(
                context: context,
                builder: (_) => AlertDialog(
                  backgroundColor: state.sheetColor,
                  shape: ContinuousRectangleBorder(
                    borderRadius: BorderRadius.circular(64),
                  ),
                  title: Text(song.title, style: TextStyle(color: context.fg)),
                  content: FutureBuilder<Map<String, dynamic>>(
                    future: fetchAudioInfo(song),
                    builder: (context, snap) {
                      if (snap.connectionState == ConnectionState.waiting) {
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: context.sub,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              'Reading file…',
                              style: TextStyle(color: context.sub),
                            ),
                          ],
                        );
                      }
                      final info = snap.data ?? {};
                      final quality = [
                        if (info['bitsPerSample'] != null)
                          '${info['bitsPerSample']}-bit',
                        if (info['sampleRateHz'] != null)
                          '${((info['sampleRateHz'] as num) / 1000).toStringAsFixed(1)}kHz',
                        if (info['bitrateKbps'] != null)
                          '${info['bitrateKbps']}kbps',
                        if (info['sizeBytes'] != null)
                          '${((info['sizeBytes'] as num) / 1048576).toStringAsFixed(1)}MB',
                      ].join(' • ');
                      return Text(
                        'Artist: ${song.artist}\nAlbum: ${song.album}\n'
                        'Duration: ${fmtDuration(song.duration)}\n'
                        '${song.genre.isNotEmpty ? 'Genre: ${song.genre}\n' : ''}'
                        '${song.year > 0 ? 'Year: ${song.year}\n' : ''}'
                        'Folder: ${song.folder}\n'
                        'Format: ${song.path.contains('.') ? song.path.split('.').last.toUpperCase() : 'Audio'}'
                        '${quality.isEmpty ? '' : '\nQuality: $quality'}',
                        style: TextStyle(color: context.sub),
                      );
                    },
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
    handle: true,
    padding: const EdgeInsets.fromLTRB(8, 18, 8, 12),
  );
}

/// Tag editor: fields prefilled from the library, saved as a
/// tagged COPY through the system picker. The original file is
/// never modified, so it remains the backup.
void editTags(BuildContext context, AppState state, Song song) {
  final title = TextEditingController(text: song.title);
  final artist = TextEditingController(text: song.artist);
  final album = TextEditingController(text: song.album);
  final genre = TextEditingController(text: song.genre);
  final year = TextEditingController(text: song.year > 0 ? '${song.year}' : '');
  final track = TextEditingController(
    text: song.trackNumber > 0 ? '${song.trackNumber}' : '',
  );
  final controllers = [title, artist, album, genre, year, track];
  var busy = false;
  String? error;
  showGlassSheet(
    context,
    state,
    StatefulBuilder(
      builder: (sheetCtx, setSheet) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Edit tags',
              style: TextStyle(
                color: context.fg,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Orbital writes a tagged copy where you choose. '
              'Your original file is never changed — it stays '
              'as the backup.',
              style: TextStyle(color: context.sub, height: 1.35),
            ),
            const SizedBox(height: 14),
            for (final (label, controller, numeric) in [
              ('Title', title, false),
              ('Artist', artist, false),
              ('Album', album, false),
              ('Genre', genre, false),
              ('Year', year, true),
              ('Track', track, true),
            ]) ...[
              TextField(
                controller: controller,
                keyboardType: numeric
                    ? TextInputType.number
                    : TextInputType.text,
                style: TextStyle(color: context.fg),
                decoration: InputDecoration(
                  labelText: label,
                  labelStyle: TextStyle(color: context.sub),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (error != null) ...[
              Text(
                error!,
                style: TextStyle(
                  color: Theme.of(sheetCtx).colorScheme.error,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: busy ? null : () => Navigator.pop(sheetCtx),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: busy
                        ? null
                        : () async {
                            final edits = TagEdits(
                              title: title.text,
                              artist: artist.text,
                              album: album.text,
                              genre: genre.text,
                              year: int.tryParse(year.text.trim()) ?? 0,
                              track: int.tryParse(track.text.trim()) ?? 0,
                            );
                            if (edits.isEmpty) {
                              setSheet(
                                () => error = 'Add at least one tag to save.',
                              );
                              return;
                            }
                            setSheet(() {
                              busy = true;
                              error = null;
                            });
                            final header = await prepareTaggedHeader(
                              song,
                              edits,
                            );
                            if (!sheetCtx.mounted) return;
                            if (header == null) {
                              setSheet(() {
                                busy = false;
                                error =
                                    'Could not read this file\'s tags '
                                    'safely — nothing was written.';
                              });
                              return;
                            }
                            final base = song.path
                                .split('/')
                                .last
                                .replaceAll(
                                  RegExp(
                                    r'\.(mp3|flac)$',
                                    caseSensitive: false,
                                  ),
                                  '',
                                );
                            final ext =
                                song.path.toLowerCase().endsWith('.flac')
                                ? 'flac'
                                : 'mp3';
                            final ok = await saveTaggedCopy(
                              song,
                              '$base (tagged).$ext',
                              header,
                            );
                            if (!sheetCtx.mounted || !context.mounted) {
                              return;
                            }
                            Navigator.pop(context);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  ok
                                      ? 'Tagged copy saved. Rescan in '
                                            'Studio if it does not appear.'
                                      : 'Save cancelled — original '
                                            'untouched.',
                                ),
                              ),
                            );
                            if (ok) state.rescan();
                          },
                    child: Text(busy ? 'Preparing…' : 'Save tagged copy'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    handle: true,
    padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
  ).whenComplete(() {
    for (final c in controllers) {
      c.dispose();
    }
  });
}

void addToPlaylist(BuildContext context, AppState state, Song song) {
  final controller = TextEditingController();
  showGlassSheet(
    context,
    state,
    SingleChildScrollView(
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
          // Scrollable: many playlists overflowed the sheet.
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.45,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final p in state.playlists)
                  ListTile(
                    leading: Icon(Icons.layers_rounded, color: context.fg),
                    title: Text(p.name, style: TextStyle(color: context.fg)),
                    subtitle: Text(
                      '${p.songIds.length} songs',
                      style: TextStyle(color: context.sub),
                    ),
                    onTap: () {
                      if (!p.songIds.contains(song.id)) {
                        p.songIds.add(song.id);
                      }
                      state.savePlaylists();
                      Navigator.pop(context);
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  label: 'New playlist name',
                  child: TextField(
                    controller: controller,
                    style: TextStyle(color: context.fg),
                    decoration: InputDecoration(
                      hintText: 'New playlist name',
                      hintStyle: TextStyle(color: context.sub),
                    ),
                  ),
                ),
              ),
              FilledButton(
                onPressed: () {
                  final name = controller.text.trim();
                  if (name.isEmpty) return;
                  state.playlists.add(Playlist(name: name, songIds: [song.id]));
                  state.savePlaylists();
                  Navigator.pop(context);
                },
                child: const Text('Create'),
              ),
            ],
          ),
        ],
      ),
    ),
    handle: true,
    padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
  ).whenComplete(controller.dispose);
}

/// Fixed-column rows for chip/swatch groups (EQ presets,
/// ReplayGain modes, accent colours). A Wrap left ragged rows:
/// every chip sized to its label, so columns never lined up and
/// the last row started wherever the previous one ended. Here
/// every cell is the same width, incomplete last rows keep the
/// column grid, and large text / narrow panels drop to fewer,
/// wider columns instead of shrinking labels to unreadable.
class _FixedRows extends StatelessWidget {
  const _FixedRows({
    required this.children,
    required this.columns,
    required this.largeTextColumns,
    this.minHeight = 52,
  });
  final List<Widget> children;
  final int columns;
  final int largeTextColumns;

  /// Row floor: swatch/icon-over-label chips are taller than
  /// text-only chips and overflowed the 52 default.
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
        final cols = (scale > 1.25 || constraints.maxWidth < 230)
            ? largeTextColumns
            : columns;
        return Column(
          children: [
            for (var start = 0; start < children.length; start += cols) ...[
              if (start > 0) const SizedBox(height: 10),
              // Fixed row height + stretch: chip height otherwise
              // varies with its fitted label at large text, so
              // centred cells had ragged tops/bottoms. Height
              // grows with text scale so short labels never clip.
              SizedBox(
                height: scale * 24 + 20 > minHeight
                    ? scale * 24 + 20
                    : minHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var c = 0; c < cols; c++) ...[
                      if (c > 0) const SizedBox(width: 10),
                      Expanded(
                        child: start + c < children.length
                            ? children[start + c]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Label + right-aligned fixed-width value (Loudness 3 dB,
/// preamp +3 dB): values line up in one column instead of
/// trailing the label at whatever x the words ended.
Widget _valueRow(BuildContext context, String label, String value) {
  return Row(
    children: [
      Expanded(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: context.fg, fontWeight: FontWeight.w800),
        ),
      ),
      const SizedBox(width: 12),
      SizedBox(
        width: 76,
        child: Text(
          value,
          maxLines: 1,
          textAlign: TextAlign.right,
          style: TextStyle(
            color: context.fg,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    ],
  );
}

/// One equalizer band: frequency | slider | gain. Frequency and
/// gain sit in fixed 56px columns (gain right-aligned, tabular,
/// signed '+3 dB') so every slider starts and ends at the same
/// x. At large text or narrow widths the labels move to their
/// own row above a full-width slider instead of wrapping inside
/// their columns and making band rows uneven heights.
/// Disabled (EQ off) dims the labels and disables the slider, so
/// the row never looks adjustable while it does nothing.
class EqBandRow extends StatelessWidget {
  const EqBandRow({
    super.key,
    required this.frequencyLabel,
    required this.gainDb,
    required this.minDb,
    required this.maxDb,
    required this.enabled,
    required this.onChanged,
    this.onChangeEnd,
  });
  final String frequencyLabel;
  final double gainDb;
  final double minDb;
  final double maxDb;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final labelColor = enabled
        ? context.sub
        : context.sub.withValues(alpha: 0.45);
    final freq = Text(
      frequencyLabel,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: labelColor,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final gain = Text(
      '${gainDb >= 0 ? '+' : ''}${gainDb.toStringAsFixed(0)} dB',
      maxLines: 1,
      textAlign: TextAlign.right,
      style: TextStyle(
        color: labelColor,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final slider = Slider(
      value: gainDb.clamp(minDb, maxDb),
      min: minDb,
      max: maxDb,
      semanticFormatterCallback: (v) =>
          '$frequencyLabel ${v >= 0 ? '+' : ''}${v.round()} decibels',
      onChanged: enabled ? onChanged : null,
      onChangeEnd: enabled ? onChangeEnd : null,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
        if (scale > 1.3 || constraints.maxWidth < 260) {
          return Column(
            children: [
              Row(
                children: [
                  Expanded(child: freq),
                  const SizedBox(width: 12),
                  SizedBox(width: 64, child: gain),
                ],
              ),
              slider,
            ],
          );
        }
        return Row(
          children: [
            SizedBox(width: 56, child: freq),
            Expanded(child: slider),
            SizedBox(width: 56, child: gain),
          ],
        );
      },
    );
  }
}

/// Screen heading: kicker + title, with a circle accent.
/// Left inset 16 matches panels/rows/chips below it (was 20,
/// section labels 22 — three left edges on one screen).
Widget orbitTitle(BuildContext context, String kicker, String title) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 84, 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Kicker(kicker),
              const SizedBox(height: 4),
              Semantics(
                header: true,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    maxLines: 1,
                    style: TextStyle(
                      color: context.fg,
                      fontSize: 40,
                      height: 1.0,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1.0,
                    ),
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

Widget sectionLabel(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.fromLTRB(16, 26, 84, 12),
  child: Row(
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: context.fg, shape: BoxShape.circle),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Semantics(
          header: true,
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: context.fg,
              fontSize: 21,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.4,
            ),
          ),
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
    this.alternates = const [],
    this.size = 250,
  });
  final AppState state;
  final Song song;
  final List<Song> alternates;
  final double size;

  @override
  State<DiscStage> createState() => _DiscStageState();
}

class _DiscStageState extends State<DiscStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 28))
        ..addStatusListener((status) {
          // Wrap seamlessly; repeat() can jump back to the start
          // angle when resuming after a pause (visual pass).
          if (status == AnimationStatus.completed) _spin.forward(from: 0);
        });

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Tiny stages (landscape/split player): inner sizes are
    // size-26/size-44 with a fixed 72px centre orb, which went
    // negative below ~90px. Render at design size and scale down.
    if (widget.size < 140) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: FittedBox(fit: BoxFit.contain, child: _stage(context, 240)),
      );
    }
    return _stage(context, widget.size);
  }

  Widget _stage(BuildContext context, double size) {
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
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: 0.45),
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
                color: Theme.of(context).colorScheme.primary
                    .withValues(alpha: 0.22),
                width: 6,
              ),
            ),
          ),
          StreamBuilder<bool>(
            stream: widget.state.player.playing,
            builder: (_, snap) {
              final playing =
                  (snap.data ?? false) &&
                  widget.state.player.current?.id == widget.song.id &&
                  !MediaQuery.disableAnimationsOf(context);
              if (playing && !_spin.isAnimating) _spin.forward();
              if (!playing && _spin.isAnimating) _spin.stop();
              return ButterSpring(
                // Disc breathes out on play, settles on pause.
                target: playing ? 1.035 : 1.0,
                spring: Butter.settle,
                builder: (_, scale, child) =>
                    Transform.scale(scale: scale, child: child),
                child: RotationTransition(
                turns: _spin,
                child: Artwork(
                  song: widget.song,
                  alternates: widget.alternates,
                  size: size - 44,
                  radius: (size - 44) / 2,
                ),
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
                style: widget.state.playerGlass,
                // Clear glass centre orb over artwork/rings.
                // over the artwork scenery capture.
                icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                tooltip: playing ? 'Pause' : 'Play ${widget.song.title}',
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
    // Transport orbs fit their quarter of the rail-clear column:
    // at 320 wide the slot is 55px, so the 62px prev/next orbs
    // rendered as 55x62 ellipses. Visual shrinks to the slot
    // (target stays >=48); normal widths keep designed sizes.
    final transportSlot = (MediaQuery.sizeOf(context).width - 100) / 4;
    double orbSize(double desired) {
      final fit = transportSlot - 4;
      return (fit < desired ? fit : desired).clamp(40.0, desired);
    }

    final songs = state.songs;
    // Recent = actually played recently (history), falling back
    // to recently added before anything has been played.
    final byId = {for (final s in songs) s.id: s};
    final played = state.player.history
        .map((id) => byId[id])
        .whereType<Song>()
        .toList();
    final recent = played.isNotEmpty
        ? played
        : sortLibrarySongs(songs, 'Recent');
    // Decorate once: labels must not be recomputed per
    // sort comparison.
    final albumEntries =
        (state.groupBy((s) => s.albumKey, cacheKey: 'albumKey').values.map((v) {
              final entry = [...v]..sort(compareAlbumOrder);
              return (
                label: representativeLabel(entry.map((s) => s.album)),
                owner: albumArtistLabel(entry),
                entry: entry,
              );
            }).toList()..sort((a, b) {
              final c = compareLibraryText(a.label, b.label);
              if (c != 0) return c;
              final owner = compareLibraryText(a.owner, b.owner);
              return owner != 0
                  ? owner
                  : a.entry.first.albumKey.compareTo(b.entry.first.albumKey);
            }))
            .map((e) => e.entry)
            .toList();
    final hero =
        state.player.current ?? (recent.isNotEmpty ? recent.first : null);
    final favs = songs
        .where((s) => state.player.favorites.contains(s.id))
        .toList();
    return ListView(
      padding: EdgeInsets.only(bottom: capsuleClearance(context)),
      children: [
        if (hero != null) ...[
          const SizedBox(height: 6),
          // One rail-clear column for the whole hero: left 16 /
          // right 84, the same extent as the transport and chip
          // rows below. Disc, title and rows used to centre on
          // three different x axes (disc in 0..w-84, title in
          // 24..w-84, rows in 16..w-84). Disc keeps >=16px side
          // gaps inside that column even on narrow/split screens.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 84, 0),
            child: Center(
              child: DiscStage(
                state: state,
                song: hero,
                size: (MediaQuery.sizeOf(context).width - 132).clamp(
                  140.0,
                  250.0,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 84, 0),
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
                  // Centred like the title: a long line filled the
                  // column and fell back to left-aligned.
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: context.fg.withValues(alpha: 0.82),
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
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Center(
                    child: GlassOrb(
                      state: state,
                      icon: Icons.shuffle_rounded,
                      size: orbSize(54),
                      tooltip: 'Shuffle',
                      active: state.player.shuffle,
                      toggled: state.player.shuffle,
                      onTap: () =>
                          state.player.setShuffle(!state.player.shuffle),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: GlassOrb(
                      state: state,
                      icon: Icons.skip_previous_rounded,
                      size: orbSize(62),
                      tooltip: 'Previous track',
                      iconSize: 32,
                      onTap: state.player.previous,
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: GlassOrb(
                      state: state,
                      icon: Icons.skip_next_rounded,
                      size: orbSize(62),
                      tooltip: 'Next track',
                      iconSize: 32,
                      onTap: state.player.next,
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: GlassOrb(
                      state: state,
                      icon: state.player.favorites.contains(hero.id)
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: orbSize(54),
                      tooltip: 'Favorite',
                      active: state.player.favorites.contains(hero.id),
                      toggled: state.player.favorites.contains(hero.id),
                      onTap: () {
                        state.player.toggleFavorite(hero.id);
                        state.saveFavorites();
                      },
                    ),
                  ),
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
        if (albumEntries.isNotEmpty) ...[
          sectionLabel(context, 'Album orbits'),
          SizedBox(
            // Exactly the tile height (was 162 for a 150 tile:
            // 12px of dead space under every orbit). List padding
            // 11/79 + 5px item padding puts the first tile's left
            // edge on the shared 16 inset and the last tile's
            // right edge on the shared rail-clear 84.
            height: 150,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(11, 0, 79, 0),
              itemCount: albumEntries.length,
              itemBuilder: (_, i) {
                final entry = albumEntries[i];
                final first = entry.first;
                final albumLabel = representativeLabel(
                  entry.map((s) => s.album),
                );
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: A11yButton(
                    label:
                        '$albumLabel, ${albumArtistLabel(entry)}, '
                        '${entry.length} songs',
                    radius: 34,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SongListScreen(
                          state: state,
                          title: albumLabel,
                          songs: entry,
                        ),
                      ),
                    ),
                    child: SizedBox(
                      width: 150,
                      child: Stack(
                        children: [
                          Artwork(
                            song: first,
                            alternates: entry,
                            size: 150,
                            radius: 34,
                          ),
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
                                      albumLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: context.fg,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 14,
                                      ),
                                    ),
                                    Text(
                                      '${albumArtistLabel(entry)} • '
                                      '${entry.length} songs',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: context.fg.withValues(
                                          alpha: 0.88,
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
        if (songs.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 84, 0),
            child: GlassPanel(
              state: state,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'No music found yet',
                    style: TextStyle(
                      color: context.fg,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Add audio files to this device, then rescan. '
                    'Orbital works fully offline.',
                    style: TextStyle(color: context.sub, height: 1.4),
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
          )
        else ...[
          sectionLabel(context, 'Up next'),
          Builder(
            builder: (context) {
              // Real queue after the current track in play
              // order (shuffle-aware, wraps on repeat-all);
              // before any playback, recently played/added
              // instead of the alphabetically-first songs.
              final queue = state.player.queueSongs;
              final upIndices = state.player.upNextIndices;
              final hasUpNext = queue.isNotEmpty && upIndices.isNotEmpty;
              final upNext = hasUpNext
                  ? [for (final i in upIndices) queue[i]]
                  : recent;
              final shown = upNext.take(10).toList();
              return Column(
                children: [
                  for (var i = 0; i < shown.length; i++)
                    GlassSongRow(
                      state: state,
                      song: shown[i],
                      playing: state.player.current?.id == shown[i].id,
                      onTap: () => hasUpNext
                          ? state.player.playQueueItem(
                              upIndices[i],
                              expectedId: shown[i].id,
                            )
                          : state.player.playQueue(recent, i),
                      onMore: () => songMenu(context, state, shown[i]),
                    ),
                ],
              );
            },
          ),
        ],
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
  List<Song>? _sortedFor;
  String? _sortedBy;
  List<Song> _sorted = const [];
  static const sorts = ['Title', 'Artist', 'Album', 'Duration', 'Recent'];
  late final _searchController = TextEditingController(
    text: widget.state.query,
  );

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    // Cached: sorting the whole library on every rebuild (and
    // lowercasing per comparison) janked large libraries.
    final filtered = state.filtered;
    if (!identical(_sortedFor, filtered) || _sortedBy != sort) {
      _sortedFor = filtered;
      _sortedBy = sort;
      _sorted = sortLibrarySongs(filtered, sort);
    }
    final songs = _sorted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        orbitTitle(
          context,
          '${songs.length} tracks • swipe right to favorite',
          'Songs',
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 84, 4),
          child: GlassSurface(
            radius: 32,
            style: state.glass,
            shadow: false,
            child: Semantics(
              // Hint alone leaves the field unlabelled once it
              // has text (value replaces hint as the announcement).
              label: 'Search title, artist, album, genre',
              child: TextField(
                controller: _searchController,
                style: TextStyle(color: context.fg, fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Search title, artist, album, genre…',
                  hintStyle: TextStyle(color: context.sub),
                  prefixIcon: Icon(Icons.search_rounded, color: context.sub),
                  suffixIcon: state.query.isEmpty
                      ? null
                      : Tooltip(
                          message: 'Clear search',
                          child: A11yButton(
                            label: 'Clear search',
                            radius: 24,
                            onTap: () => setState(() {
                              _searchController.clear();
                              state.query = '';
                            }),
                            child: SizedBox(
                              width: 48,
                              height: 48,
                              child: Icon(
                                Icons.close_rounded,
                                color: context.sub,
                              ),
                            ),
                          ),
                        ),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 17),
                ),
                onChanged: (v) => setState(() => state.query = v),
              ),
            ),
          ),
        ),
        // Glass sort chips. Strip grows with text scale: the
        // fixed 64px left a 48px slot, so at 1.6x the chip's
        // FittedBox label scaled straight back down to 1.0x.
        SizedBox(
          height:
              64 +
              (MediaQuery.textScalerOf(context).scale(10) / 10 - 1).clamp(
                    0.0,
                    0.6,
                  ) *
                  20,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 10, 84, 6),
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
          child: songs.isEmpty
              ? Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    84,
                    capsuleClearance(context),
                  ),
                  child: GlassPanel(
                    state: state,
                    child: Text(
                      state.query.trim().isEmpty
                          ? 'No songs found on this device yet. Add music files '
                                'to your phone, then Rescan library '
                                'in Studio.'
                          : 'No songs match “${state.query.trim()}”. '
                                'Try fewer words.',
                      style: TextStyle(color: context.sub, fontSize: 15),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.only(
                    bottom: capsuleClearance(context),
                    top: 4,
                  ),
                  itemCount: songs.length,
                  itemBuilder: (_, i) {
                    final song = songs[i];
                    final fav = state.player.favorites.contains(song.id);
                    return Dismissible(
                      key: ValueKey(
                        'song-${song.id}|${song.uri}|${song.path}|'
                        '${song.cueStartMs}',
                      ),
                      direction: DismissDirection.startToEnd,
                      background: Container(
                        margin: const EdgeInsets.fromLTRB(16, 0, 84, 10),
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
                          color: Colors.white,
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

  List<Song> _ordered(List<Song> songs) {
    final sorted = [...songs];
    switch (mode) {
      case GroupMode.albums:
        sorted.sort(compareAlbumOrder);
      case GroupMode.artists:
        sorted.sort(compareArtistOrder);
      case GroupMode.folders:
        sorted.sort((a, b) {
          final c = compareLibraryText(a.fileName, b.fileName);
          return c != 0 ? c : a.path.compareTo(b.path);
        });
      case GroupMode.genres:
        sorted.sort((a, b) {
          final artist = compareLibraryText(a.artist, b.artist);
          if (artist != 0) return artist;
          final album = compareLibraryText(a.album, b.album);
          return album != 0 ? album : compareAlbumOrder(a, b);
        });
    }
    return sorted;
  }

  String get _title => switch (mode) {
    GroupMode.albums => 'Albums',
    GroupMode.artists => 'Artists',
    GroupMode.folders => 'Folders',
    GroupMode.genres => 'Genres',
  };

  /// Groups with identity keys, representative labels and
  /// subtitles. Identity: albums by albumKey (same-name albums
  /// stay separate, unknown albums don't merge strangers),
  /// artists/genres by normalized name (spelling variants are
  /// one group; a multi-genre song is in each of its genres),
  /// folders by canonical full path (same leaf name in
  /// different places stays separate — and is labelled with
  /// enough parent path to tell the tiles apart).
  List<({String key, String label, String subtitle, List<Song> songs})>
  _groups() {
    final groups =
        <({String key, String label, String subtitle, List<Song> songs})>[];
    switch (mode) {
      case GroupMode.albums:
        for (final e
            in state.groupBy((s) => s.albumKey, cacheKey: 'albums').entries) {
          groups.add((
            key: e.key,
            label: representativeLabel(e.value.map((s) => s.album)),
            subtitle: albumArtistLabel(e.value),
            songs: _ordered(e.value),
          ));
        }
      case GroupMode.artists:
        for (final e
            in state.groupBy((s) => s.artistKey, cacheKey: 'artists').entries) {
          groups.add((
            key: e.key,
            label: representativeLabel(e.value.map((s) => s.artist)),
            subtitle: '${e.value.length} songs',
            songs: _ordered(e.value),
          ));
        }
      case GroupMode.folders:
        final entries = state
            .groupBy((s) => s.folderKey, cacheKey: 'folders')
            .entries
            .toList();
        final labels = _folderLabels(entries);
        for (var i = 0; i < entries.length; i++) {
          groups.add((
            key: entries[i].key,
            label: labels[i],
            subtitle: '${entries[i].value.length} songs',
            songs: _ordered(entries[i].value),
          ));
        }
      case GroupMode.genres:
        for (final e
            in state
                .groupByMany((s) => s.genreKeys, cacheKey: 'genres')
                .entries) {
          final label = e.key.startsWith('\u0000')
              ? 'Unknown genre'
              : representativeLabel(
                  e.value.expand(
                    (s) => s.genreLabels.where((g) => identityKey(g) == e.key),
                  ),
                );
          groups.add((
            key: e.key,
            label: label,
            subtitle: '${e.value.length} songs',
            songs: _ordered(e.value),
          ));
        }
    }
    groups.sort((a, b) {
      final c = compareLibraryText(a.label, b.label);
      if (c != 0) return c;
      final sub = compareLibraryText(a.subtitle, b.subtitle);
      return sub != 0 ? sub : a.key.compareTo(b.key);
    });
    return groups;
  }

  /// Folder tile labels: leaf name, expanded with parent
  /// segments only where leaves collide ("Music/Rock" vs
  /// "Downloads/Rock" were indistinguishable tiles before).
  List<String> _folderLabels(List<MapEntry<String, List<Song>>> entries) {
    final paths = [
      for (final e in entries)
        e.key.startsWith('\u0000')
            ? ''
            : representativeLabel(
                e.value.map((s) => normalizeFolderPath(s.folder)),
              ),
    ];
    String labelAt(int i, int depth) {
      final path = paths[i];
      if (path.isEmpty) return 'Unknown folder';
      if (path == '/') return 'Root folder';
      final segments = path.split('/').where((x) => x.isNotEmpty).toList();
      final take = depth.clamp(1, segments.length);
      return segments.sublist(segments.length - take).join('/');
    }

    final depths = List.filled(entries.length, 1);
    for (var round = 0; round < 8; round++) {
      final byLabel = <String, List<int>>{};
      for (var i = 0; i < entries.length; i++) {
        byLabel
            .putIfAbsent(identityKey(labelAt(i, depths[i])), () => [])
            .add(i);
      }
      var expanded = false;
      for (final dup in byLabel.values) {
        if (dup.length < 2) continue;
        for (final i in dup) {
          final segments = paths[i]
              .split('/')
              .where((x) => x.isNotEmpty)
              .length;
          if (depths[i] < segments) {
            depths[i]++;
            expanded = true;
          }
        }
      }
      if (!expanded) break;
    }
    return [for (var i = 0; i < entries.length; i++) labelAt(i, depths[i])];
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups();
    // Grid content width: 16 left + 84 rail inset, 12 spacing.
    // Artwork must fill its cell exactly or every tile sits 5px
    // left of centre (visual pass). Columns grow with width:
    // fixed 2-up made ~390px tiles in landscape.
    final width = MediaQuery.sizeOf(context).width - 100;
    final columns = (width / 180).floor().clamp(2, 5);
    final tile = (width - 12 * (columns - 1)) / columns;
    // At large text on narrow tiles the count badge and the
    // label bar (both text-sized, pinned top/bottom) overlapped:
    // 320 wide + 1.6x gave a 104px tile needing ~138px. The cell
    // reflows taller (artwork centred, still square); tiles that
    // already fit keep the exact square extent.
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    final needed = 42 + 60 * scale;
    final extent = tile > needed ? tile : needed;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: orbitTitle(
            context,
            '${groups.length} ${_title.toLowerCase()}',
            _title,
          ),
        ),
        if (groups.isEmpty)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 16, 84, capsuleClearance(context)),
            sliver: SliverToBoxAdapter(
              child: GlassPanel(
                state: state,
                child: Text(
                  'No ${_title.toLowerCase()} yet — add music to '
                  'this device and rescan from Studio.',
                  style: TextStyle(color: context.sub, height: 1.4),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 16, 84, capsuleClearance(context)),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 14,
                crossAxisSpacing: 12,
                mainAxisExtent: extent,
              ),
              itemCount: groups.length,
              itemBuilder: (_, i) {
                final group = groups[i];
                final entry = group.songs;
                final first = entry.first;
                // Squircle tile, glass label bar, glass count badge.
                return A11yButton(
                  label:
                      '${group.label}, ${group.subtitle}, '
                      '${entry.length} songs',
                  radius: 38,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SongListScreen(
                        state: state,
                        title: group.label,
                        songs: entry,
                      ),
                    ),
                  ),
                  child: Stack(
                    // Expand to the (possibly reflowed) cell so the
                    // badge/label pin to its edges, not the artwork's.
                    fit: StackFit.expand,
                    alignment: Alignment.center,
                    children: [
                      Artwork(
                        song: first,
                        alternates: entry,
                        size: tile,
                        radius: 38,
                      ),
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
                              '${entry.length}',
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
                                  group.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: context.fg,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  group.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: context.fg.withValues(alpha: 0.88),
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

class SongListScreen extends StatefulWidget {
  const SongListScreen({
    super.key,
    required this.state,
    required this.title,
    required this.songs,
    this.playlist,
  });
  final AppState state;
  final String title;
  final List<Song> songs;

  /// When set, this is a user playlist: songs resolve live from
  /// it and rows can be reordered/removed from the playlist.
  final Playlist? playlist;

  @override
  State<SongListScreen> createState() => _SongListScreenState();
}

class _SongListScreenState extends State<SongListScreen> {
  AppState get state => widget.state;
  String get title => widget.title;

  List<Song> get songs {
    final playlist = widget.playlist;
    if (playlist == null) return widget.songs;
    final byId = state.byId;
    return playlist.songIds.map((id) => byId[id]).whereType<Song>().toList();
  }

  void _playlistRowMenu(BuildContext context, int index) {
    final playlist = widget.playlist!;
    final song = songs[index];
    // Index inside songIds of THIS occurrence (duplicates in a
    // playlist must move/remove the tapped copy, not the first).
    final occurrence = songs.take(index).where((s) => s.id == song.id).length;
    var seen = -1;
    var idIndex = -1;
    for (var i = 0; i < playlist.songIds.length; i++) {
      if (playlist.songIds[i] == song.id && ++seen == occurrence) {
        idIndex = i;
        break;
      }
    }
    showGlassSheet(
      context,
      state,
      SingleChildScrollView(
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
            if (idIndex > 0)
              ListTile(
                leading: Icon(Icons.arrow_upward_rounded, color: context.fg),
                title: Text('Move up', style: TextStyle(color: context.fg)),
                onTap: () {
                  playlist.songIds.removeAt(idIndex);
                  playlist.songIds.insert(idIndex - 1, song.id);
                  state.savePlaylists();
                  Navigator.pop(context);
                  setState(() {});
                },
              ),
            if (idIndex >= 0 && idIndex < playlist.songIds.length - 1)
              ListTile(
                leading: Icon(Icons.arrow_downward_rounded, color: context.fg),
                title: Text('Move down', style: TextStyle(color: context.fg)),
                onTap: () {
                  playlist.songIds.removeAt(idIndex);
                  playlist.songIds.insert(idIndex + 1, song.id);
                  state.savePlaylists();
                  Navigator.pop(context);
                  setState(() {});
                },
              ),
            ListTile(
              leading: Icon(Icons.playlist_remove_rounded, color: context.fg),
              title: Text(
                'Remove from playlist',
                style: TextStyle(color: context.fg),
              ),
              onTap: () {
                if (idIndex >= 0) playlist.songIds.removeAt(idIndex);
                state.savePlaylists();
                Navigator.pop(context);
                setState(() {});
              },
            ),
            ListTile(
              leading: Icon(Icons.more_horiz_rounded, color: context.fg),
              title: Text('Song options', style: TextStyle(color: context.fg)),
              onTap: () {
                Navigator.pop(context);
                songMenu(context, state, song);
              },
            ),
          ],
        ),
      ),
      handle: true,
      padding: const EdgeInsets.fromLTRB(8, 18, 8, 12),
    );
  }

  @override
  Widget build(BuildContext context) {
    final songs = this.songs;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: GlassBackdrop(
        living: !state.background.isSolid,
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
                              // Group header only: a playlist's
                              // second song is not this song's cover.
                              alternates: widget.playlist == null
                                  ? songs
                                  : const [],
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
                              Flexible(
                                child: Align(
                                  alignment: Alignment.center,
                                  child: GlassChip(
                                    state: state,
                                    label: 'Play all',
                                    icon: Icons.play_arrow_rounded,
                                    onTap: songs.isEmpty
                                        ? null
                                        : () =>
                                              state.player.playQueue(songs, 0),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Align(
                                  alignment: Alignment.center,
                                  child: GlassChip(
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
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                        ],
                      ),
                    ),
                    if (songs.isEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                        sliver: SliverToBoxAdapter(
                          child: GlassPanel(
                            state: state,
                            child: Text(
                              'Nothing here yet. Songs you add will '
                              'appear in this list.',
                              style: TextStyle(color: context.sub, height: 1.4),
                            ),
                          ),
                        ),
                      ),
                    SliverList.builder(
                      itemCount: songs.length,
                      itemBuilder: (_, i) => GlassSongRow(
                        state: state,
                        railInset: false,
                        song: songs[i],
                        playing: state.player.current?.id == songs[i].id,
                        onTap: () => state.player.playQueue(songs, i),
                        onMore: widget.playlist == null
                            ? () => songMenu(context, state, songs[i])
                            : () => _playlistRowMenu(context, i),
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
                    tooltip: 'Back',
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

/// Name prompt shared by rename / save-queue. Returns trimmed
/// name or null when cancelled/empty.
Future<String?> promptName(
  BuildContext context,
  AppState state, {
  required String title,
  String initial = '',
  String hint = 'Name',
  String action = 'Save',
}) async {
  final controller = TextEditingController(text: initial);
  final result = await showDialog<String>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: state.sheetColor,
      shape: ContinuousRectangleBorder(borderRadius: BorderRadius.circular(64)),
      title: Text(title, style: TextStyle(color: context.fg)),
      content: Semantics(
        label: hint,
        child: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(color: context.fg),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: context.sub),
          ),
          onSubmitted: (v) => Navigator.pop(dialogCtx, v.trim()),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogCtx, controller.text.trim()),
          child: Text(action),
        ),
      ],
    ),
  );
  controller.dispose();
  return (result == null || result.isEmpty) ? null : result;
}

void playlistMenu(BuildContext context, AppState state, Playlist playlist) {
  showGlassSheet(
    context,
    state,
    SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(Icons.layers_rounded, color: context.fg),
            title: Text(playlist.name, style: TextStyle(color: context.fg)),
            subtitle: Text(
              '${playlist.songIds.length} songs',
              style: TextStyle(color: context.sub),
            ),
          ),
          ListTile(
            leading: Icon(Icons.edit_rounded, color: context.fg),
            title: Text('Rename', style: TextStyle(color: context.fg)),
            onTap: () async {
              Navigator.pop(context);
              final name = await promptName(
                context,
                state,
                title: 'Rename playlist',
                initial: playlist.name,
              );
              if (name == null) return;
              playlist.name = name;
              state.savePlaylists();
            },
          ),
          ListTile(
            leading: Icon(Icons.copy_rounded, color: context.fg),
            title: Text('Duplicate', style: TextStyle(color: context.fg)),
            onTap: () {
              state.playlists.add(
                Playlist(
                  name: '${playlist.name} copy',
                  songIds: List.of(playlist.songIds),
                ),
              );
              state.savePlaylists();
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: Icon(Icons.ios_share_rounded, color: context.fg),
            title: Text('Export .m3u', style: TextStyle(color: context.fg)),
            onTap: () async {
              Navigator.pop(context);
              final byId = {for (final s in state.songs) s.id: s};
              final songs = playlist.songIds
                  .map((id) => byId[id])
                  .whereType<Song>()
                  .toList();
              await saveTextFile(
                '${playlist.name}.m3u',
                exportM3u(songs, name: playlist.name),
              );
            },
          ),
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: context.fg),
            title: Text('Delete playlist', style: TextStyle(color: context.fg)),
            onTap: () async {
              Navigator.pop(context);
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (dialogCtx) => AlertDialog(
                  backgroundColor: state.sheetColor,
                  shape: ContinuousRectangleBorder(
                    borderRadius: BorderRadius.circular(64),
                  ),
                  title: Text(
                    'Delete “${playlist.name}”?',
                    style: TextStyle(color: context.fg),
                  ),
                  content: Text(
                    'The songs stay in your library.',
                    style: TextStyle(color: context.sub),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogCtx, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(dialogCtx, true),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                state.playlists.remove(playlist);
                state.savePlaylists();
              }
            },
          ),
        ],
      ),
    ),
    handle: true,
    padding: const EdgeInsets.fromLTRB(8, 18, 8, 12),
  );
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
          ..sort((a, b) {
            final c = (state.player.playCounts[b.id] ?? 0).compareTo(
              state.player.playCounts[a.id] ?? 0,
            );
            return c != 0 ? c : compareLibraryText(a.title, b.title);
          });
    final recent = sortLibrarySongs(state.songs, 'Recent');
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
      VoidCallback? onMore,
      String? subtitle,
    }) {
      return Padding(
        // Right inset clears the floating rail so card buttons
        // stay tappable (rail overlays full-width content).
        padding: const EdgeInsets.fromLTRB(16, 0, 84, 12),
        child: A11yButton(
          label: '$title, ${subtitle ?? '$count songs'}',
          radius: 34,
          onTap: onTap,
          customActions: {
            'Options for $title': ?onMore,
            'Delete $title': ?onDelete,
          },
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
                    child: Icon(
                      icon,
                      color: AppState.onAccent(color),
                      size: 30,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.fg,
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          subtitle ?? '$count songs',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: context.fg.withValues(alpha: 0.80),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onMore != null)
                    IconButton(
                      icon: Icon(Icons.more_horiz_rounded, color: context.sub),
                      tooltip: 'Options',
                      onPressed: onMore,
                    ),
                  if (onDelete != null)
                    IconButton(
                      tooltip: 'Delete $title',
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
      padding: EdgeInsets.only(bottom: capsuleClearance(context)),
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
          title: 'Recently played',
          count: state.player.history
              .where((id) => byId.containsKey(id))
              .length,
          color: const Color(0xFF14B8A6),
          icon: Icons.history_rounded,
          onTap: state.player.history.isEmpty
              ? null
              : () => open(
                  'Recently played',
                  state.player.history
                      .map((id) => byId[id])
                      .whereType<Song>()
                      .toList(),
                ),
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
        for (final sp in state.smartPlaylists)
          glassCard(
            title: sp.name,
            count: sp
                .evaluate(
                  state.songs,
                  playCounts: state.player.playCounts,
                  favorites: state.player.favorites,
                )
                .length,
            subtitle: sp.describe,
            color: const Color(0xFF8B5CF6),
            icon: Icons.auto_awesome_rounded,
            onTap: () => open(
              sp.name,
              sp.evaluate(
                state.songs,
                playCounts: state.player.playCounts,
                favorites: state.player.favorites,
              ),
            ),
            onMore: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SmartPlaylistEditor(state: state, existing: sp),
              ),
            ),
            onDelete: () {
              state.smartPlaylists.remove(sp);
              state.saveSmartPlaylists();
            },
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 84, 12),
          child: _FixedRows(
            columns: 3,
            largeTextColumns: 1,
            minHeight: 76,
            children: [
              GlassChip(
                state: state,
                label: 'New smart playlist',
                icon: Icons.auto_awesome_rounded,
                expand: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SmartPlaylistEditor(state: state),
                  ),
                ),
              ),
              GlassChip(
                state: state,
                label: 'Listening stats',
                icon: Icons.bar_chart_rounded,
                expand: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ListeningStatsScreen(state: state),
                  ),
                ),
              ),
              GlassChip(
                state: state,
                label: 'Duplicates',
                icon: Icons.content_copy_rounded,
                expand: true,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => DuplicatesScreen(state: state),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 84, 12),
          child: Row(
            children: [
              Flexible(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: GlassChip(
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
                          name:
                              parseM3uName(text) ??
                              'Imported ${state.playlists.length + 1}',
                          songIds: songs.map((e) => e.id).toList(),
                        ),
                      );
                      state.savePlaylists();
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        // Saved queues: named queue snapshots with position.
        if (state.player.queueSongs.isNotEmpty ||
            state.savedQueues.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 84, 12),
            child: Row(
              children: [
                Flexible(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: GlassChip(
                      state: state,
                      label: 'Save current queue',
                      icon: Icons.bookmark_add_rounded,
                      onTap: state.player.queueSongs.isEmpty
                          ? null
                          : () async {
                              final name = await promptName(
                                context,
                                state,
                                title: 'Save queue',
                                hint: 'Queue name',
                              );
                              if (name == null) return;
                              state.saveCurrentQueue(name);
                            },
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final q in state.savedQueues)
            glassCard(
              title: q.name,
              count: q.songIds.length,
              subtitle:
                  '${q.songIds.length} songs • resumes at track '
                  '${q.index + 1}, ${fmtDuration(Duration(milliseconds: q.positionMs))}',
              color: const Color(0xFF6366F1),
              icon: Icons.bookmark_rounded,
              onTap: () async {
                final ok = await state.restoreSavedQueue(q);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? 'Queue “${q.name}” restored'
                          : 'Those songs are no longer in your library',
                    ),
                  ),
                );
                if (ok) openPlayer(context, state);
              },
              onDelete: () {
                state.savedQueues.remove(q);
                state.saveSavedQueues();
              },
            ),
        ],
        for (final p in state.playlists)
          glassCard(
            title: p.name,
            count: p.songIds.length,
            color: Theme.of(context).colorScheme.primary,
            icon: Icons.layers_rounded,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SongListScreen(
                  state: state,
                  title: p.name,
                  songs: p.songIds
                      .map((id) => byId[id])
                      .whereType<Song>()
                      .toList(),
                  playlist: p,
                ),
              ),
            ),
            onMore: () => playlistMenu(context, state, p),
          ),
        if (state.playlists.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 84, 0),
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


/// Appearance top level: Light (solid), Dark (AMOLED black),
/// Liquid Glass -> light/dark glass variants expand.
class _AppearanceChoices extends StatefulWidget {
  const _AppearanceChoices({required this.state});
  final AppState state;
  @override
  State<_AppearanceChoices> createState() => _AppearanceChoicesState();
}

class _AppearanceChoicesState extends State<_AppearanceChoices> {
  bool? _expanded;
  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final bg = state.background;
    final expanded = _expanded ?? !bg.isSolid;
    Widget variants(String title, List<BackgroundVisual> list) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Kicker(title),
        const SizedBox(height: 10),
        _FixedRows(
          columns: 3,
          largeTextColumns: 1,
          minHeight: 84,
          children: [
            for (final b in list)
              GlassChip(
                state: state,
                label: b.label,
                active: bg == b,
                expand: true,
                swatches: OrbitalBackdrop.swatchColors(b),
                onTap: () => state.selectLiquidVariant(b),
              ),
          ],
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _FixedRows(
          columns: 3,
          largeTextColumns: 1,
          children: [
            GlassChip(
              state: state,
              label: 'Light',
              active: bg == BackgroundVisual.solidLight,
              expand: true,
              onTap: () {
                setState(() => _expanded = false);
                state.selectSolidLight();
              },
            ),
            GlassChip(
              state: state,
              label: 'Dark',
              active: bg == BackgroundVisual.amoled,
              expand: true,
              onTap: () {
                setState(() => _expanded = false);
                state.selectAmoled();
              },
            ),
            GlassChip(
              state: state,
              label: 'Liquid Glass',
              active: !bg.isSolid,
              expand: true,
              onTap: () {
                setState(() => _expanded = true);
                state.selectLiquidGlass();
              },
            ),
          ],
        ),
        if (expanded) ...[
          variants(
            'Light liquid glass',
            lightBackgrounds.where((b) => !b.isSolid).toList(),
          ),
          variants(
            'Dark liquid glass',
            darkBackgrounds.where((b) => !b.isSolid).toList(),
          ),
        ],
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
      padding: EdgeInsets.only(bottom: capsuleClearance(context)),
      children: [
        orbitTitle(context, 'Orbital v1.0.12', 'Studio'),
        const SizedBox(height: 18),

        panel(
          'Appearance',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _AppearanceChoices(state: state),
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
                  state.background == BackgroundVisual.darkOrbital
                      ? 'Colours follow each song'
                      : 'Dark Orbital colours follow each song',
                  style: TextStyle(color: context.sub),
                ),
                value: state.perSongTheming,
                onChanged: state.setPerSongTheming,
              ),
              const SizedBox(height: 4),
              const Kicker('Accent'),
              const SizedBox(height: 10),
              // Fixed columns: Auto + 8 swatches on one grid
              // (3x3 at large text), not a Wrap whose rows broke
              // wherever the Auto chip's width left them.
              _FixedRows(
                columns: 4,
                largeTextColumns: 3,
                children: [
                  GlassChip(
                    state: state,
                    label: 'Auto',
                    active: state.fixedAccent == null,
                    expand: true,
                    onTap: () => state.setFixedAccent(null),
                  ),
                  for (final (name, c) in const [
                    ('Purple', Color(0xFF7C3AED)),
                    ('Blue', Color(0xFF2563EB)),
                    ('Sky blue', Color(0xFF0EA5E9)),
                    ('Teal', Color(0xFF14B8A6)),
                    ('Green', Color(0xFF22C55E)),
                    ('Amber', Color(0xFFF59E0B)),
                    ('Orange', Color(0xFFEA580C)),
                    ('Pink', Color(0xFFEC4899)),
                  ])
                    A11yButton(
                      // Named: eight identical 'Accent colour'
                      // buttons were indistinguishable by ear.
                      label: 'Accent colour: $name',
                      selected: state.fixedAccent == c ? true : null,
                      radius: 24,
                      onTap: () => state.setFixedAccent(c),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              // Unselected swatches keep a hairline
                              // edge: transparent border left pale
                              // colours (amber/teal on light glass)
                              // with no visible boundary. Outer
                              // size stays 36 either way.
                              border: Border.all(
                                color: state.fixedAccent == c
                                    ? context.fg
                                    : context.fg.withValues(alpha: 0.35),
                                width: state.fixedAccent == c ? 3 : 1.5,
                              ),
                            ),
                            child: state.fixedAccent == c
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 20,
                                    color: AppState.onAccent(c),
                                  )
                                : null,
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
                    onTap: null,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      '${(state.glassIntensity * 100).round()}% — '
                      '${state.glassIntensity < 0.15
                          ? 'clear liquid'
                          : state.glassIntensity < 0.55
                          ? 'light frost'
                          : 'frosted'}',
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
                semanticFormatterCallback: (v) =>
                    'Glass intensity ${(v * 100).round()} percent',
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
                  onChanged:
                      (state.pill.contains(s) && state.pill.length <= 2) ||
                          (!state.pill.contains(s) && state.pill.length >= 5)
                      ? null
                      : (v) {
                          final next = [...state.pill];
                          if (v) {
                            next.add(s);
                          } else {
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
                '${state.songs.length} songs • 100% offline'
                '${state.hiddenShortCount > 0 ? ' • ${state.hiddenShortCount} short hidden' : ''}',
                style: TextStyle(color: context.sub),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Hide short tracks',
                  style: TextStyle(
                    color: context.fg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  'Call recordings and voice notes under 30 seconds',
                  style: TextStyle(color: context.sub),
                ),
                value: state.hideShortTracks,
                onChanged: state.setHideShortTracks,
              ),
              Row(
                children: [
                  Expanded(
                    child: GlassChip(
                      state: state,
                      label: 'Rescan library',
                      icon: Icons.refresh_rounded,
                      expand: true,
                      onTap: state.rescan,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: GlassChip(
                      state: state,
                      label: 'Export backup',
                      icon: Icons.backup_rounded,
                      expand: true,
                      onTap: () async {
                        final ok = await saveTextFile(
                          'orbital-backup.json',
                          state.exportBackup(),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              ok ? 'Backup saved' : 'Backup not saved',
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GlassChip(
                      state: state,
                      label: 'Import backup',
                      icon: Icons.restore_rounded,
                      expand: true,
                      onTap: () async {
                        final text = await pickTextFile();
                        if (text == null || !context.mounted) return;
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (dialogContext) => AlertDialog(
                            backgroundColor: state.sheetColor,
                            shape: ContinuousRectangleBorder(
                              borderRadius: BorderRadius.circular(64),
                            ),
                            title: Text(
                              'Import backup?',
                              style: TextStyle(color: context.fg),
                            ),
                            content: Text(
                              'Settings, playlists, favorites and '
                              'lyrics from the backup replace the '
                              'current ones. Music files are not '
                              'touched.',
                              style: TextStyle(color: context.sub),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(dialogContext, false),
                                child: const Text('Cancel'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(dialogContext, true),
                                child: const Text('Import'),
                              ),
                            ],
                          ),
                        );
                        if (confirmed != true || !context.mounted) return;
                        final ok = state.importBackup(text);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              ok
                                  ? 'Backup imported'
                                  : 'That is not an Orbital backup',
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        panel(
          'Playback',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _valueRow(
                context,
                state.player.crossfadeSecs == 0
                    ? 'Crossfade (gapless queue)'
                    : 'Crossfade',
                state.player.crossfadeSecs == 0
                    ? 'Off'
                    : '${state.player.crossfadeSecs.toStringAsFixed(0)} s',
              ),
              Slider(
                value: state.player.crossfadeSecs,
                min: 0,
                max: 12,
                divisions: 12,
                semanticFormatterCallback: (v) =>
                    v == 0 ? 'Crossfade off' : 'Crossfade ${v.round()} seconds',
                onChanged: state.setCrossfade,
              ),
            ],
          ),
        ),
        panel(
          'Sound',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Equalizer',
                  style: TextStyle(
                    color: context.fg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  state.player.equalizer == null
                      ? 'Not available on this device'
                      : 'Preset: ${state.player.eqPreset}',
                  style: TextStyle(color: context.sub),
                ),
                value: state.player.eqEnabled,
                onChanged: state.player.equalizer == null
                    ? null
                    : (v) async {
                        await state.player.setEqEnabled(v);
                        state.saveSound();
                      },
              ),
              // Fixed columns (3 at large text): preset labels
              // no longer size their own chips into ragged rows.
              // Disabled when the device has no equalizer — the
              // chips go inert and dim via GlassChip's null onTap.
              _FixedRows(
                columns: 4,
                largeTextColumns: 3,
                children: [
                  for (final preset in eqPresets.keys)
                    GlassChip(
                      state: state,
                      label: preset,
                      active: state.player.eqPreset == preset,
                      expand: true,
                      onTap: state.player.equalizer == null
                          ? null
                          : () async {
                              await state.player.setEqPreset(preset);
                              state.saveSound();
                            },
                    ),
                ],
              ),
              if (state.player.equalizer != null)
                FutureBuilder(
                  future: state.player.eqParameters(),
                  builder: (context, snap) {
                    final params = snap.data;
                    if (params == null) {
                      return Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          snap.connectionState == ConnectionState.waiting
                              ? 'Loading bands…'
                              : 'Bands appear after first playback.',
                          style: TextStyle(color: context.sub),
                        ),
                      );
                    }
                    if (state.player.eqGains.length != params.bands.length) {
                      // Pure fit (no preset wipe of a custom curve);
                      // assignment is idempotent across rebuilds.
                      state.player.eqGains = fitEqGains(
                        state.player.eqGains,
                        state.player.eqPreset,
                        params.bands.length,
                      );
                    }
                    return Column(
                      children: [
                        for (var i = 0; i < params.bands.length; i++)
                          EqBandRow(
                            frequencyLabel: fmtFrequency(
                              params.bands[i].centerFrequency,
                            ),
                            gainDb: state.player.eqGains[i],
                            minDb: params.minDecibels,
                            maxDb: params.maxDecibels,
                            // EQ off: bands dim and stop taking
                            // drags that changed nothing audible.
                            // Presets above stay live (picking one
                            // turns the EQ on).
                            enabled: state.player.eqEnabled,
                            // Apply live; persist once on release
                            // (was: prefs write + full rebuild
                            // every tick).
                            onChanged: (v) => state.player.setEqBand(i, v),
                            onChangeEnd: (_) => state.saveSound(),
                          ),
                      ],
                    );
                  },
                ),
              const SizedBox(height: 8),
              _valueRow(
                context,
                'Loudness',
                '${state.player.loudnessDb.toStringAsFixed(0)} dB',
              ),
              Slider(
                value: state.player.loudnessDb,
                min: 0,
                max: 10,
                divisions: 10,
                semanticFormatterCallback: (v) =>
                    'Loudness ${v.round()} decibels',
                onChanged: (v) => state.player.setLoudness(v),
                onChangeEnd: (_) => state.saveSound(),
              ),
              const SizedBox(height: 8),
              const Kicker('ReplayGain'),
              const SizedBox(height: 10),
              // One aligned row of four (2x2 at large text).
              _FixedRows(
                columns: 4,
                largeTextColumns: 2,
                children: [
                  for (final m in ReplayGainMode.values)
                    GlassChip(
                      state: state,
                      label: m.label,
                      active: state.player.replayGainMode == m,
                      expand: true,
                      onTap: () {
                        state.player.setReplayGain(m);
                        state.saveSound();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Balances loud and quiet songs using each file\'s '
                'own ReplayGain tags. No tags, no change.',
                style: TextStyle(color: context.sub, fontSize: 13),
              ),
              const SizedBox(height: 8),
              _valueRow(
                context,
                'ReplayGain preamp',
                '${state.player.replayGainPreampDb >= 0 ? '+' : ''}'
                    '${state.player.replayGainPreampDb.toStringAsFixed(0)} dB',
              ),
              Slider(
                value: state.player.replayGainPreampDb,
                min: -6,
                max: 6,
                divisions: 12,
                semanticFormatterCallback: (v) =>
                    'ReplayGain preamp ${v >= 0 ? '+' : ''}${v.round()} decibels',
                onChanged: (v) {
                  state.player.setReplayGain(
                    state.player.replayGainMode,
                    preampDb: v,
                  );
                  state.saveSound();
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Fade on play / pause',
                  style: TextStyle(
                    color: context.fg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                value: state.player.fadeOnToggle,
                onChanged: (v) {
                  state.player.fadeOnToggle = v;
                  state.saveSound();
                },
              ),
            ],
          ),
        ),
        panel(
          'Your Orbital',
          Builder(
            builder: (context) {
              final plays = state.songs.fold<int>(
                0,
                (a, s) => a + (state.player.playCounts[s.id] ?? 0),
              );
              // Same identity as the Albums/Artists tabs: two
              // "Greatest Hits" by different artists are two
              // albums; spelling variants are one artist.
              final albums = state.songs.map((s) => s.albumKey).toSet().length;
              final artists = state.songs
                  .map((s) => s.artistKey)
                  .toSet()
                  .length;
              Song? top;
              var topCount = 0;
              for (final s in state.songs) {
                final c = state.player.playCounts[s.id] ?? 0;
                if (c > topCount) {
                  topCount = c;
                  top = s;
                }
              }
              final artistPlays = <String, (Map<String, int>, int)>{};
              for (final s in state.songs) {
                final c = state.player.playCounts[s.id] ?? 0;
                if (c > 0) {
                  final entry =
                      artistPlays[s.artistKey] ?? (<String, int>{}, 0);
                  entry.$1[s.artist] = (entry.$1[s.artist] ?? 0) + c;
                  artistPlays[s.artistKey] = (entry.$1, entry.$2 + c);
                }
              }
              final topArtistEntry = artistPlays.values.isEmpty
                  ? null
                  : (artistPlays.values.toList()
                          ..sort((a, b) => b.$2.compareTo(a.$2)))
                        .first;
              final topArtist = topArtistEntry == null
                  ? null
                  : (
                      representativeWeightedLabel(topArtistEntry.$1),
                      topArtistEntry.$2,
                    );
              return Text(
                '${state.songs.length} songs • $albums albums • $artists artists\n'
                '$plays plays${top == null ? '' : ' • Top song: ${top.title} ($topCount)'}'
                '${topArtist == null ? '' : '\nTop artist: ${topArtist.$1} (${topArtist.$2})'}',
                style: TextStyle(color: context.sub, height: 1.5),
              );
            },
          ),
        ),
        panel(
          'Tips & gestures',
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final tip in const [
                'Drag along the glass rail to scrub sections; '
                    'long-press it for Studio.',
                'Swipe a song right to favorite it. Long-press '
                    '(or \u22ef) for Play next, queue, playlist and '
                    'song details.',
                'Swipe the bottom capsule up for the full player, '
                    'sideways to skip. In the player, swipe down '
                    'to close, sideways to skip.',
                'Tap a lyric word to jump to that moment. The '
                    'pencil edits lyrics and timing; the folder '
                    'button opens an .lrc file.',
                'Back goes home first; press it twice on home '
                    'to close Orbital.',
                'Song options → Edit tags writes a tagged copy '
                    '(MP3/FLAC); your original file is never changed.',
                'CUE sheets appear as separate tracks. Add the '
                    'home-screen widget from your launcher\'s '
                    'widget picker.',
                'Studio → Library exports a full backup '
                    '(settings, playlists, favorites, lyrics) '
                    'and can hide short call recordings.',
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.blur_circular_rounded,
                        size: 16,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          tip,
                          style: TextStyle(color: context.sub, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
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
              Semantics(
                container: true,
                link: true,
                label: 'Orbital on GitHub',
                child: InkWell(
                  onTap: () => openExternalUrl(
                    'https://github.com/MehrabShawon/Orbital',
                  ),
                  borderRadius: BorderRadius.circular(12),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      heightFactor: 1,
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
                            Flexible(
                              child: Text(
                                'github.com/MehrabShawon/Orbital',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.primary,
                                  fontWeight: FontWeight.w800,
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
            ],
          ),
        ),
      ],
    );
  }
}

/// Shared pushed-screen scaffold: backdrop shapes captured for
/// glass, symmetrical 16px side padding (no rail on pushed pages).
Widget _glassPage(
  BuildContext context,
  AppState state,
  String word,
  Widget child,
) {
  return Scaffold(
    backgroundColor: Colors.transparent,
    body: GlassBackdrop(
      living: !state.background.isSolid,
      captureKey: Object.hash(state.background, state.seed, word),
      child: Stack(
        children: [
          Positioned.fill(
            child: GlassCaptureArea(
              child: OrbitalBackdrop(
                seed: state.seed,
                visual: state.background,
                word: word,
              ),
            ),
          ),
          Positioned.fill(child: SafeArea(child: child)),
        ],
      ),
    ),
  );
}

Widget _pageHeader(
  BuildContext context,
  AppState state,
  String kicker,
  String title,
) {
  return Row(
    children: [
      GlassOrb(
        state: state,
        icon: Icons.arrow_back_rounded,
        tooltip: 'Back',
        onTap: () => Navigator.of(context).pop(),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Kicker(kicker),
            Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: context.fg,
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.8,
                ),
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class SmartPlaylistEditor extends StatefulWidget {
  const SmartPlaylistEditor({super.key, required this.state, this.existing});
  final AppState state;
  final SmartPlaylist? existing;
  @override
  State<SmartPlaylistEditor> createState() => _SmartPlaylistEditorState();
}

class _SmartPlaylistEditorState extends State<SmartPlaylistEditor> {
  late final TextEditingController _name;
  late bool _matchAll;
  late SmartSort _sort;
  late List<SmartRule> _rules;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _matchAll = e?.matchAll ?? true;
    _sort = e?.sort ?? SmartSort.title;
    _rules = e == null
        ? [SmartRule(field: SmartField.artist)]
        : e.rules
              .map(
                (r) =>
                    SmartRule(field: r.field, text: r.text, number: r.number),
              )
              .toList();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  SmartPlaylist get _draft => SmartPlaylist(
    name: _name.text.trim().isEmpty ? 'Smart playlist' : _name.text.trim(),
    rules: _rules,
    matchAll: _matchAll,
    sort: _sort,
    limit: widget.existing?.limit ?? 0,
  );

  int get _count => _draft
      .evaluate(
        widget.state.songs,
        playCounts: widget.state.player.playCounts,
        favorites: widget.state.player.favorites,
      )
      .length;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return _glassPage(
      context,
      state,
      'Smart',
      ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          _pageHeader(
            context,
            state,
            'Rules update themselves',
            'Smart playlist',
          ),
          const SizedBox(height: 18),
          GlassPanel(
            state: state,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  label: 'Playlist name',
                  child: TextField(
                    controller: _name,
                    style: TextStyle(color: context.fg, fontSize: 18),
                    decoration: InputDecoration(
                      hintText: 'Playlist name',
                      hintStyle: TextStyle(color: context.sub),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: GlassChip(
                        state: state,
                        label: 'Match all rules',
                        expand: true,
                        active: _matchAll,
                        onTap: () => setState(() => _matchAll = true),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: GlassChip(
                        state: state,
                        label: 'Match any rule',
                        expand: true,
                        active: !_matchAll,
                        onTap: () => setState(() => _matchAll = false),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < _rules.length; i++) ...[
            GlassPanel(
              state: state,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Kicker('Rule ${i + 1}')),
                      Semantics(
                        container: true,
                        button: true,
                        enabled: _rules.length > 1,
                        label: 'Remove rule',
                        onTap: _rules.length == 1
                            ? null
                            : () => setState(() => _rules.removeAt(i)),
                        child: ExcludeSemantics(
                          child: IconButton(
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: context.sub,
                            ),
                            tooltip: 'Remove rule',
                            onPressed: _rules.length == 1
                                ? null
                                : () => setState(() => _rules.removeAt(i)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  for (var r = 0; r < SmartField.values.length; r += 2) ...[
                    Row(
                      children: [
                        for (var c = 0; c < 2; c++) ...[
                          if (c > 0) const SizedBox(width: 10),
                          Expanded(
                            child: r + c < SmartField.values.length
                                ? GlassChip(
                                    state: state,
                                    label: SmartField.values[r + c].label,
                                    expand: true,
                                    active:
                                        _rules[i].field ==
                                        SmartField.values[r + c],
                                    onTap: () => setState(
                                      () => _rules[i].field =
                                          SmartField.values[r + c],
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (_rules[i].field.needsText) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      label: 'Text to match',
                      child: TextFormField(
                        key: ValueKey('rule-text-$i-${_rules[i].field.name}'),
                        initialValue: _rules[i].text,
                        style: TextStyle(color: context.fg),
                        decoration: InputDecoration(
                          hintText: 'Text to match',
                          hintStyle: TextStyle(color: context.sub),
                        ),
                        onChanged: (v) => setState(() => _rules[i].text = v),
                      ),
                    ),
                  ],
                  if (_rules[i].field.needsNumber) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      label: 'Number',
                      child: TextFormField(
                        key: ValueKey('rule-num-$i-${_rules[i].field.name}'),
                        initialValue: _rules[i].number == 0
                            ? ''
                            : '${_rules[i].number}',
                        keyboardType: TextInputType.number,
                        style: TextStyle(color: context.fg),
                        decoration: InputDecoration(
                          hintText: 'Number',
                          hintStyle: TextStyle(color: context.sub),
                        ),
                        onChanged: (v) => setState(
                          () => _rules[i].number =
                              int.tryParse(v.trim())?.clamp(0, 100000) ?? 0,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          Row(
            children: [
              Expanded(
                child: GlassChip(
                  state: state,
                  label: 'Add rule',
                  icon: Icons.add_rounded,
                  expand: true,
                  onTap: _rules.length >= 20
                      ? null
                      : () => setState(
                          () =>
                              _rules.add(SmartRule(field: SmartField.favorite)),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GlassChip(
                  state: state,
                  label: '$_count songs match',
                  icon: Icons.music_note_rounded,
                  expand: true,
                  info: true,
                  onTap: null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          GlassPanel(
            state: state,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Kicker('Sort by'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final s in SmartSort.values)
                      GlassChip(
                        state: state,
                        label: s.label,
                        active: _sort == s,
                        onTap: () => setState(() => _sort = s),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: GlassChip(
                  state: state,
                  label: 'Cancel',
                  expand: true,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GlassChip(
                  state: state,
                  label: 'Save playlist',
                  icon: Icons.check_rounded,
                  expand: true,
                  active: true,
                  onTap: () {
                    final draft = _draft;
                    final e = widget.existing;
                    if (e == null) {
                      state.smartPlaylists.add(draft);
                    } else {
                      final idx = state.smartPlaylists.indexOf(e);
                      if (idx >= 0) state.smartPlaylists[idx] = draft;
                    }
                    state.saveSmartPlaylists();
                    Navigator.of(context).pop();
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class ListeningStatsScreen extends StatelessWidget {
  const ListeningStatsScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final stats = computeStats(
      state.songs,
      playCounts: state.player.playCounts,
      favorites: state.player.favorites,
    );
    String hours(Duration d) => d.inHours >= 1
        ? '${d.inHours}h ${d.inMinutes.remainder(60)}m'
        : '${d.inMinutes}m';
    Widget tile(String value, String label) => Expanded(
      child: GlassPanel(
        state: state,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        child: Column(
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TextStyle(
                  color: context.fg,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(color: context.sub, fontSize: 12),
            ),
          ],
        ),
      ),
    );
    Widget topList(String kicker, List<(String, int)> rows) => GlassPanel(
      state: state,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Kicker(kicker),
          const SizedBox(height: 10),
          if (rows.isEmpty)
            Text('Nothing played yet.', style: TextStyle(color: context.sub))
          else
            for (final (i, r) in rows.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${i + 1}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: context.sub,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        r.$1,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.fg,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text('${r.$2} plays', style: TextStyle(color: context.sub)),
                  ],
                ),
              ),
        ],
      ),
    );
    return _glassPage(
      context,
      state,
      'Stats',
      ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          _pageHeader(context, state, 'Your listening', 'Stats'),
          const SizedBox(height: 18),
          Row(
            children: [
              tile('${stats.totalPlays}', 'Total plays'),
              const SizedBox(width: 12),
              tile(hours(stats.listenedEstimate), 'Listened (est.)'),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              tile('${(stats.playedShare * 100).round()}%', 'Library explored'),
              const SizedBox(width: 12),
              tile('${stats.neverPlayed}', 'Never played'),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              tile('${stats.totalSongs}', 'Songs'),
              const SizedBox(width: 12),
              tile(hours(stats.libraryDuration), 'Library length'),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              tile('${stats.favorites}', 'Favorites'),
              const SizedBox(width: 12),
              tile('${stats.playedSongs}', 'Songs played'),
            ],
          ),
          const SizedBox(height: 14),
          topList(
            'Top songs',
            stats.topSongs.map((e) => (e.$1.title, e.$2)).toList(),
          ),
          const SizedBox(height: 14),
          topList('Top artists', stats.topArtists),
          const SizedBox(height: 14),
          topList('Top albums', stats.topAlbums),
          if (stats.topGenres.isNotEmpty) ...[
            const SizedBox(height: 14),
            topList('Top genres', stats.topGenres),
          ],
          if (stats.decades.isNotEmpty) ...[
            const SizedBox(height: 14),
            GlassPanel(
              state: state,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Kicker('Library by decade'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final d in stats.decades)
                        GlassChip(
                          state: state,
                          label: '${d.$1} • ${d.$2}',
                          info: true,
                          onTap: null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class DuplicatesScreen extends StatelessWidget {
  const DuplicatesScreen({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final groups = findDuplicates(
      state.songs,
      playCounts: state.player.playCounts,
      favorites: state.player.favorites,
    );
    final extra = groups.fold<int>(0, (a, g) => a + g.songs.length - 1);
    return _glassPage(
      context,
      state,
      'Duplicates',
      ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          _pageHeader(
            context,
            state,
            'Same song, more than once',
            'Duplicates',
          ),
          const SizedBox(height: 18),
          GlassPanel(
            state: state,
            child: Text(
              groups.isEmpty
                  ? 'No duplicates found. Your library is clean.'
                  : '${groups.length} duplicate groups • $extra extra copies. '
                        'Orbital never deletes files — compare, play, and '
                        'remove copies yourself if you want.',
              style: TextStyle(color: context.sub, height: 1.45),
            ),
          ),
          const SizedBox(height: 14),
          for (final g in groups) ...[
            GlassPanel(
              state: state,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    g.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: context.fg,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  Text(g.artist, style: TextStyle(color: context.sub)),
                  const SizedBox(height: 12),
                  for (final s in g.songs)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Artwork(song: s, size: 44, radius: 16),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s == g.keep ? 'Suggested keep' : 'Extra copy',
                                  style: TextStyle(
                                    color: s == g.keep
                                        ? Theme.of(context).colorScheme.primary
                                        : context.sub,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                                Text(
                                  '${s.album} • ${fmtDuration(s.duration)} • '
                                  '${state.player.playCounts[s.id] ?? 0} plays',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: context.fg,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  s.path.isEmpty ? s.folder : s.path,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: context.sub,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Tooltip(
                            message: 'Play this copy',
                            child: A11yButton(
                              label:
                                  'Play this copy of ${g.title}, '
                                  '${s.album}',
                              radius: 24,
                              onTap: () => state.player.playQueue(
                                g.songs,
                                g.songs.indexOf(s),
                              ),
                              child: SizedBox(
                                width: 48,
                                height: 48,
                                child: Icon(
                                  Icons.play_arrow_rounded,
                                  color: context.fg,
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
            const SizedBox(height: 14),
          ],
        ],
      ),
    );
  }
}
