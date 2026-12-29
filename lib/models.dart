import 'dart:convert';

class Song {
  final String id;
  final String uri; // content:// uri, file path, or asset:demo
  final String path;
  final String title;
  final String artist;
  final String album;
  final String folder;
  final int durationMs;
  final int albumId;
  final int sizeBytes;
  final int dateAdded;
  final String genre;
  final int year;
  final bool isDemo;

  const Song({
    required this.id,
    required this.uri,
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.folder,
    required this.durationMs,
    this.albumId = 0,
    this.sizeBytes = 0,
    this.dateAdded = 0,
    this.genre = '',
    this.year = 0,
    this.isDemo = false,
  });

  factory Song.fromMap(Map<dynamic, dynamic> m) => Song(
    id: '${m['id']}',
    uri: '${m['uri'] ?? ''}',
    path: '${m['path'] ?? ''}',
    title: (m['title'] as String?)?.trim().isNotEmpty == true
        ? m['title'] as String
        : 'Unknown title',
    artist: (m['artist'] as String?)?.trim().isNotEmpty == true
        ? m['artist'] as String
        : 'Unknown artist',
    album: (m['album'] as String?)?.trim().isNotEmpty == true
        ? m['album'] as String
        : 'Unknown album',
    folder: '${m['folder'] ?? ''}',
    durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
    albumId: (m['albumId'] as num?)?.toInt() ?? 0,
    sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
    dateAdded: (m['dateAdded'] as num?)?.toInt() ?? 0,
    genre: '${m['genre'] ?? ''}',
    year: (m['year'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'uri': uri,
    'path': path,
    'title': title,
    'artist': artist,
    'album': album,
    'folder': folder,
    'durationMs': durationMs,
    'albumId': albumId,
    'sizeBytes': sizeBytes,
    'dateAdded': dateAdded,
    'genre': genre,
    'year': year,
    'isDemo': isDemo,
  };

  factory Song.fromJson(Map<String, dynamic> j) => Song(
    id: j['id'] as String,
    uri: j['uri'] as String? ?? '',
    path: j['path'] as String? ?? '',
    title: j['title'] as String? ?? 'Unknown title',
    artist: j['artist'] as String? ?? 'Unknown artist',
    album: j['album'] as String? ?? 'Unknown album',
    folder: j['folder'] as String? ?? '',
    durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
    albumId: (j['albumId'] as num?)?.toInt() ?? 0,
    sizeBytes: (j['sizeBytes'] as num?)?.toInt() ?? 0,
    dateAdded: (j['dateAdded'] as num?)?.toInt() ?? 0,
    genre: j['genre'] as String? ?? '',
    year: (j['year'] as num?)?.toInt() ?? 0,
    isDemo: j['isDemo'] as bool? ?? false,
  );

  Duration get duration => Duration(milliseconds: durationMs);
}

const demoSong = Song(
  id: 'demo',
  uri: 'asset:assets/demo.mp3',
  path: '',
  title: 'EchoGlass Demo — Letter Sync',
  artist: 'EchoGlass',
  album: 'Built-in Demo',
  folder: 'Demo',
  durationMs: 36000,
  isDemo: true,
);

class Playlist {
  String name;
  List<String> songIds;

  /// Short identity line shown on the playlist card/header (v1.1.7).
  /// Empty for playlists saved before descriptions existed.
  String description;

  /// Index into playlistCoverPresets; -1 = auto from the name.
  int coverIndex;
  Playlist(
    this.name,
    this.songIds, {
    this.description = '',
    this.coverIndex = -1,
  });
  Map<String, dynamic> toJson() => {
    'name': name,
    'songIds': songIds,
    'description': description,
    'coverIndex': coverIndex,
  };
  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
    j['name'] as String? ?? 'Playlist',
    (j['songIds'] as List? ?? []).map((e) => '$e').toList(),
    description: j['description'] as String? ?? '',
    coverIndex: (j['coverIndex'] as num?)?.toInt() ?? -1,
  );
}

String fmtDur(Duration d) {
  if (d.isNegative) d = Duration.zero;
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(h > 0 ? 2 : 1, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

String fmtSize(int bytes) {
  if (bytes <= 0) return '—';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

List<Song> decodeSongs(String? raw) {
  if (raw == null || raw.isEmpty) return [];
  try {
    return (jsonDecode(raw) as List)
        .map((e) => Song.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  } catch (_) {
    return [];
  }
}
