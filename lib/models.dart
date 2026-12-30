import 'dart:convert';
import 'dart:typed_data';

class Song {
  Song({
    required this.id,
    required this.uri,
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumId,
    required this.durationMs,
    required this.folder,
    required this.dateAdded,
    this.genre = '',
    this.year = 0,
    this.artwork,
    this.seedColor,
  });

  final String id;
  final String uri;
  final String path;
  final String title;
  final String artist;
  final String album;
  final int albumId;
  final int durationMs;
  final String folder;
  final int dateAdded;
  final String genre;
  final int year;
  Uint8List? artwork;

  /// Artwork-derived theme seed (ARGB), filled lazily.
  int? seedColor;

  Duration get duration => Duration(milliseconds: durationMs);

  factory Song.fromMap(Map<dynamic, dynamic> m) => Song(
    id: m['id'] as String,
    uri: m['uri'] as String,
    path: m['path'] as String? ?? '',
    title: m['title'] as String? ?? 'Unknown title',
    artist: m['artist'] as String? ?? 'Unknown artist',
    album: m['album'] as String? ?? 'Unknown album',
    albumId: (m['albumId'] as num?)?.toInt() ?? 0,
    durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
    folder: m['folder'] as String? ?? '',
    dateAdded: (m['dateAdded'] as num?)?.toInt() ?? 0,
    genre: m['genre'] as String? ?? '',
    year: (m['year'] as num?)?.toInt() ?? 0,
  );
}

class Playlist {
  Playlist({required this.name, required this.songIds});
  String name;
  List<String> songIds;

  Map<String, dynamic> toJson() => {'name': name, 'songIds': songIds};
  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
    name: j['name'] as String,
    songIds: (j['songIds'] as List).cast<String>(),
  );

  static String encodeAll(List<Playlist> ps) =>
      jsonEncode(ps.map((p) => p.toJson()).toList());
  static List<Playlist> decodeAll(String? s) {
    if (s == null || s.isEmpty) return [];
    try {
      return (jsonDecode(s) as List)
          .map((e) => Playlist.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

String fmtDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// M3U export (ported from EchoGlass).
String exportM3u(List<Song> songs, {String name = 'Orbital Playlist'}) {
  String one(String v) => v.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  final lines = <String>['#EXTM3U'];
  if (one(name).isNotEmpty) lines.add('#PLAYLIST:${one(name)}');
  for (final s in songs) {
    final secs = s.durationMs > 0 ? (s.durationMs / 1000).round() : 0;
    lines.add('#EXTINF:$secs,${one(s.artist)} - ${one(s.title)}');
    final loc = one(s.path.isNotEmpty ? s.path : s.uri);
    if (loc.isNotEmpty) lines.add(loc);
  }
  return '${lines.join('\n')}\n';
}

/// M3U import: match entries to library by path, uri, filename, label.
List<Song> parseM3u(String text, List<Song> library) {
  String fileName(String loc) {
    var v = loc.trim().split(RegExp(r'[?#]')).first;
    final i = v.lastIndexOf('/');
    if (i >= 0) v = v.substring(i + 1);
    try { v = Uri.decodeComponent(v); } catch (_) {}
    return v.toLowerCase();
  }
  final byPath = {for (final s in library) if (s.path.isNotEmpty) s.path: s};
  final byUri = {for (final s in library) s.uri: s};
  final byName = <String, Song>{};
  final byLabel = <String, Song>{};
  for (final s in library) {
    if (s.path.isNotEmpty) byName.putIfAbsent(fileName(s.path), () => s);
    byLabel.putIfAbsent('${s.artist} - ${s.title}'.toLowerCase(), () => s);
    byLabel.putIfAbsent(s.title.toLowerCase(), () => s);
  }
  final out = <Song>[];
  String? label;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF')) {
      final c = line.indexOf(',');
      label = c >= 0 ? line.substring(c + 1).trim() : null;
      continue;
    }
    if (line.startsWith('#')) continue;
    final song = byPath[line] ??
        byUri[line] ??
        byName[fileName(line)] ??
        (label == null ? null : byLabel[label.toLowerCase()]);
    if (song != null && !out.contains(song)) out.add(song);
    label = null;
  }
  return out;
}
