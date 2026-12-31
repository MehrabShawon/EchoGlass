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
    this.cueStartMs,
    this.cueEndMs,
    this.trackNumber = 0,
    this.discNumber = 0,
    this.albumArtist = '',
    this.composer = '',
    this.sizeBytes = 0,
    this.mimeType = '',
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

  /// CUE virtual track: slice [cueStartMs, cueEndMs) of the real
  /// file at [uri]/[path]. Null for ordinary songs.
  final int? cueStartMs;
  final int? cueEndMs;
  final int trackNumber;
  final int discNumber;
  final String albumArtist;
  final String composer;
  final int sizeBytes;
  final String mimeType;
  bool get isCue => cueStartMs != null;

  late final bool hasUnknownTitle = isUnknownLabel(title);
  late final bool hasUnknownArtist = isUnknownLabel(artist);
  late final bool hasUnknownAlbum = isUnknownLabel(album);

  /// Who the album belongs to: the album artist when tagged,
  /// else the track artist. Compilation tracks keep one album
  /// identity even though every track artist differs.
  String get effectiveAlbumArtist =>
      isUnknownLabel(albumArtist) ? artist : albumArtist;

  // Normalized identity keys, computed once (fields are final).
  // Case, accents, punctuation style and spacing variants of the
  // same name ("Beyoncé" / "beyonce", "AC/DC" / "AC DC",
  // "Arctic  Monkeys") are one artist/album, not three.
  late final String titleKey = identityKey(title);
  late final String artistKey = hasUnknownArtist
      ? '\u0000unknown-artist'
      : identityKey(artist);
  late final String albumNameKey = identityKey(album);
  late final String albumArtistKey = isUnknownLabel(effectiveAlbumArtist)
      ? '\u0000unknown-artist'
      : identityKey(effectiveAlbumArtist);
  late final String folderKey = folderIdentityKey(folder);

  /// Genre labels this song belongs to: multi-value tags
  /// ("Rock; Pop", "Rock, Pop") and ID3v1 numeric codes
  /// ("(17)") resolve to real genre names. Empty = unknown.
  late final List<String> genreLabels = genreLabelsOf(genre);
  late final List<String> genreKeys = genreLabels.isEmpty
      ? const ['\u0000unknown-genre']
      : genreLabels.map(identityKey).toList();
  String get genreKey => genreKeys.first;

  /// Album identity. A known album uses its MediaStore album id
  /// when present (two different "Greatest Hits" never merge),
  /// else normalized album + album-artist. An *unknown* album
  /// never uses the album id: MediaStore hands every untagged
  /// file the same unknown-album id, which merged unrelated
  /// singles by different artists into one giant album (with the
  /// first song's artwork). Unknown albums group by artist and
  /// folder instead, so one artist's untagged singles in one
  /// folder stay together and nobody else's join them.
  late final String albumKey = _albumKey();

  String _albumKey() {
    if (hasUnknownAlbum) {
      if (hasUnknownArtist && folderKey.startsWith('\u0000')) {
        // Nothing to group by: this song is its own unknown album
        // rather than merging with every other untagged file.
        final own = id.isNotEmpty
            ? 'id:$id'
            : (path.isNotEmpty ? 'path:$path' : 'uri:$uri');
        return 'album:unknown|own:$own';
      }
      return 'album:unknown|${_pairKey(artistKey, folderKey)}';
    }
    if (albumId > 0) return 'album:id:$albumId';
    // No album id and no album artist: fall back to folder so
    // two unknown-artist "Greatest Hits" in different places do
    // not merge.
    final owner = albumArtistKey.startsWith('\u0000')
        ? folderKey
        : albumArtistKey;
    return 'album:name:${_pairKey(albumNameKey, owner)}';
  }

  String get folderLeaf {
    final norm = normalizeFolderPath(folder);
    if (norm.isEmpty) return 'Unknown folder';
    if (norm == '/') return 'Root folder';
    return norm.split('/').where((e) => e.isNotEmpty).lastOrNull ??
        'Unknown folder';
  }

  String get fileName =>
      path.split('/').where((e) => e.isNotEmpty).lastOrNull ?? path;
  Uint8List? artwork;
  bool artworkTried = false;

  /// Artwork-derived theme seed (ARGB), filled lazily.
  int? seedColor;

  Duration get duration =>
      Duration(milliseconds: durationMs < 0 ? 0 : durationMs);

  /// Cached normalized search haystack (fields are final).
  late final String searchHay = normalizeForSearch(
    '$title $artist $effectiveAlbumArtist $album $composer '
    '${genreLabels.join(' ')} $genre $folder $folderLeaf '
    '$fileName ${year > 0 ? year : ''}',
  );

  factory Song.fromMap(Map<dynamic, dynamic> m) {
    String rawStr(String key) {
      final raw = m[key];
      // MediaStore ids can arrive numeric on some OEM builds;
      // losing them breaks dedupe, artwork and favorites.
      if (raw is num && raw.isFinite) return raw.toInt().toString();
      if (raw is! String) return '';
      return truncateSafe(raw.trim(), 2000);
    }

    /// Tag text: whitespace (incl. NBSP) collapsed, and every
    /// spelling of "unknown" ("<unknown>", "Unknown", "N/A"…)
    /// becomes the one fallback, so grouping/search see a single
    /// unknown bucket instead of one per spelling.
    String tag(String key, String fallback) {
      final v = cleanTagText(rawStr(key));
      return isUnknownLabel(v) ? fallback : v;
    }

    // NaN/Infinity toInt() throws; hostile/OEM tag values must
    // never crash library scan. Clamp every numeric field.
    int num_(String key, int lo, int hi) {
      final raw = m[key];
      final v = raw is num
          ? raw.toDouble()
          : raw is String
          ? double.tryParse(raw.trim())
          : null;
      if (v == null || !v.isFinite) return lo > 0 ? lo : 0;
      return v.round().clamp(lo, hi);
    }

    // Year tags arrive as 2013, "2013", "2013-05-01" or a
    // two-digit "99"; a year past 2100 is tag junk, not a
    // release date (it also poisoned decade stats).
    int parseYear() {
      final raw = m['year'];
      var y = 0;
      if (raw is num && raw.isFinite) {
        y = raw.round();
      } else if (raw is String) {
        final match = RegExp(r'^\s*(\d{1,4})').firstMatch(raw);
        y = match == null ? 0 : int.parse(match.group(1)!);
      }
      if (y > 0 && y < 100) y += y < 30 ? 2000 : 1900;
      return (y >= 1000 && y <= 2100) ? y : 0;
    }

    // MediaStore TRACK packs disc*1000+track (e.g. 2003 =
    // disc 2 track 3); plain values are just the track. String
    // forms "3/12" and "1-03" (disc-track) also occur.
    (int, int) parseTrack() {
      final raw = m['track'];
      if (raw is String) {
        final s = raw.trim();
        final discTrack = RegExp(r'^(\d{1,2})[-.](\d{1,3})(?:\s|/|$)')
            .firstMatch(s);
        if (discTrack != null) {
          return (
            int.parse(discTrack.group(1)!),
            int.parse(discTrack.group(2)!),
          );
        }
        final lead = RegExp(r'^\d+').firstMatch(s);
        if (lead == null) return (0, 0);
        final v = int.tryParse(lead.group(0)!) ?? 0;
        return v >= 1000 && v < 100000 ? (v ~/ 1000, v % 1000) : (0, v);
      }
      final rawTrack = num_('track', 0, 999999);
      // A plain track number >= 1000 is only disc-packed when the
      // packed track part is plausible; chapter 1001 of an
      // audiobook must not become disc 1 track 1.
      if (rawTrack >= 1000 && rawTrack < 100000) {
        return (rawTrack ~/ 1000, rawTrack % 1000);
      }
      return (0, rawTrack);
    }

    final (disc, track) = parseTrack();

    // Canonical id: "0042" and 42 are the same MediaStore row.
    // Id 0 / negative is no identity at all (an OEM provider
    // dropping the _ID column used to give every song id "0",
    // and dedupe then kept exactly one song in the library).
    var id = rawStr('id');
    if (RegExp(r'^-?\d+$').hasMatch(id)) {
      final n = int.tryParse(id) ?? 0;
      id = n > 0 ? '$n' : '';
    }

    final path = rawStr('path');
    var folder = rawStr('folder');
    if (folder.isEmpty && path.contains('/')) {
      folder = path.substring(0, path.lastIndexOf('/'));
    }
    if (folder.isEmpty) {
      // Scoped storage: DATA can be blank while RELATIVE_PATH
      // still says where the file lives. It is volume-relative;
      // anchor it at the primary volume so it groups with the
      // same folder reported as an absolute path.
      final relative = rawStr('relativePath');
      if (relative.isNotEmpty) {
        folder = relative.startsWith('/')
            ? relative
            : '/storage/emulated/0/$relative';
      }
    }
    var title = tag('title', '');
    if (title.isEmpty) {
      // Untagged file: the display name beats "Unknown title"
      // for identity, search and sorting.
      final display = cleanTagText(rawStr('displayName'));
      final dot = display.lastIndexOf('.');
      title = dot > 0 ? display.substring(0, dot).trim() : display;
      if (isUnknownLabel(title)) title = '';
    }
    final genreRaw = tag('genre', '');
    return Song(
      id: id,
      uri: rawStr('uri'),
      path: path,
      title: title.isEmpty ? 'Unknown title' : title,
      artist: tag('artist', 'Unknown artist'),
      album: tag('album', 'Unknown album'),
      albumId: num_('albumId', 0, 1 << 31),
      durationMs: num_('durationMs', 0, 86400000 * 7),
      folder: normalizeFolderPath(folder),
      dateAdded: num_('dateAdded', 0, 1 << 40),
      // "(17)" and friends become the genre they mean.
      genre: genreLabelsOf(genreRaw).join('; '),
      year: parseYear(),
      trackNumber: track,
      discNumber: disc,
      albumArtist: tag('albumArtist', ''),
      composer: tag('composer', ''),
      sizeBytes: num_('sizeBytes', 0, 1 << 50),
      mimeType: rawStr('mimeType'),
    );
  }
}

/// Length-prefixed pair encoding: "a|b"+"c" and "a"+"b|c" must
/// not collide into one identity key.
String _pairKey(String a, String b) => '${a.length}:$a|${b.length}:$b';

/// Every spelling of a missing tag. MediaStore uses
/// `<unknown>`, taggers write "Unknown", "N/A", "None"…
bool isUnknownLabel(String v) {
  final key = identityKey(v);
  return const {
    '',
    'unknown',
    '<unknown>',
    'unknown artist',
    'unknown album',
    'unknown title',
    'unknown genre',
    'unknown folder',
    'unknown composer',
    'n a',
    'na',
    'none',
    'null',
    'no artist',
    'no album',
    '-',
  }.contains(key);
}

/// Tag text with whitespace runs (space, tab, NBSP, …) collapsed
/// and BOM/zero-width-space stripped. ZWJ/ZWNJ are kept: they
/// are meaningful in Bangla/Indic names.
String cleanTagText(String v) => v
    .replaceAll('\uFEFF', '')
    .replaceAll('\u200B', '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Identity form of a name: accent/case/punctuation-style
/// insensitive, whitespace collapsed. "Beyoncé", "BEYONCE" and
/// " beyonce " are the same artist.
final _identityCache = <String, String>{};

String identityKey(String v) {
  // Sort comparators ask for the same names repeatedly;
  // normalization is regex work. Bounded cache, cleared whole.
  final hit = _identityCache[v];
  if (hit != null) return hit;
  final key = normalizeForSearch(cleanTagText(v))
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (_identityCache.length > 8192) _identityCache.clear();
  return _identityCache[v] = key;
}

/// Canonical folder path: backslashes, duplicate/trailing
/// slashes and `.`/`..` segments resolved, and the well-known
/// aliases of internal storage (/sdcard, /mnt/sdcard,
/// /storage/self/primary) folded onto /storage/emulated/0, so
/// the same folder reached two ways is one folder.
String normalizeFolderPath(String v) {
  var p = v.trim().replaceAll('\\', '/');
  p = p.replaceAll(RegExp(r'/+'), '/');
  for (final alias in const [
    '/storage/self/primary',
    '/mnt/sdcard',
    '/sdcard',
  ]) {
    if (p == alias) {
      p = '/storage/emulated/0';
      break;
    }
    if (p.startsWith('$alias/')) {
      p = '/storage/emulated/0${p.substring(alias.length)}';
      break;
    }
  }
  final absolute = p.startsWith('/');
  final segments = <String>[];
  for (final seg in p.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (segments.isNotEmpty) segments.removeLast();
      continue;
    }
    segments.add(seg);
  }
  if (segments.isEmpty) return absolute ? '/' : '';
  return '${absolute ? '/' : ''}${segments.join('/')}';
}

/// Folder identity: canonical path, case-insensitive (shared
/// storage is), but punctuation stays significant — "/a-b" and
/// "/a/b" are different folders. Empty is a sentinel that can
/// never collide with a real folder named "Unknown folder".
String folderIdentityKey(String folder) {
  final norm = normalizeFolderPath(folder);
  return norm.isEmpty ? '\u0000unknown-folder' : norm.toLowerCase();
}

/// The label to show for a group whose members spell the same
/// name differently: the most common spelling, preferring a
/// mixed-case one over ALL-CAPS/lowercase on ties, never an
/// "unknown" spelling when a real one exists.
String representativeLabel(Iterable<String> values, {String fallback = ''}) {
  final counts = <String, int>{};
  for (final v in values) {
    final clean = cleanTagText(v);
    if (clean.isEmpty) continue;
    counts[clean] = (counts[clean] ?? 0) + 1;
  }
  return representativeWeightedLabel(counts, fallback: fallback);
}

/// [representativeLabel] over pre-counted spellings (play-count
/// weights must never be expanded into a list).
String representativeWeightedLabel(
  Map<String, int> counts, {
  String fallback = '',
}) {
  if (counts.isEmpty) return fallback;
  int quality(String s) {
    var q = 0;
    if (s.toLowerCase() != s && s.toUpperCase() != s) q += 2;
    if (s.codeUnits.any((c) => c > 127)) q += 1;
    if (isUnknownLabel(s)) q -= 10;
    return q;
  }

  final ranked = counts.entries.toList()
    ..sort((a, b) {
      final c = b.value.compareTo(a.value);
      if (c != 0) return c;
      final q = quality(b.key).compareTo(quality(a.key));
      return q != 0 ? q : compareLibraryText(a.key, b.key);
    });
  return ranked.first.key;
}

/// Subtitle for an album group: its album artist, or
/// "Various artists" for a compilation with no album-artist tag
/// (the first track's artist alone was misleading), or the one
/// track artist.
String albumArtistLabel(List<Song> songs) {
  final tagged = songs
      .map((s) => s.albumArtist)
      .where((a) => !isUnknownLabel(a));
  if (tagged.isNotEmpty) return representativeLabel(tagged);
  final artists = <String, List<String>>{};
  for (final s in songs) {
    if (!s.hasUnknownArtist) {
      artists.putIfAbsent(s.artistKey, () => []).add(s.artist);
    }
  }
  if (artists.isEmpty) return 'Unknown artist';
  if (artists.length > 1) return 'Various artists';
  return representativeLabel(artists.values.first);
}

/// Natural, accent-insensitive text order: "Track 2" before
/// "Track 10", "Éclair" with the E's instead of after Z, and
/// unknown labels last instead of under "U".
int compareLibraryText(String a, String b) {
  final aUnknown = isUnknownLabel(a);
  final bUnknown = isUnknownLabel(b);
  if (aUnknown != bUnknown) return aUnknown ? 1 : -1;
  final c = _compareNaturalKeys(identityKey(a), identityKey(b));
  return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
}

/// Natural order over already-normalized keys.
int _compareNaturalKeys(String a, String b) {
  var i = 0;
  var j = 0;
  bool isDigit(String s, int at) {
    final c = s.codeUnitAt(at);
    return c >= 0x30 && c <= 0x39;
  }

  while (i < a.length && j < b.length) {
    if (isDigit(a, i) && isDigit(b, j)) {
      var iEnd = i;
      while (iEnd < a.length && isDigit(a, iEnd)) {
        iEnd++;
      }
      var jEnd = j;
      while (jEnd < b.length && isDigit(b, jEnd)) {
        jEnd++;
      }
      final aNum = a.substring(i, iEnd).replaceFirst(RegExp(r'^0+'), '');
      final bNum = b.substring(j, jEnd).replaceFirst(RegExp(r'^0+'), '');
      if (aNum.length != bNum.length) {
        return aNum.length.compareTo(bNum.length);
      }
      final c = aNum.compareTo(bNum);
      if (c != 0) return c;
      i = iEnd;
      j = jEnd;
      continue;
    }
    final c = a.codeUnitAt(i).compareTo(b.codeUnitAt(j));
    if (c != 0) return c;
    i++;
    j++;
  }
  return (a.length - i).compareTo(b.length - j);
}

/// Album playback order: disc, then track, then title.
/// A missing disc number means disc 1 (disc 1 is the one
/// taggers leave untagged; disc 2 gets TPOS=2), so untagged
/// disc-1 tracks no longer play after disc 2. Untagged tracks
/// sort after tagged ones. Ties break deterministically —
/// Dart's sort is not stable, so equal keys could otherwise
/// reshuffle between rebuilds.
int compareAlbumOrder(Song a, Song b) {
  int discOf(Song s) =>
      s.discNumber > 0 ? s.discNumber : (s.trackNumber > 0 ? 1 : 999);
  final da = discOf(a);
  final db = discOf(b);
  if (da != db) return da.compareTo(db);
  final ta = a.trackNumber <= 0 ? 9999 : a.trackNumber;
  final tb = b.trackNumber <= 0 ? 9999 : b.trackNumber;
  if (ta != tb) return ta.compareTo(tb);
  final title = _compareNaturalKeys(a.titleKey, b.titleKey);
  if (title != 0) return title;
  final artist = _compareNaturalKeys(a.artistKey, b.artistKey);
  if (artist != 0) return artist;
  return a.path.compareTo(b.path);
}

/// Artist page order: album (year, then name), then album
/// order. Same-name albums (two "Greatest Hits") stay in their
/// own blocks instead of interleaving track by track.
int compareArtistOrder(Song a, Song b) {
  final ya = a.year == 0 ? 9999 : a.year;
  final yb = b.year == 0 ? 9999 : b.year;
  if (ya != yb) return ya.compareTo(yb);
  final album = _compareNaturalKeys(a.albumNameKey, b.albumNameKey);
  if (album != 0) return album;
  final identity = a.albumKey.compareTo(b.albumKey);
  if (identity != 0) return identity;
  return compareAlbumOrder(a, b);
}

/// MediaStore DATE_ADDED is seconds; tolerate milliseconds.
int normalizedAddedMs(int v) => v > 100000000000 ? v : v * 1000;

/// The Songs-tab sorts, with deterministic tiebreaks. Sorting
/// by Artist used to leave each artist's songs in whatever
/// order the unstable sort produced, and Album sort scrambled
/// track order inside an album — playing from that list played
/// the album alphabetically. Keys come from the songs
/// themselves, never a map keyed by id (duplicate/empty ids
/// used to share one sort key).
List<Song> sortLibrarySongs(List<Song> songs, String sort) {
  int byKey(String aKey, bool aUnknown, String bKey, bool bUnknown) {
    if (aUnknown != bUnknown) return aUnknown ? 1 : -1;
    return _compareNaturalKeys(aKey, bKey);
  }

  int byTitle(Song a, Song b) {
    final c = byKey(
      a.titleKey,
      a.hasUnknownTitle,
      b.titleKey,
      b.hasUnknownTitle,
    );
    if (c != 0) return c;
    final artist = byKey(
      a.artistKey,
      a.hasUnknownArtist,
      b.artistKey,
      b.hasUnknownArtist,
    );
    return artist != 0 ? artist : a.path.compareTo(b.path);
  }

  final out = [...songs];
  switch (sort) {
    case 'Artist':
      out.sort((a, b) {
        final c = byKey(
          a.artistKey,
          a.hasUnknownArtist,
          b.artistKey,
          b.hasUnknownArtist,
        );
        return c != 0 ? c : compareArtistOrder(a, b);
      });
    case 'Album':
      out.sort((a, b) {
        final c = byKey(
          a.albumNameKey,
          a.hasUnknownAlbum,
          b.albumNameKey,
          b.hasUnknownAlbum,
        );
        if (c != 0) return c;
        final owner = _compareNaturalKeys(a.albumArtistKey, b.albumArtistKey);
        if (owner != 0) return owner;
        final identity = a.albumKey.compareTo(b.albumKey);
        return identity != 0 ? identity : compareAlbumOrder(a, b);
      });
    case 'Duration':
      out.sort((a, b) {
        final c = b.durationMs.compareTo(a.durationMs);
        return c != 0 ? c : byTitle(a, b);
      });
    case 'Recent':
      out.sort((a, b) {
        final c = normalizedAddedMs(b.dateAdded)
            .compareTo(normalizedAddedMs(a.dateAdded));
        return c != 0 ? c : byTitle(a, b);
      });
    default: // Title
      out.sort(byTitle);
  }
  return out;
}

/// Collapse duplicate MediaStore rows for the same file.
/// Multi-volume scans return the same file under different ids
/// (and sometimes different path aliases); deduping by id alone
/// kept both copies. Identity is any of: valid id, canonical
/// path, uri. The most completely tagged copy wins, at the
/// first copy's position. Songs with no valid id are kept
/// unless their path/uri repeats. CUE virtual tracks share a
/// path by design and only dedupe on exact id.
List<Song> dedupeLibrarySongs(List<Song> songs) {
  int completeness(Song s) =>
      (s.hasUnknownTitle ? 0 : 4) +
      (s.hasUnknownArtist ? 0 : 4) +
      (s.hasUnknownAlbum ? 0 : 2) +
      (s.durationMs > 0 ? 2 : 0) +
      (s.albumId > 0 ? 1 : 0) +
      (s.genreLabels.isNotEmpty ? 1 : 0) +
      (s.year > 0 ? 1 : 0) +
      (s.trackNumber > 0 ? 1 : 0) +
      (s.path.isNotEmpty ? 1 : 0) +
      (s.uri.isNotEmpty ? 1 : 0);

  List<String> keysOf(Song s) {
    final keys = <String>[];
    if (s.id.isNotEmpty) keys.add('id:${s.id}');
    if (!s.isCue) {
      if (s.path.isNotEmpty) {
        keys.add('path:${normalizeFolderPath(s.path)}');
      }
      if (s.uri.isNotEmpty) keys.add('uri:${s.uri}');
    }
    return keys;
  }

  final out = <Song>[];
  final indexByKey = <String, int>{};
  for (final s in songs) {
    final keys = keysOf(s);
    int? existing;
    for (final k in keys) {
      existing = indexByKey[k];
      if (existing != null) break;
    }
    if (existing == null) {
      final index = out.length;
      out.add(s);
      for (final k in keys) {
        indexByKey[k] = index;
      }
    } else {
      if (completeness(s) > completeness(out[existing])) {
        out[existing] = s;
      }
      for (final k in keys) {
        indexByKey.putIfAbsent(k, () => existing!);
      }
    }
  }
  return out;
}

class Playlist {
  Playlist({required this.name, required this.songIds});
  String name;
  List<String> songIds;

  Map<String, dynamic> toJson() => {'name': name, 'songIds': songIds};
  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
    name: _cleanName(j['name'], 'Playlist'),
    songIds: _cleanIds(j['songIds']),
  );

  static String encodeAll(List<Playlist> ps) =>
      jsonEncode(ps.map((p) => p.toJson()).toList());
  static List<Playlist> decodeAll(String? s) {
    if (s == null || s.isEmpty) return [];
    try {
      // Per-item decode: one corrupt entry must not wipe the rest.
      final decoded = jsonDecode(s);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .take(10000)
          .map(Playlist.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// A named snapshot of the play queue: songs, where you were in
/// it, and the position inside that track. Restoring it resumes
/// exactly there (paused), unlike a playlist which starts fresh.
class SavedQueue {
  SavedQueue({
    required this.name,
    required this.songIds,
    this.index = 0,
    this.positionMs = 0,
    this.savedAtMs = 0,
  });
  String name;
  List<String> songIds;
  int index;
  int positionMs;
  int savedAtMs;

  Map<String, dynamic> toJson() => {
    'name': name,
    'songIds': songIds,
    'index': index,
    'positionMs': positionMs,
    'savedAtMs': savedAtMs,
  };
  factory SavedQueue.fromJson(Map<String, dynamic> j) {
    final ids = _cleanIds(j['songIds']);
    return SavedQueue(
      name: _cleanName(j['name'], 'Saved queue'),
      songIds: ids,
      index: ids.isEmpty ? 0 : _cleanInt(j['index'], 0, ids.length - 1),
      positionMs: _cleanInt(j['positionMs'], 0, 1 << 31),
      savedAtMs: _cleanInt(j['savedAtMs'], 0, 1 << 50),
    );
  }

  static String encodeAll(List<SavedQueue> qs) =>
      jsonEncode(qs.map((q) => q.toJson()).toList());
  static List<SavedQueue> decodeAll(String? s) {
    if (s == null || s.isEmpty) return [];
    try {
      final decoded = jsonDecode(s);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .take(10000)
          .map(SavedQueue.fromJson)
          .where((q) => q.songIds.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// Truncate to at most [max] code units without splitting a
/// surrogate pair — a lone surrogate survives Dart JSON but is
/// mangled by Android prefs / UTF-8 file writes.
String truncateSafe(String v, int max) {
  if (v.length <= max) return v;
  var end = max;
  final unit = v.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end--;
  return v.substring(0, end);
}

String _cleanName(Object? v, String fallback) {
  if (v is! String) return fallback;
  final t = v.trim();
  if (t.isEmpty) return fallback;
  return truncateSafe(t, 500);
}

/// Ids coerce like [Song.fromMap]: MediaStore ids can arrive
/// numeric in a hand-edited backup, and dropping them would
/// silently empty the playlist.
List<String> _cleanIds(Object? v) => v is List
    ? v
          .map(
            (e) => e is String
                ? e.trim()
                : (e is num && e.isFinite ? e.round().toString() : ''),
          )
          .where((e) => e.isNotEmpty)
          .take(100000)
          .toList()
    : [];

int _cleanInt(Object? v, int lo, int hi) {
  final d = v is num ? v.toDouble() : null;
  if (d == null || !d.isFinite) return lo;
  return d.round().clamp(lo, hi);
}

/// Accent folding for search/identity. Covers Latin-1 and the
/// common Latin Extended letters (macrons, carons, Turkish,
/// Vietnamese tones…); combining marks are stripped separately
/// so decomposed text ("Beyonce" + U+0301) folds too.
final _diacritics = <String, String>{
  for (final ch in 'àáâãäåāăąǎȁȃạảấầẩẫậắằẳẵặ'.split('')) ch: 'a',
  'æ': 'ae',
  for (final ch in 'çćĉċč'.split('')) ch: 'c',
  for (final ch in 'ďđð'.split('')) ch: 'd',
  for (final ch in 'èéêëēĕėęěȅȇẹẻẽếềểễệ'.split('')) ch: 'e',
  for (final ch in 'ĝğġģ'.split('')) ch: 'g',
  for (final ch in 'ĥħ'.split('')) ch: 'h',
  for (final ch in 'ìíîïĩīĭįıǐȉȋịỉ'.split('')) ch: 'i',
  'ĵ': 'j',
  'ķ': 'k',
  for (final ch in 'ĺļľŀł'.split('')) ch: 'l',
  for (final ch in 'ñńņňŋ'.split('')) ch: 'n',
  for (final ch in 'òóôõöøōŏőǒȍȏọỏốồổỗộớờởỡợơ'.split('')) ch: 'o',
  'œ': 'oe',
  for (final ch in 'ŕŗř'.split('')) ch: 'r',
  for (final ch in 'śŝşšș'.split('')) ch: 's',
  'ß': 'ss',
  for (final ch in 'ţťŧț'.split('')) ch: 't',
  'þ': 'th',
  for (final ch in 'ùúûüũūŭůűųǔȕȗụủứừửữựư'.split('')) ch: 'u',
  for (final ch in 'ýÿŷỳỵỷỹ'.split('')) ch: 'y',
  for (final ch in 'źżž'.split('')) ch: 'z',
};

/// Search/identity normalization: lowercase, accents folded,
/// apostrophes dropped ("don't" = "dont"), separators
/// (- _ / \ | . , : ;) become spaces so "ac/dc", "hip-hop" and
/// "song.mp3" tokenize the same on both sides, "&" reads as
/// "and". U+0000 is preserved: it is the never-match sentinel
/// for unknown smart-playlist fields.
String normalizeForSearch(String v) {
  final lower = v.toLowerCase();
  final buf = StringBuffer();
  for (final rune in lower.runes) {
    if (rune >= 0x300 && rune <= 0x36F) continue; // combining marks
    final ch = String.fromCharCode(rune);
    final folded = _diacritics[ch];
    if (folded != null) {
      buf.write(folded);
    } else if (ch == "'" || ch == '’' || ch == '‘' || ch == '`') {
      continue;
    } else if (ch == '&') {
      buf.write(' and ');
    } else if ('-_\\/|:;,.!?()[]{}"“”«»+*~^='.contains(ch)) {
      buf.write(' ');
    } else {
      buf.write(ch);
    }
  }
  return buf.toString();
}

/// Library search: every whitespace-separated token must match
/// somewhere (title/artist/album/genre/folder/year), accent- and
/// case-insensitive, so "arctic am" and "beyonce" both work.
/// Results rank exact/prefix title matches first, then title
/// matches, then artist/album, then the rest — a folder-name
/// hit no longer outranks the song actually named that. Order
/// within a rank is the library's own (stable).
List<Song> searchSongs(List<Song> songs, String query) {
  final tokens = normalizeForSearch(query)
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();
  if (tokens.isEmpty) return songs;
  final phrase = tokens.join(' ');
  final ranked = <(int, int, Song)>[];
  for (var i = 0; i < songs.length; i++) {
    final s = songs[i];
    if (!tokens.every(s.searchHay.contains)) continue;
    final title = s.titleKey;
    final int rank;
    if (title == phrase) {
      rank = 0;
    } else if (title.startsWith(phrase)) {
      rank = 1;
    } else if (tokens.every(title.contains)) {
      rank = 2;
    } else if (tokens.every(
      (t) =>
          s.artistKey.contains(t) ||
          s.albumArtistKey.contains(t) ||
          s.albumNameKey.contains(t),
    )) {
      rank = 3;
    } else {
      rank = 4;
    }
    ranked.add((rank, i, s));
  }
  ranked.sort((a, b) {
    final c = a.$1.compareTo(b.$1);
    return c != 0 ? c : a.$2.compareTo(b.$2);
  });
  return ranked.map((e) => e.$3).toList();
}

/// ID3v1 genre codes: taggers write "(17)" or "17" where they
/// mean Rock. Returns null for anything that is not a code.
String? id3GenreName(String v) {
  final s = v.trim();
  final match = RegExp(r'^\(?(\d{1,3})\)?$').firstMatch(s);
  if (match == null) return null;
  final code = int.parse(match.group(1)!);
  return code < _id3Genres.length ? _id3Genres[code] : null;
}

const _id3Genres = [
  'Blues',
  'Classic Rock',
  'Country',
  'Dance',
  'Disco',
  'Funk',
  'Grunge',
  'Hip-Hop',
  'Jazz',
  'Metal',
  'New Age',
  'Oldies',
  'Other',
  'Pop',
  'R&B',
  'Rap',
  'Reggae',
  'Rock',
  'Techno',
  'Industrial',
  'Alternative',
  'Ska',
  'Death Metal',
  'Pranks',
  'Soundtrack',
  'Euro-Techno',
  'Ambient',
  'Trip-Hop',
  'Vocal',
  'Jazz+Funk',
  'Fusion',
  'Trance',
  'Classical',
  'Instrumental',
  'Acid',
  'House',
  'Game',
  'Sound Clip',
  'Gospel',
  'Noise',
  'AlternRock',
  'Bass',
  'Soul',
  'Punk',
  'Space',
  'Meditative',
  'Instrumental Pop',
  'Instrumental Rock',
  'Ethnic',
  'Gothic',
  'Darkwave',
  'Techno-Industrial',
  'Electronic',
  'Pop-Folk',
  'Eurodance',
  'Dream',
  'Southern Rock',
  'Comedy',
  'Cult',
  'Gangsta',
  'Top 40',
  'Christian Rap',
  'Pop/Funk',
  'Jungle',
  'Native American',
  'Cabaret',
  'New Wave',
  'Psychadelic',
  'Rave',
  'Showtunes',
  'Trailer',
  'Lo-Fi',
  'Tribal',
  'Acid Punk',
  'Acid Jazz',
  'Polka',
  'Retro',
  'Musical',
  'Rock & Roll',
  'Hard Rock',
  'Folk',
  'Folk-Rock',
  'National Folk',
  'Swing',
  'Fast Fusion',
  'Bebob',
  'Latin',
  'Revival',
  'Celtic',
  'Bluegrass',
  'Avantgarde',
  'Gothic Rock',
  'Progressive Rock',
  'Psychedelic Rock',
  'Symphonic Rock',
  'Slow Rock',
  'Big Band',
  'Chorus',
  'Easy Listening',
  'Acoustic',
  'Humour',
  'Speech',
  'Chanson',
  'Opera',
  'Chamber Music',
  'Sonata',
  'Symphony',
  'Booty Bass',
  'Primus',
  'Porn Groove',
  'Satire',
  'Slow Jam',
  'Club',
  'Tango',
  'Samba',
  'Folklore',
  'Ballad',
  'Power Ballad',
  'Rhythmic Soul',
  'Freestyle',
  'Duet',
  'Punk Rock',
  'Drum Solo',
  'A capella',
  'Euro-House',
  'Dance Hall',
  'Goa',
  'Drum & Bass',
  'Club-House',
  'Hardcore',
  'Terror',
  'Indie',
  'BritPop',
  'Negerpunk',
  'Polsk Punk',
  'Beat',
  'Christian Gangsta Rap',
  'Heavy Metal',
  'Black Metal',
  'Crossover',
  'Contemporary Christian',
  'Christian Rock',
  'Merengue',
  'Salsa',
  'Thrash Metal',
  'Anime',
  'JPop',
  'Synthpop',
];

/// Split a raw genre tag into the genres it names. Multi-value
/// separators are `;`, `|`, `,` and spaced `/` ("Rock / Pop");
/// an unspaced slash stays part of the name ("R&B/Soul").
/// ID3v1 codes decode, "(17)Rock" keeps its refinement text,
/// unknown spellings drop out, duplicates fold by identity.
List<String> genreLabelsOf(String genre) {
  final labels = <String>[];
  final seen = <String>{};
  for (final part in genre.split(RegExp(r'[;|,]|\s+/\s+'))) {
    var label = cleanTagText(part);
    if (label.isEmpty) continue;
    final refined = RegExp(r'^\((\d{1,3})\)\s*(.+)$').firstMatch(label);
    if (refined != null) {
      label = cleanTagText(refined.group(2)!);
    } else {
      label = id3GenreName(label) ?? label;
    }
    if (isUnknownLabel(label)) continue;
    if (seen.add(identityKey(label))) labels.add(label);
    if (labels.length >= 8) break;
  }
  return labels;
}

String fmtDuration(Duration d) {
  if (d.isNegative) d = Duration.zero;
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
    final secs = s.durationMs > 0
        ? (s.durationMs / 1000).round().clamp(0, 86400 * 7)
        : 0;
    lines.add('#EXTINF:$secs,${one(s.artist)} - ${one(s.title)}');
    var loc = one(s.path.isNotEmpty ? s.path : s.uri);
    // A bare "#name.mp3" location would re-import as a comment.
    if (loc.startsWith('#')) loc = './$loc';
    if (loc.isNotEmpty) lines.add(loc);
  }
  return '${lines.join('\n')}\n';
}

/// The `#PLAYLIST:` name of an M3U, so an import keeps its real
/// name instead of "Imported N". Null when absent/blank.
String? parseM3uName(String text) {
  for (final raw in text.split(RegExp(r'\r\n|\r|\n'))) {
    final line = raw.trim().replaceFirst('\uFEFF', '').trim();
    if (line.toUpperCase().startsWith('#PLAYLIST:')) {
      final name = line.substring('#PLAYLIST:'.length).trim();
      return name.isEmpty ? null : truncateSafe(name, 500);
    }
  }
  return null;
}

/// M3U import: match entries to library by path, uri, folder
/// suffix, filename, then EXTINF label. Label-only entries
/// (EXTINF with no location line) match by label, which is how
/// a pathless song survives an export/import round-trip.
List<Song> parseM3u(String text, List<Song> library) {
  String decodeSeg(String v) {
    try {
      return Uri.decodeComponent(v);
    } catch (_) {
      return v;
    }
  }

  /// Path segments for suffix matching: backslashes and
  /// percent-encoding normalized, `.`/`..`/empty dropped,
  /// query/fragment stripped, lowercased (M3Us from Windows
  /// tools are case-insensitive about paths).
  List<String> segments(String loc) => loc
      .trim()
      .replaceAll('\\', '/')
      .split(RegExp(r'[?#]'))
      .first
      .split('/')
      .map((e) => decodeSeg(e.trim()).toLowerCase())
      .where((e) => e.isNotEmpty && e != '.' && e != '..')
      .toList();

  String normLabel(String v) =>
      v.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

  final byPath = {
    for (final s in library)
      if (s.path.isNotEmpty) s.path: s,
  };
  final byUri = {
    for (final s in library)
      if (s.uri.isNotEmpty) s.uri: s,
  };
  // Filename -> every song with that filename, so a relative
  // entry like "AlbumB/song.mp3" can pick the right duplicate
  // by folder suffix instead of whichever came first.
  final byFileName = <String, List<Song>>{};
  final pathSegs = <Song, List<String>>{};
  final byLabel = <String, Song>{};
  for (final s in library) {
    if (s.path.isNotEmpty) {
      final segs = segments(s.path);
      if (segs.isNotEmpty) {
        pathSegs[s] = segs;
        byFileName.putIfAbsent(segs.last, () => []).add(s);
      }
    }
    final label = normLabel('${s.artist} - ${s.title}');
    if (label.isNotEmpty) byLabel.putIfAbsent(label, () => s);
    if (s.title.trim().isNotEmpty) {
      byLabel.putIfAbsent(normLabel(s.title), () => s);
    }
  }

  Song? byLocation(String line) {
    final direct = byPath[line] ?? byUri[line];
    if (direct != null) return direct;
    // Percent-encoded or backslash form of a full path.
    final decoded = decodeSeg(line.replaceAll('\\', '/'));
    final alt = byPath[decoded] ?? byUri[decoded];
    if (alt != null) return alt;
    final segs = segments(line);
    if (segs.isEmpty) return null;
    final candidates = byFileName[segs.last];
    if (candidates == null || candidates.isEmpty) return null;
    if (candidates.length == 1 || segs.length == 1) {
      return candidates.first;
    }
    // Longest matching folder suffix wins; ties keep first.
    Song? best;
    var bestScore = -1;
    for (final s in candidates) {
      final mine = pathSegs[s]!;
      var score = 0;
      while (score < segs.length &&
          score < mine.length &&
          segs[segs.length - 1 - score] == mine[mine.length - 1 - score]) {
        score++;
      }
      if (score > bestScore) {
        bestScore = score;
        best = s;
      }
    }
    return best;
  }

  /// EXTINF label: text after the first comma outside quotes,
  /// so IPTV-style attributes (`tvg-id="x,y"`) don't eat it.
  String? extinfLabel(String line) {
    var inQuotes = false;
    for (var i = '#EXTINF'.length; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') inQuotes = !inQuotes;
      if (ch == ',' && !inQuotes) {
        final label = line.substring(i + 1).trim();
        return label.isEmpty ? null : label;
      }
    }
    return null;
  }

  final out = <Song>[];
  String? label;
  void flushLabelOnly() {
    if (label != null && out.length < 100000) {
      final song = byLabel[normLabel(label!)];
      if (song != null) out.add(song);
    }
    label = null;
  }

  var body = text;
  while (body.startsWith('\uFEFF')) {
    body = body.substring(1);
  }
  // CR-only files (old Mac / some Windows tools) included.
  for (final raw in body.split(RegExp(r'\r\n|\r|\n'))) {
    if (out.length >= 100000) break;
    final line = raw.trim();
    if (line.isEmpty) continue;
    if (line.toUpperCase().startsWith('#EXTINF')) {
      // Previous entry never got a location: label-only entry.
      flushLabelOnly();
      label = extinfLabel(line);
      continue;
    }
    if (line.startsWith('#')) continue;
    final song =
        byLocation(line) ?? (label == null ? null : byLabel[normLabel(label!)]);
    // Playlists may legitimately repeat a song; keep duplicates.
    if (song != null) out.add(song);
    label = null;
  }
  flushLabelOnly();
  return out;
}
