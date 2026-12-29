import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'glass.dart';
import 'models.dart';
import 'nav_config.dart';

/// The floating glass navigation pill: one glass surface, one outline,
/// a frosted liquid-glass selected oval sliding inside it (never
/// solid black — the glass feature must cover the whole pill).
/// Width shrinks/re-centres symmetrically for 2 vs 5 items.
/// Long-press opens the editor (the way back in if Settings was removed).
class GlassNavPill extends StatefulWidget {
  final List<String> elements;
  final String selectedId;
  final ValueChanged<String> onSelect;
  final VoidCallback onLongPress;

  /// Adaptive shrink (Eclipse 2 bar behaviour): compact = smaller pill,
  /// icons only, while scrolling down; expands scrolling up.
  final bool compact;
  const GlassNavPill({
    super.key,
    required this.elements,
    required this.selectedId,
    required this.onSelect,
    required this.onLongPress,
    this.compact = false,
  });

  @override
  State<GlassNavPill> createState() => _GlassNavPillState();
}

/// Morph is a TRANSFORM, not layout (v1.1.3): the old nested
/// AnimatedContainers resized width+height every frame, labels popped
/// in/out, and the BackdropFilter shader surface resized with it —
/// choppy and sluggish on device. Eclipse 2 morphs with spring
/// physics on a single canvas (compact spring stiffness 220,
/// damping 28). Here the pill layout is FIXED at expanded size and a
/// spring simulation drives Transform.scale only: no reflow, no
/// shader resize, labels crossfade with the spring value.
class _GlassNavPillState extends State<GlassNavPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring = AnimationController.unbounded(
    vsync: this,
    value: widget.compact ? 1 : 0,
  );

  @override
  void didUpdateWidget(GlassNavPill old) {
    super.didUpdateWidget(old);
    if (old.compact != widget.compact) {
      _spring.animateWith(
        SpringSimulation(
          const SpringDescription(mass: 1, stiffness: 220, damping: 28),
          _spring.value,
          widget.compact ? 1 : 0,
          _spring.velocity,
        ),
      );
    }
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elements = widget.elements;
    final selectedIndex = elements
        .indexOf(widget.selectedId)
        .clamp(0, elements.length - 1);
    return LayoutBuilder(
      builder: (context, box) {
        final expandedW = (elements.length * 94.0 + 12).clamp(
          0.0,
          box.maxWidth,
        );
        final compactW = (elements.length * 70.0 + 12).clamp(0.0, box.maxWidth);
        final itemW = (expandedW - 12) / elements.length;
        // SCREEN-CENTRED at every point of the shrink/expand spring
        // (v1.1.5, Maximoff: compact pill was off-centre/asymmetrical):
        // full available width + Align centre + scale about the exact
        // centre. The now-playing circle bottom-right plays no part in
        // this layout, so centring is purely screen-relative for any
        // item count 2-5.
        return SizedBox(
          width: box.hasBoundedWidth ? box.maxWidth : expandedW,
          child: Align(
            alignment: Alignment.center,
            child: AnimatedBuilder(
              animation: _spring,
              builder: (context, child) {
                final v = _spring.value.clamp(0.0, 1.15);
                final sx = 1 - (1 - compactW / expandedW) * v;
                final sy = 1 - (1 - 54 / 70) * v;
                return Transform.scale(
                  scaleX: sx,
                  scaleY: sy,
                  alignment: Alignment.center,
                  child: child,
                );
              },
              child: SizedBox(
                key: const ValueKey('nav-pill-surface'),
                width: expandedW,
                child: GestureDetector(
                  onLongPress: widget.onLongPress,
                  // Selected oval position animates as a value fed to
                  // the glass shader (frosted liquid oval), so the
                  // slide is one smooth uniform update — no moving
                  // solid block, no extra backdrop filter.
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: selectedIndex.toDouble()),
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutBack,
                    builder: (context, pos, row) => Glass(
                      radius: 36,
                      lens: true,
                      reflectionStrength: 1.55,
                      padding: const EdgeInsets.all(6),
                      selectedOvalCenter: Offset(6 + (pos + 0.5) * itemW, 35),
                      selectedOvalSize: Size(itemW, 58),
                      child: SizedBox(
                        height: 58,
                        child: Stack(
                          children: [
                            // Fallback body for renderers without the
                            // shader: translucent frost tint only —
                            // background stays visible through it.
                            Positioned(
                              left: pos * itemW,
                              top: 0,
                              bottom: 0,
                              width: itemW,
                              child: DecoratedBox(
                                key: const ValueKey('selected-oval'),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: Colors.black.withValues(alpha: 0.16),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.22),
                                    width: 1,
                                  ),
                                ),
                              ),
                            ),
                            row!,
                          ],
                        ),
                      ),
                    ),
                    child: Row(
                      children: [
                        for (final id in elements)
                          Expanded(
                            child: _NavItem(
                              id: id,
                              selected: id == widget.selectedId,
                              labelFade: _spring,
                              onTap: () => widget.onSelect(id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NavItem extends StatelessWidget {
  final String id;
  final bool selected;
  final Animation<double> labelFade;
  final VoidCallback onTap;
  const _NavItem({
    required this.id,
    required this.selected,
    required this.onTap,
    required this.labelFade,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? Colors.white
        : Colors.white.withValues(alpha: 0.72);
    return Semantics(
      button: true,
      selected: selected,
      label: navLabel(id),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              navIcon(id),
              color: color,
              size: 23,
              shadows: selected
                  ? const [Shadow(color: Color(0x66000000), blurRadius: 6)]
                  : null,
            ),
            const SizedBox(height: 2),
            AnimatedBuilder(
              animation: labelFade,
              builder: (context, child) {
                final v = labelFade.value.clamp(0.0, 1.0);
                if (v > 0.98) return const SizedBox(height: 14);
                return Opacity(opacity: 1 - v, child: child);
              },
              child: Text(
                navLabel(id),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  shadows: selected
                      ? const [Shadow(color: Color(0x66000000), blurRadius: 6)]
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Editor sheet: drag to reorder, remove, add built-ins or one of the
/// user's playlists. Reachable from Settings and by long-pressing the
/// pill itself, so removing Settings never locks the user out.
void showNavPillEditor(BuildContext context, AppController c) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) => Padding(
      padding: const EdgeInsets.all(12),
      child: Glass(
        radius: 28,
        lens: true,
        reflectionStrength: 0.9,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
        child: AnimatedBuilder(
          animation: c,
          builder: (context, _) => _NavEditorBody(c: c),
        ),
      ),
    ),
  );
}

class _NavEditorBody extends StatelessWidget {
  final AppController c;
  const _NavEditorBody({required this.c});

  void _message(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _add(BuildContext context, String id) {
    if (c.navElements.length >= navMaxItems) {
      _message(
        context,
        'The pill holds at most $navMaxItems items so labels stay '
        'readable. Remove one first.',
      );
      return;
    }
    c.setNavElements([...c.navElements, id]);
  }

  void _remove(BuildContext context, String id) {
    if (c.navElements.length <= navMinItems) {
      _message(context, 'Keep at least $navMinItems items in the pill.');
      return;
    }
    c.setNavElements(c.navElements.where((e) => e != id).toList());
  }

  @override
  Widget build(BuildContext context) {
    final accent = c.scheme.primary;
    final available = <String>[
      for (final id in navBuiltinIds)
        if (!c.navElements.contains(id)) id,
      for (final Playlist p in c.playlists)
        if (!c.navElements.contains('$navPlaylistPrefix${p.name}'))
          '$navPlaylistPrefix${p.name}',
    ];
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.82,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Navigation pill',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Choose $navMinItems–$navMaxItems items. Drag to reorder. '
              'Tip: long-press the pill itself to reopen this editor — '
              'so you can remove Settings too and still get back in.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
            ),
            const SizedBox(height: 12),
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemCount: c.navElements.length,
              onReorderItem: (oldIndex, newIndex) {
                final list = List.of(c.navElements);
                list.insert(newIndex, list.removeAt(oldIndex));
                c.setNavElements(list);
              },
              itemBuilder: (context, i) {
                final id = c.navElements[i];
                return ListTile(
                  key: ValueKey(id),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(navIcon(id), color: accent),
                  title: Text(
                    navLabel(id),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: isNavPlaylistId(id)
                      ? const Text(
                          'Your playlist',
                          style: TextStyle(color: Colors.white60),
                        )
                      : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.remove_circle_outline_rounded,
                          color: Colors.white70,
                        ),
                        tooltip: 'Remove ${navLabel(id)}',
                        onPressed: () => _remove(context, id),
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(
                            Icons.drag_handle_rounded,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const Divider(color: Colors.white24),
            const Text(
              'Add to pill',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            if (available.isEmpty)
              Text(
                'Everything is already in the pill.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final id in available)
                    ActionChip(
                      avatar: Icon(navIcon(id), size: 18, color: accent),
                      label: Text(navLabel(id)),
                      onPressed: () => _add(context, id),
                    ),
                ],
              ),
            if (c.playlists.isEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'Create a playlist and it can live in the pill too.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.65)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
