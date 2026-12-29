import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'feature_screens.dart';
import 'glass.dart';
import 'library_sort.dart';
import 'nav_config.dart';
import 'nav_pill.dart';
import 'theme.dart';
import 'widgets.dart';

Widget _scaffold(
  BuildContext context,
  AppController c,
  String title,
  Widget body,
) {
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
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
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

/// Queue with drag reorder + swipe-to-remove, plus Musicolet-style
/// multiple saved queues you can switch between.
class QueueScreen extends StatelessWidget {
  final AppController c;
  const QueueScreen(this.c, {super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        return _scaffold(
          context,
          c,
          'Queue',
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                child: Glass(
                  radius: 24,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Multiple queues',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: c.queue.isEmpty
                                ? null
                                : () async {
                                    final name = await promptText(
                                      context,
                                      'Save this queue',
                                      'Queue name',
                                    );
                                    if (name != null &&
                                        name.trim().isNotEmpty) {
                                      c.saveCurrentQueue(name.trim());
                                    }
                                  },
                            icon: const Icon(Icons.bookmark_add_rounded),
                            label: const Text('Save queue'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Keep up to 5 queues — one for the gym, one for study, one for the road — and switch anytime.',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                      if (c.savedQueues.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final q in c.savedQueues)
                              InputChip(
                                avatar: const Icon(
                                  Icons.queue_music_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  '${q['name']} • ${(q['songIds'] as List).length}',
                                ),
                                onPressed: () => c.restoreQueue(q),
                                onDeleted: () =>
                                    c.deleteSavedQueue('${q['name']}'),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (c.queue.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Glass(
                    lens: true,
                    radius: 22,
                    reflectionStrength: 1.0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.play_circle_fill_rounded,
                          color: accentOf(c),
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.current == null
                                    ? 'Nothing playing'
                                    : 'Now playing \u00b7 ${c.current!.title}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14.5,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                c.upNext.isEmpty
                                    ? 'Up next: nothing \u2014 queue ends here'
                                    : 'Up next \u00b7 ${c.upNext.length} '
                                          '${c.upNext.length == 1 ? 'song' : 'songs'} '
                                          '\u00b7 ${fmtTotal(c.upNextRemaining)} left',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (c.upNext.isNotEmpty)
                          TextButton.icon(
                            onPressed: () => c.clearUpNext(),
                            icon: const Icon(
                              Icons.playlist_remove_rounded,
                              size: 18,
                            ),
                            label: const Text('Clear'),
                          ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: c.queue.isEmpty
                    ? const Center(
                        child: Text(
                          'Queue is empty — play a song first.',
                          style: TextStyle(color: Colors.white, fontSize: 17),
                        ),
                      )
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: c.queue.length,
                        onReorderItem: (oldIndex, newIndex) {
                          c.moveInQueue(oldIndex, newIndex);
                        },
                        itemBuilder: (context, i) {
                          final song = c.queue[i];
                          return Dismissible(
                            key: ValueKey('q-$i-${song.id}'),
                            direction: DismissDirection.endToStart,
                            background: Container(
                              margin: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.redAccent.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 20),
                              child: const Icon(
                                Icons.delete_rounded,
                                color: Colors.white,
                              ),
                            ),
                            onDismissed: (_) => c.removeFromQueue(i),
                            child: Row(
                              children: [
                                // Up-next position (1, 2, 3\u2026); played
                                // rows dim so the queue reads top-down:
                                // history, now, what comes next.
                                SizedBox(
                                  width: 30,
                                  child: Text(
                                    i > c.queueIndex
                                        ? '${i - c.queueIndex}'
                                        : '',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: accentOf(c),
                                      fontWeight: FontWeight.w900,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Opacity(
                                    opacity: i < c.queueIndex ? 0.45 : 1,
                                    child: SongTile(
                                      c,
                                      song,
                                      onTap: () => c.playQueue(c.queue, i),
                                    ),
                                  ),
                                ),
                                ReorderableDragStartListener(
                                  index: i,
                                  child: const Padding(
                                    padding: EdgeInsets.only(right: 14),
                                    child: Icon(
                                      Icons.drag_handle_rounded,
                                      color: Colors.white54,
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
          ),
        );
      },
    );
  }
}

/// Equalizer with presets, band sliders, bass/treble knobs, virtualizer and
/// loudness — Android audiofx under the hood (Poweramp/AIMP/Oto inspired).
class EqualizerScreen extends StatelessWidget {
  final AppController c;
  const EqualizerScreen(this.c, {super.key});

  String _freqLabel(int hz) => hz >= 1000
      ? '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k'
      : '$hz';

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final eq = c.eq;
        final accent = accentOf(c);
        return _scaffold(
          context,
          c,
          'Equalizer',
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
            children: [
              Glass(
                radius: 26,
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Icon(Icons.equalizer_rounded, color: accent, size: 30),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Sound shaping',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            eq.available ? 'Preset: ${eq.preset}' : 'Play a song once so the equalizer can attach to the audio session.',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: eq.enabled,
                      onChanged: eq.available ? c.eqSetEnabled : null,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (eq.presets.isNotEmpty) ...[
                const Text(
                  'Presets',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in eq.presets)
                      ChoiceChip(
                        label: Text(p),
                        selected: eq.preset == p,
                        onSelected: (_) => c.eqUsePreset(p),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
              ],
              Glass(
                radius: 26,
                padding: const EdgeInsets.fromLTRB(10, 16, 10, 8),
                child: eq.freqsHz.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text(
                          'Bands appear after playback starts on Android.',
                          style: TextStyle(color: Colors.white70),
                        ),
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 0; i < eq.freqsHz.length; i++)
                            Expanded(
                              child: Column(
                                children: [
                                  Text(
                                    eq.levelsDb[i].toStringAsFixed(0),
                                    style: TextStyle(
                                      color: accent,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12,
                                    ),
                                  ),
                                  SizedBox(
                                    height: 190,
                                    child: RotatedBox(
                                      quarterTurns: 3,
                                      child: Slider(
                                        value: eq.levelsDb[i].clamp(
                                          eq.minDb,
                                          eq.maxDb,
                                        ),
                                        min: eq.minDb,
                                        max: eq.maxDb,
                                        onChanged: eq.enabled
                                            ? (v) => c.eqSetBand(i, v)
                                            : null,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${_freqLabel(eq.freqsHz[i])} Hz',
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.7,
                                      ),
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 14),
              Glass(
                radius: 26,
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    _knobRow(
                      icon: Icons.speaker_rounded,
                      label: 'Bass boost',
                      value: eq.bass,
                      min: 0,
                      max: 1000,
                      display: '${(eq.bass / 10).round()}%',
                      onChanged: eq.available ? c.eqSetBass : null,
                    ),
                    _knobRow(
                      icon: Icons.graphic_eq_rounded,
                      label: 'Treble',
                      value: eq.trebleDb,
                      min: eq.minDb,
                      max: eq.maxDb,
                      display: '${eq.trebleDb.toStringAsFixed(1)} dB',
                      onChanged: eq.available ? c.eqSetTreble : null,
                    ),
                    _knobRow(
                      icon: Icons.surround_sound_rounded,
                      label: '3D virtualizer',
                      value: eq.virtualizer,
                      min: 0,
                      max: 1000,
                      display: '${(eq.virtualizer / 10).round()}%',
                      onChanged: eq.available ? c.eqSetVirtualizer : null,
                    ),
                    _knobRow(
                      icon: Icons.volume_up_rounded,
                      label: 'Loudness',
                      value: eq.loudnessMb,
                      min: 0,
                      max: 1500,
                      display: '${(eq.loudnessMb / 15).round()}%',
                      onChanged: eq.available ? c.eqSetLoudness : null,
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

  Widget _knobRow({
    required IconData icon,
    required String label,
    required double value,
    required double min,
    required double max,
    required String display,
    required ValueChanged<double>? onChanged,
  }) {
    return Row(
      children: [
        Icon(icon, color: Colors.white),
        const SizedBox(width: 10),
        SizedBox(
          width: 104,
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(
            display,
            textAlign: TextAlign.end,
            style: const TextStyle(color: Colors.white),
          ),
        ),
      ],
    );
  }
}

/// Settings: liquid glass on/off + exact preset percentages + fine slider,
/// accent colors, playback options. Live preview card shows glass strength.
class SettingsScreen extends StatelessWidget {
  final AppController c;

  /// True when shown as a navigation-pill section: body only, no
  /// back button / duplicate chrome (the pill is the chrome).
  final bool embedded;
  const SettingsScreen(this.c, {super.key, this.embedded = false});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([c, c.glass]),
      builder: (context, _) {
        final g = c.glass;
        final accent = accentOf(c);
        final body = ListView(
          padding: EdgeInsets.fromLTRB(16, 6, 16, embedded ? 218 : 28),
          children: [
            // Live preview: colorful backdrop + glass card on top.
            ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Stack(
                children: [
                  Container(
                    height: 150,
                    decoration: BoxDecoration(color: c.scheme.surfaceContainer),
                  ),
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Glass(
                        radius: 24,
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text(
                              'Liquid glass preview',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 19,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text(
                              g.enabled
                                  ? 'Glass at ${g.percent.round()}% — blur, tint and shine scale with the percentage.'
                                  : 'Glass is off — surfaces are clean and flat.',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.92),
                              ),
                            ),
                            Text(
                              'Lens shader: $lensShaderStatus',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.75),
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
            const SizedBox(height: 16),
            Glass(
              radius: 26,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.blur_on_rounded, color: accent, size: 28),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Liquid glass',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Switch(
                        value: g.enabled,
                        onChanged: (v) => c.setGlass(enabled: v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Frosted glass on bars, cards, controls and panels. Pick a preset or fine-tune with the slider — it applies everywhere, instantly.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.74),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in GlassSettings.presets)
                        ChoiceChip(
                          label: Text('${p.round()}%'),
                          selected: g.enabled && g.percent == p,
                          onSelected: (_) =>
                              c.setGlass(enabled: true, percent: p),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text('0%', style: TextStyle(color: Colors.white70)),
                      Expanded(
                        child: Slider(
                          value: g.percent,
                          min: 0,
                          max: 100,
                          divisions: 100,
                          label: '${g.percent.round()}%',
                          onChanged: (v) =>
                              c.setGlass(enabled: true, percent: v),
                        ),
                      ),
                      const Text(
                        '100%',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                  Center(
                    child: Text(
                      g.enabled ? '${g.percent.round()}%' : 'Off',
                      style: TextStyle(
                        color: accent,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Glass(
              radius: 26,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.view_carousel_rounded,
                        color: accent,
                        size: 28,
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Navigation pill',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Currently: ${c.navElements.map(navLabel).join(' • ')}. '
                    'Add, remove or reorder items — even Settings. '
                    'Long-press the pill itself to reopen the editor.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.74),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () => showNavPillEditor(context, c),
                    icon: const Icon(Icons.tune_rounded),
                    label: const Text('Customize pill'),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Adaptive pill',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      c.adaptiveNav
                          ? 'Adaptive: pill shrinks scrolling down, expands scrolling up.'
                          : 'Expanded: pill always stays full size.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.74),
                      ),
                    ),
                    value: c.adaptiveNav,
                    onChanged: c.setAdaptiveNav,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Glass(
              radius: 26,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Home sections',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Choose what Home shows. Customisation lives here '
                    'in Settings so Home stays clean and symmetrical.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.74),
                    ),
                  ),
                  for (final (id, label) in const [
                    ('stats', 'Library stats'),
                    ('features', 'Wrapped & Daily Mix'),
                    ('recent', 'Recently added'),
                    ('keep', 'Keep listening'),
                    ('artists', 'Top artists'),
                    ('albums', 'Albums'),
                    ('quick', 'Quick picks'),
                    ('forgotten', 'Forgotten favourites'),
                    ('most', 'Most played'),
                    ('favorites', 'Favorites'),
                    ('folders', 'Folders'),
                  ])
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      value: c.homeSections.contains(id),
                      onChanged: (v) => c.setHomeSection(id, v),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Glass(
              radius: 26,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Material You theme',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'The whole app takes its colors from one seed, '
                    'Material 3 style. Choose where that seed comes from.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.74),
                    ),
                  ),
                  const SizedBox(height: 14),
                  RadioGroup<ThemeSource>(
                    groupValue: c.themeSource,
                    onChanged: (v) {
                      if (v != null) c.setThemeSource(v);
                    },
                    child: Column(
                      children: [
                        for (final source in ThemeSource.values)
                          RadioListTile<ThemeSource>(
                            contentPadding: EdgeInsets.zero,
                            value: source,
                            title: Text(
                              source.label,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              source == ThemeSource.wallpaper &&
                                      !c.wallpaperAvailable
                                  ? '${source.description} Not detected on this '
                                        'device yet — palette is used meanwhile.'
                                  : source.description,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.68),
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    c.themeSource == ThemeSource.palette
                        ? 'Palette seed'
                        : 'Palette seed (fallback)',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (var i = 0; i < paletteSeeds.length; i++)
                        GestureDetector(
                          onTap: () {
                            c.setPalette(i);
                            if (c.themeSource != ThemeSource.palette) {
                              c.setThemeSource(ThemeSource.palette);
                            }
                          },
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: schemeFromSeed(paletteSeeds[i].color)
                                      .primaryContainer,
                                  border: Border.all(
                                    color: c.paletteIndex == i
                                        ? Colors.white
                                        : Colors.white24,
                                    width: c.paletteIndex == i ? 3 : 1,
                                  ),
                                ),
                                child: c.paletteIndex == i
                                    ? Icon(
                                        Icons.check_rounded,
                                        color: schemeFromSeed(
                                          paletteSeeds[i].color,
                                        ).onPrimaryContainer,
                                      )
                                    : null,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                paletteSeeds[i].name,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.75),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Glass(
              radius: 26,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Column(
                children: [
                  SwitchListTile(
                    title: const Text(
                      'Fade in / out on play & pause',
                      style: TextStyle(color: Colors.white),
                    ),
                    subtitle: Text(
                      'Smooth volume ramp, Oto Music style',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                    value: c.fadeOnPause,
                    onChanged: (v) {
                      c.fadeOnPause = v;
                      c.savePrefs();
                      c.setGlass(); // notify
                    },
                  ),
                  ListTile(
                    leading: Icon(Icons.library_music_rounded, color: accent),
                    title: const Text(
                      'Rescan music library',
                      style: TextStyle(color: Colors.white),
                    ),
                    subtitle: Text(
                      '${c.songs.length} songs loaded',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                    onTap: () => c.loadLibrary(),
                  ),
                  SwitchListTile(
                    title: const Text(
                      'Gapless playback',
                      style: TextStyle(color: Colors.white),
                    ),
                    subtitle: Text(
                      'Seamless track transitions (built into the queue)',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                    value: c.gapless,
                    onChanged: c.setGapless,
                  ),
                  ListTile(
                    leading: Icon(Icons.swap_horiz_rounded, color: accent),
                    title: Text(
                      'Crossfade: ${c.crossfadeSecs == 0 ? 'Off' : '${c.crossfadeSecs.round()}s'}',
                      style: const TextStyle(color: Colors.white),
                    ),
                    subtitle: Slider(
                      value: c.crossfadeSecs,
                      min: 0,
                      max: 12,
                      divisions: 12,
                      label: '${c.crossfadeSecs.round()}s',
                      onChanged: c.setCrossfade,
                    ),
                  ),
                  SwitchListTile(
                    title: const Text(
                      'Volume normalization (ReplayGain trim)',
                      style: TextStyle(color: Colors.white),
                    ),
                    subtitle: Text(
                      'Preamp ${c.preampDb >= 0 ? '+' : ''}${c.preampDb.toStringAsFixed(1)} dB — per-track RG tags are not read yet',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                    value: c.replayGain,
                    onChanged: (v) => c.setReplayGain(v),
                  ),
                  if (c.replayGain)
                    ListTile(
                      leading: Icon(Icons.volume_up_rounded, color: accent),
                      title: const Text(
                        'Preamp',
                        style: TextStyle(color: Colors.white),
                      ),
                      subtitle: Slider(
                        value: c.preampDb,
                        min: -12,
                        max: 0,
                        divisions: 24,
                        label: '${c.preampDb.toStringAsFixed(1)} dB',
                        onChanged: (v) => c.setReplayGain(true, preamp: v),
                      ),
                    ),
                  ListTile(
                    leading: Icon(Icons.bar_chart_rounded, color: accent),
                    title: const Text(
                      'Listening stats / Wrapped',
                      style: TextStyle(color: Colors.white),
                    ),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => StatsScreen(c)),
                    ),
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.cleaning_services_rounded,
                      color: accent,
                    ),
                    title: const Text(
                      'Duplicates & storage',
                      style: TextStyle(color: Colors.white),
                    ),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => LibraryToolsScreen(c)),
                    ),
                  ),
                  ListTile(
                    leading: Icon(Icons.info_outline_rounded, color: accent),
                    title: const Text(
                      'EchoGlass v1.1.1',
                      style: TextStyle(color: Colors.white),
                    ),
                    subtitle: Text(
                      'Offline player • Material You • liquid glass • letter-synced lyrics',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
        if (embedded) return body;
        return _scaffold(context, c, 'Settings', body);
      },
    );
  }
}
