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

/// One synced lyric line.
class LyricLine {
  LyricLine(this.time, this.text);
  final Duration time;
  final String text;
}

/// Parse LRC (synced) or plain text lyrics.
List<LyricLine> parseLyrics(String raw) {
  final lines = <LyricLine>[];
  final re = RegExp(r'\[(\d+):(\d+(?:\.\d+)?)\]');
  for (final line in raw.split('\n')) {
    final matches = re.allMatches(line).toList();
    final text = line.replaceAll(re, '').trim();
    if (matches.isEmpty) {
      if (text.isNotEmpty) lines.add(LyricLine(Duration.zero, text));
      continue;
    }
    for (final m in matches) {
      final min = int.parse(m.group(1)!);
      final sec = double.parse(m.group(2)!);
      lines.add(
        LyricLine(Duration(milliseconds: (min * 60 + sec) * 1000 ~/ 1), text),
      );
    }
  }
  lines.sort((a, b) => a.time.compareTo(b.time));
  return lines;
}
