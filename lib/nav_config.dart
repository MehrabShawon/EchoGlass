import 'package:material_ui/material_ui.dart';

/// Customizable bottom navigation pill (v1.0.9).
///
/// Elements are string ids: the built-ins below plus `playlist:<name>`
/// for one of the user's own playlists. The choice persists in
/// SharedPreferences via [AppController.navElements]. Guardrails:
/// 2–5 items (icons+labels stay readable and symmetrical), any element
/// — including Settings — may be removed because long-pressing the pill
/// always reopens this editor, and a deleted custom playlist element
/// disappears gracefully (see [sanitizeNavElements]).
const navBuiltinIds = <String>[
  'home',
  'songs',
  'albums',
  'artists',
  'folders',
  'playlists',
  'settings',
];

const navDefaultElements = <String>['home', 'songs', 'albums', 'settings'];
const navMinItems = 2;
const navMaxItems = 5;
const navPlaylistPrefix = 'playlist:';

bool isNavPlaylistId(String id) => id.startsWith(navPlaylistPrefix);
String navPlaylistName(String id) => id.substring(navPlaylistPrefix.length);

String navLabel(String id) => switch (id) {
  'home' => 'Home',
  'songs' => 'Music',
  'albums' => 'Albums',
  'artists' => 'Artists',
  'folders' => 'Folders',
  'playlists' => 'Playlists',
  'settings' => 'Settings',
  _ => isNavPlaylistId(id) ? navPlaylistName(id) : id,
};

IconData navIcon(String id) => switch (id) {
  'home' => Icons.home_rounded,
  'songs' => Icons.library_music_rounded,
  'albums' => Icons.album_rounded,
  'artists' => Icons.person_rounded,
  'folders' => Icons.folder_rounded,
  'playlists' => Icons.queue_music_rounded,
  'settings' => Icons.settings_rounded,
  _ => Icons.playlist_play_rounded,
};

/// Clean a stored/user nav list: drop unknown ids and deleted custom
/// playlists, dedupe, cap at [navMaxItems], and guarantee at least
/// [navMinItems] (padding with Home/Settings, else the default set).
List<String> sanitizeNavElements(
  List<String> ids, {
  required Set<String> playlistNames,
}) {
  final out = <String>[];
  for (final id in ids) {
    final valid =
        navBuiltinIds.contains(id) ||
        (isNavPlaylistId(id) && playlistNames.contains(navPlaylistName(id)));
    if (valid && !out.contains(id)) out.add(id);
    if (out.length == navMaxItems) break;
  }
  if (out.length < navMinItems) {
    for (final pad in ['home', 'settings', ...navDefaultElements]) {
      if (out.length >= navMinItems) break;
      if (!out.contains(pad)) out.add(pad);
    }
  }
  return out;
}
