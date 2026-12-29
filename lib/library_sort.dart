import 'models.dart';

/// Songs-tab sorting (v1.1.4, Auxio-inspired rational library).
///
/// Auxio's library earns its reputation by ordering predictably:
/// every sort is a full multi-key ordering (artist → album → title,
/// album → artist → title, …) with an explicit direction, so equal
/// primary keys never shuffle arbitrarily and the queue built from a
/// list reads exactly like the list on screen. Pure functions so the
/// ordering is unit-tested, not eyeballed.
enum SortMode { title, artist, album, duration, dateAdded, plays }

extension SortModeName on SortMode {
  String get prefName => name;
  String get label => switch (this) {
    SortMode.title => 'Title',
    SortMode.artist => 'Artist',
    SortMode.album => 'Album',
    SortMode.duration => 'Duration',
    SortMode.dateAdded => 'Recently added',
    SortMode.plays => 'Most played',
  };

  /// Letter fast-scroll only makes sense for alphabetical sorts.
  bool get isAlphabetical =>
      this == SortMode.title ||
      this == SortMode.artist ||
      this == SortMode.album;

  String keyOf(Song s) => switch (this) {
    SortMode.title => s.title,
    SortMode.artist => s.artist,
    SortMode.album => s.album,
    _ => s.title,
  };
}

SortMode sortModeFromName(String? name) => SortMode.values.firstWhere(
  (m) => m.name == name,
  orElse: () => SortMode.title,
);

int _cmp(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

/// Full multi-key ordering for [mode]; [descending] reverses the whole
/// ordering (Auxio offers descending for every sort). Recently-added
/// and most-played are naturally newest/most first, so their default
/// (descending=false) already reads that way and the toggle flips to
/// oldest/least first.
List<Song> sortSongs(
  List<Song> list,
  SortMode mode, {
  bool descending = false,
  Map<String, int> playCounts = const {},
}) {
  final out = List.of(list);
  int byTitle(Song a, Song b) => _cmp(a.title, b.title);
  int byArtist(Song a, Song b) => _cmp(a.artist, b.artist);
  int byAlbum(Song a, Song b) => _cmp(a.album, b.album);
  int chain(Song a, Song b, List<int Function(Song, Song)> keys) {
    for (final k in keys) {
      final r = k(a, b);
      if (r != 0) return r;
    }
    return a.id.compareTo(b.id);
  }

  out.sort((a, b) {
    final r = switch (mode) {
      SortMode.title => chain(a, b, [byTitle, byArtist, byAlbum]),
      SortMode.artist => chain(a, b, [byArtist, byAlbum, byTitle]),
      SortMode.album => chain(a, b, [byAlbum, byArtist, byTitle]),
      SortMode.duration => chain(a, b, [
        (x, y) => x.durationMs.compareTo(y.durationMs),
        byTitle,
      ]),
      SortMode.dateAdded => chain(a, b, [
        (x, y) => y.dateAdded.compareTo(x.dateAdded),
        byTitle,
      ]),
      SortMode.plays => chain(a, b, [
        (x, y) => (playCounts[y.id] ?? 0).compareTo(playCounts[x.id] ?? 0),
        byTitle,
      ]),
    };
    return descending ? -r : r;
  });
  return out;
}

/// First index of each initial letter in an alphabetically sorted
/// [list], for the fast-scroll rail. Non-letters bucket under '#',
/// which sorts first ascending and last descending — the map keeps
/// list order either way.
Map<String, int> letterIndexFor(List<Song> list, SortMode mode) {
  final index = <String, int>{};
  for (var i = 0; i < list.length; i++) {
    final key = mode.keyOf(list[i]).trim();
    final first = key.isEmpty ? '#' : key[0].toUpperCase();
    final letter = RegExp(r'[A-Z]').hasMatch(first) ? first : '#';
    index.putIfAbsent(letter, () => i);
  }
  return index;
}

/// At-a-glance library totals for the Songs summary strip.
({int songs, int albums, int artists, Duration total}) libraryStats(
  List<Song> songs,
) {
  final albums = <String>{};
  final artists = <String>{};
  var ms = 0;
  for (final s in songs) {
    albums.add(s.album.toLowerCase());
    artists.add(s.artist.toLowerCase());
    ms += s.durationMs;
  }
  return (
    songs: songs.length,
    albums: albums.length,
    artists: artists.length,
    total: Duration(milliseconds: ms),
  );
}

/// "3h 12m" / "48m" / "36s" for library and queue totals.
String fmtTotal(Duration d) {
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes.remainder(60)}m';
  if (d.inMinutes > 0) return '${d.inMinutes}m';
  return '${d.inSeconds}s';
}
