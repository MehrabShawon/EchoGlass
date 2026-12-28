import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'glass.dart';
import 'models.dart';
import 'nav_config.dart';

/// The floating glass navigation pill: one glass surface, one outline,
/// a solid MD3 selected indicator sliding Eclipse-style inside it.
/// Width shrinks/re-centres symmetrically for 2 vs 5 items.
/// Long-press opens the editor (the way back in if Settings was removed).
class GlassNavPill extends StatelessWidget {
  final List<String> elements;
  final String selectedId;
  final ValueChanged<String> onSelect;
  final VoidCallback onLongPress;

  /// Adaptive shrink (Eclipse 2 bar behaviour): compact = shorter pill,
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
  Widget build(BuildContext context) {
    final selectedIndex = elements
        .indexOf(selectedId)
        .clamp(0, elements.length - 1);
    return LayoutBuilder(
      builder: (context, box) {
        // ~88px per item, capped by the available width; the pill
        // itself resizes so 2 items is a compact centred pill, not a
        // wide bar with two lonely icons.
        final width = (elements.length * (compact ? 62.0 : 94.0) + 12).clamp(
          0.0,
          box.maxWidth,
        );
        return Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
            width: width,
            child: GestureDetector(
              onLongPress: onLongPress,
              child: Glass(
                radius: 36,
                lens: true,
                reflectionStrength: 1.55,
                padding: const EdgeInsets.all(6),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  height: compact ? 42 : 58,
                  child: LayoutBuilder(
                    builder: (context, inner) {
                      final itemW = inner.maxWidth / elements.length;
                      return Stack(
                        children: [
                          AnimatedPositioned(
                            duration: const Duration(milliseconds: 420),
                            curve: Curves.easeOutCubic,
                            left: selectedIndex * itemW,
                            top: 0,
                            bottom: 0,
                            width: itemW,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                // Eclipse 2 selected oval: deep neutral, NOT solid
                                // blue — blue indicator + tint made the pill read
                                // frosted/blue glass (v1.1.1 verdict). Liquid
                                // colour comes from behind the glass.
                                color: Colors.black.withValues(alpha: 0.52),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.28),
                                  width: 1,
                                ),
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              for (final id in elements)
                                Expanded(
                                  child: _NavItem(
                                    id: id,
                                    selected: id == selectedId,
                                    compact: compact,
                                    onTap: () => onSelect(id),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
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
  final bool compact;
  final VoidCallback onTap;
  const _NavItem({
    required this.id,
    required this.selected,
    required this.onTap,
    this.compact = false,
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
            Icon(navIcon(id), color: color, size: compact ? 21 : 23),
            if (!compact) const SizedBox(height: 2),
            if (!compact)
              Text(
                navLabel(id),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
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
