/// Pure-Dart feature logic for EchoGlass: play history, smart playlists,
/// listening stats, daily mix, duplicates, M3U, ReplayGain and LRC shifting.
///
/// No Flutter imports — everything here is testable in isolation.
/// [Song.genre] / [Song.year] are expected on the model (defaults '' / 0).
library;

import 'dart:convert';
import 'dart:math';

import 'models.dart';

// ---------------------------------------------------------------------------
// Play history
// ---------------------------------------------------------------------------

/// One recorded play of a song.
class PlayEvent {
  final String songId;

  /// When the play happened, epoch milliseconds.
  final int atMs;

  /// How long the user actually listened, in milliseconds.
  /// Mutable: the controller accumulates listened time into the
  /// latest event in place while a song plays.
  int listenedMs;

  PlayEvent({required this.songId, required this.atMs, this.listenedMs = 0});

  Map<String, dynamic> toJson() => {
    'songId': songId,
    'atMs': atMs,
    'listenedMs': listenedMs,
  };

  factory PlayEvent.fromJson(Map<String, dynamic> j) => PlayEvent(
    songId: j['songId']?.toString() ?? '',
    atMs: _asInt(j['atMs']),
    listenedMs: _asInt(j['listenedMs']),
  );

  @override
  bool operator ==(Object other) =>
      other is PlayEvent &&
      other.songId == songId &&
      other.atMs == atMs &&
      other.listenedMs == listenedMs;

  @override
  int get hashCode => Object.hash(songId, atMs, listenedMs);

  @override
  String toString() =>
      'PlayEvent(songId: $songId, atMs: $atMs, listenedMs: $listenedMs)';
}

int _asInt(Object? v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

/// Encode a play history as a JSON string (e.g. for SharedPreferences).
String encodePlayEvents(List<PlayEvent> events) =>
    jsonEncode(events.map((e) => e.toJson()).toList());

/// Decode a history written by [encodePlayEvents].
/// Null, empty or malformed input yields an empty list.
List<PlayEvent> decodePlayEvents(String? raw) {
  if (raw == null || raw.trim().isEmpty) return [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded
        .whereType<Map>()
        .map((e) => PlayEvent.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  } catch (_) {
    return [];
  }
}

// ---------------------------------------------------------------------------
// Smart playlists
// ---------------------------------------------------------------------------

int _byTitleThenId(Song a, Song b) {
  final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
  return t != 0 ? t : a.id.compareTo(b.id);
}

/// Songs sorted by [Song.dateAdded], newest first.
List<Song> recentlyAdded(List<Song> songs, {int limit = 50}) {
  if (limit <= 0) return [];
  final out = [...songs]
    ..sort((a, b) {
      final d = b.dateAdded.compareTo(a.dateAdded);
      return d != 0 ? d : _byTitleThenId(a, b);
    });
  return out.take(limit).toList();
}

/// Songs with at least one play, most played first.
/// [playCounts] maps song id -> play count.
List<Song> mostPlayedSongs(
  List<Song> songs,
  Map<String, int> playCounts, {
  int limit = 50,
}) {
  if (limit <= 0) return [];
  final out = songs.where((s) => (playCounts[s.id] ?? 0) > 0).toList()
    ..sort((a, b) {
      final c = (playCounts[b.id] ?? 0).compareTo(playCounts[a.id] ?? 0);
      return c != 0 ? c : _byTitleThenId(a, b);
    });
  return out.take(limit).toList();
}

/// Songs with no recorded plays, in library order.
List<Song> neverPlayed(List<Song> songs, Map<String, int> playCounts) =>
    songs.where((s) => (playCounts[s.id] ?? 0) <= 0).toList();

/// Songs played most often in the last [days] days, based on [history].
/// The window is inclusive: events exactly [days] before [now] count,
/// future events do not.
List<Song> onRepeat(
  List<Song> songs,
  List<PlayEvent> history, {
  DateTime? now,
  int days = 30,
  int limit = 50,
}) {
  if (limit <= 0 || days < 0) return [];
  final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final cutoffMs = nowMs - days * Duration.millisecondsPerDay;
  final counts = <String, int>{};
  for (final e in history) {
    if (e.atMs >= cutoffMs && e.atMs <= nowMs) {
      counts[e.songId] = (counts[e.songId] ?? 0) + 1;
    }
  }
  final out = songs.where((s) => (counts[s.id] ?? 0) > 0).toList()
    ..sort((a, b) {
      final c = (counts[b.id] ?? 0).compareTo(counts[a.id] ?? 0);
      return c != 0 ? c : _byTitleThenId(a, b);
    });
  return out.take(limit).toList();
}

/// Group songs by decade of release, e.g. `'1990s'`.
/// Songs with unknown year (`year <= 0`) are omitted.
/// Keys are newest decade first; songs keep library order within a decade.
Map<String, List<Song>> byDecade(List<Song> songs) {
  final grouped = <int, List<Song>>{};
  for (final s in songs) {
    if (s.year <= 0) continue;
    final decade = (s.year ~/ 10) * 10;
    grouped.putIfAbsent(decade, () => []).add(s);
  }
  final decades = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
  return {for (final d in decades) '${d}s': grouped[d]!};
}

/// Group songs by genre. Empty genres are omitted; grouping is
/// case-insensitive and keeps the first-seen label (trimmed).
/// Keys are alphabetical; songs keep library order within a genre.
Map<String, List<Song>> byGenre(List<Song> songs) {
  final labels = <String, String>{}; // lowercase genre -> first-seen label
  final grouped = <String, List<Song>>{};
  for (final s in songs) {
    final genre = s.genre.trim();
    if (genre.isEmpty) continue;
    final key = genre.toLowerCase();
    labels.putIfAbsent(key, () => genre);
    grouped.putIfAbsent(key, () => []).add(s);
  }
  final keys = grouped.keys.toList()..sort();
  return {for (final k in keys) labels[k]!: grouped[k]!};
}

// ---------------------------------------------------------------------------
// Listening stats
// ---------------------------------------------------------------------------

class ListeningStats {
  final int totalPlays;
  final int totalListenedMs;

  /// (song, plays), most played first.
  final List<(Song, int)> topSongs;

  /// (artist, plays), most played first.
  final List<(String, int)> topArtists;

  /// Consecutive days with at least one play, ending today or yesterday.
  final int currentStreakDays;

  /// Longest run of consecutive days with at least one play.
  final int longestStreakDays;

  /// Plays in the last 30 days (from history; 0 if there is no history).
  final int playsLast30Days;

  const ListeningStats({
    required this.totalPlays,
    required this.totalListenedMs,
    required this.topSongs,
    required this.topArtists,
    required this.currentStreakDays,
    required this.longestStreakDays,
    required this.playsLast30Days,
  });
}

/// Compute stats from [history], falling back to [playCounts] for totals
/// and top lists when there is no history yet.
ListeningStats computeStats(
  List<Song> songs,
  List<PlayEvent> history,
  Map<String, int> playCounts, {
  DateTime? now,
  int topLimit = 10,
}) {
  final nowDt = now ?? DateTime.now();
  final nowMs = nowDt.millisecondsSinceEpoch;
  final byId = {for (final s in songs) s.id: s};

  // Per-song play counts: history wins when present.
  final counts = <String, int>{};
  if (history.isNotEmpty) {
    for (final e in history) {
      counts[e.songId] = (counts[e.songId] ?? 0) + 1;
    }
  } else {
    playCounts.forEach((id, c) {
      if (c > 0) counts[id] = c;
    });
  }

  final totalPlays = history.isNotEmpty
      ? history.length
      : counts.values.fold<int>(0, (a, c) => a + c);
  final totalListenedMs = history.fold<int>(
    0,
    (a, e) => a + (e.listenedMs > 0 ? e.listenedMs : 0),
  );

  final limit = topLimit < 0 ? 0 : topLimit;
  final topSongs =
      counts.entries
          .where((e) => byId.containsKey(e.key))
          .map((e) => (byId[e.key]!, e.value))
          .toList()
        ..sort((a, b) {
          final c = b.$2.compareTo(a.$2);
          return c != 0 ? c : _byTitleThenId(a.$1, b.$1);
        });

  // Aggregate artists case-insensitively, keeping the first-seen label.
  final artistLabels = <String, String>{};
  final artistCounts = <String, int>{};
  counts.forEach((id, c) {
    final song = byId[id];
    if (song == null) return;
    final label = song.artist.trim().isEmpty
        ? 'Unknown artist'
        : song.artist.trim();
    final key = label.toLowerCase();
    artistLabels.putIfAbsent(key, () => label);
    artistCounts[key] = (artistCounts[key] ?? 0) + c;
  });
  final topArtists =
      artistCounts.entries.map((e) => (artistLabels[e.key]!, e.value)).toList()
        ..sort((a, b) {
          final c = b.$2.compareTo(a.$2);
          return c != 0 ? c : a.$1.toLowerCase().compareTo(b.$1.toLowerCase());
        });

  final cutoff30 = nowMs - 30 * Duration.millisecondsPerDay;
  final playsLast30Days = history
      .where((e) => e.atMs >= cutoff30 && e.atMs <= nowMs)
      .length;

  // Streaks over local calendar days. Ordinals are UTC-midnight based so
  // DST transitions cannot shift a day boundary.
  int ordinalOf(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
  final today = ordinalOf(nowDt);
  final days = <int>{
    for (final e in history)
      if (ordinalOf(DateTime.fromMillisecondsSinceEpoch(e.atMs)) <= today)
        ordinalOf(DateTime.fromMillisecondsSinceEpoch(e.atMs)),
  };

  var currentStreak = 0;
  var cursor = days.contains(today)
      ? today
      : (days.contains(today - 1) ? today - 1 : null);
  while (cursor != null && days.contains(cursor)) {
    currentStreak++;
    cursor--;
  }

  var longestStreak = 0;
  if (days.isNotEmpty) {
    final sorted = days.toList()..sort();
    var run = 1;
    longestStreak = 1;
    for (var i = 1; i < sorted.length; i++) {
      run = sorted[i] == sorted[i - 1] + 1 ? run + 1 : 1;
      if (run > longestStreak) longestStreak = run;
    }
  }

  return ListeningStats(
    totalPlays: totalPlays,
    totalListenedMs: totalListenedMs,
    topSongs: topSongs.take(limit).toList(),
    topArtists: topArtists.take(limit).toList(),
    currentStreakDays: currentStreak,
    longestStreakDays: longestStreak,
    playsLast30Days: playsLast30Days,
  );
}

// ---------------------------------------------------------------------------
// Daily mix
// ---------------------------------------------------------------------------

/// A mix that is stable for a calendar day: the same library, counts and
/// date always produce the same list, in the same order. Selection is
/// weighted toward the user's most-played artists, genres and songs
/// (weighted sampling without replacement, so there are no duplicates).
/// Demo songs are excluded. If the library fits in [limit], the whole
/// (non-demo) library is returned, shuffled for the day.
List<Song> dailyMix(
  List<Song> songs,
  Map<String, int> playCounts,
  List<PlayEvent> history, {
  DateTime? now,
  int limit = 25,
}) {
  if (limit <= 0) return [];
  final day = now ?? DateTime.now();
  final seed = day.year * 10000 + day.month * 100 + day.day;
  final random = Random(seed);

  // Sort by id first so the result does not depend on library order.
  final pool = songs.where((s) => !s.isDemo).toList()
    ..sort((a, b) => a.id.compareTo(b.id));
  if (pool.isEmpty) return [];
  if (pool.length <= limit) {
    return [...pool]..shuffle(random);
  }

  final byId = {for (final s in pool) s.id: s};
  final songPlays = <String, int>{};
  final artistPlays = <String, int>{};
  final genrePlays = <String, int>{};

  void addPlays(Song song, int n) {
    if (n <= 0) return;
    songPlays[song.id] = (songPlays[song.id] ?? 0) + n;
    final artist = song.artist.trim().toLowerCase();
    if (artist.isNotEmpty) {
      artistPlays[artist] = (artistPlays[artist] ?? 0) + n;
    }
    final genre = song.genre.trim().toLowerCase();
    if (genre.isNotEmpty) {
      genrePlays[genre] = (genrePlays[genre] ?? 0) + n;
    }
  }

  playCounts.forEach((id, c) {
    final song = byId[id];
    if (song != null) addPlays(song, c);
  });
  for (final e in history) {
    final song = byId[e.songId];
    if (song != null) addPlays(song, 1);
  }

  double weightOf(Song s) {
    // sqrt keeps a heavily played artist favoured without crowding out
    // everything else; the base weight of 1 keeps unplayed songs in play.
    final artist = artistPlays[s.artist.trim().toLowerCase()] ?? 0;
    final genre = genrePlays[s.genre.trim().toLowerCase()] ?? 0;
    final song = songPlays[s.id] ?? 0;
    return 1.0 + 1.5 * sqrt(artist) + sqrt(genre) + 0.5 * sqrt(song);
  }

  // Efraimidis–Spirakis weighted sampling without replacement:
  // key = u^(1/weight); the largest keys win.
  final keyed =
      <(Song, double)>[
        for (final s in pool)
          (s, pow(random.nextDouble(), 1.0 / weightOf(s)).toDouble()),
      ]..sort((a, b) {
        final c = b.$2.compareTo(a.$2);
        return c != 0 ? c : a.$1.id.compareTo(b.$1.id);
      });
  return keyed.take(limit).map((e) => e.$1).toList();
}

// ---------------------------------------------------------------------------
// Duplicates & storage
// ---------------------------------------------------------------------------

String _normalize(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');

/// Groups of likely duplicates: same normalized title + artist and
/// durations within 2 seconds of each other. Demo songs are excluded.
/// Only groups of 2+ are returned, sorted by title/artist; songs inside a
/// group are sorted by duration.
List<List<Song>> findDuplicates(List<Song> songs) {
  final buckets = <String, List<Song>>{};
  for (final s in songs) {
    if (s.isDemo) continue;
    final key = '${_normalize(s.title)}|${_normalize(s.artist)}';
    buckets.putIfAbsent(key, () => []).add(s);
  }

  final groups = <List<Song>>[];
  for (final bucket in buckets.values) {
    if (bucket.length < 2) continue;
    final sorted = [...bucket]
      ..sort((a, b) {
        final d = a.durationMs.compareTo(b.durationMs);
        return d != 0 ? d : a.id.compareTo(b.id);
      });
    // Cluster against the cluster's first (shortest) duration so every
    // member is within 2s of every other member.
    var cluster = <Song>[sorted.first];
    void flush() {
      if (cluster.length > 1) groups.add(cluster);
    }

    for (final s in sorted.skip(1)) {
      if (s.durationMs - cluster.first.durationMs <= 2000) {
        cluster.add(s);
      } else {
        flush();
        cluster = [s];
      }
    }
    flush();
  }

  groups.sort((a, b) {
    final t = _normalize(a.first.title).compareTo(_normalize(b.first.title));
    if (t != 0) return t;
    final ar = _normalize(a.first.artist).compareTo(_normalize(b.first.artist));
    return ar != 0 ? ar : a.first.id.compareTo(b.first.id);
  });
  return groups;
}

/// Total bytes per folder, largest first (ties alphabetical by folder).
/// The returned map preserves that order when iterated.
Map<String, int> storageByFolder(List<Song> songs) {
  final totals = <String, int>{};
  for (final s in songs) {
    totals[s.folder] =
        (totals[s.folder] ?? 0) + (s.sizeBytes > 0 ? s.sizeBytes : 0);
  }
  final entries = totals.entries.toList()
    ..sort((a, b) {
      final c = b.value.compareTo(a.value);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  return Map.fromEntries(entries);
}

// ---------------------------------------------------------------------------
// M3U import / export
// ---------------------------------------------------------------------------

String _oneLine(String s) => s.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

/// Serialize [songs] as an extended M3U playlist.
String exportM3u(List<Song> songs, {String name = 'EchoGlass Playlist'}) {
  final lines = <String>['#EXTM3U'];
  final cleanName = _oneLine(name);
  if (cleanName.isNotEmpty) lines.add('#PLAYLIST:$cleanName');
  for (final s in songs) {
    final seconds = s.durationMs > 0 ? (s.durationMs / 1000).round() : 0;
    final artist = _oneLine(s.artist);
    final title = _oneLine(s.title);
    final label = artist.isNotEmpty && title.isNotEmpty
        ? '$artist - $title'
        : (title.isNotEmpty ? title : artist);
    lines.add('#EXTINF:$seconds,$label');
    final location = _oneLine(s.path.isNotEmpty ? s.path : s.uri);
    if (location.isNotEmpty) lines.add(location);
  }
  return '${lines.join('\n')}\n';
}

String _fileName(String location) {
  var s = location.trim();
  // Drop any query/fragment (common on content:// and http locations).
  final cut = s.indexOf(RegExp(r'[?#]'));
  if (cut >= 0) s = s.substring(0, cut);
  final slash = max(s.lastIndexOf('/'), s.lastIndexOf(r'\'));
  if (slash >= 0) s = s.substring(slash + 1);
  try {
    s = Uri.decodeComponent(s);
  } catch (_) {
    // Keep the raw name if it is not valid percent-encoding.
  }
  return s.toLowerCase();
}

/// Parse an M3U playlist and resolve entries against [library].
///
/// Each entry is matched, in order, by exact path, exact uri, file name,
/// then the `#EXTINF` label (`artist - title`, or title alone).
/// Unmatched entries are skipped; order is preserved and duplicates are
/// kept (no dedupe).
List<Song> parseM3u(String text, List<Song> library) {
  final byPath = <String, Song>{};
  final byUri = <String, Song>{};
  final byFileName = <String, Song>{};
  final byArtistTitle = <String, Song>{};
  final byTitle = <String, Song>{};
  for (final s in library) {
    if (s.path.isNotEmpty) {
      byPath.putIfAbsent(s.path, () => s);
      byFileName.putIfAbsent(_fileName(s.path), () => s);
    }
    if (s.uri.isNotEmpty) {
      byUri.putIfAbsent(s.uri, () => s);
      byFileName.putIfAbsent(_fileName(s.uri), () => s);
    }
    byArtistTitle.putIfAbsent(
      '${s.artist.trim()} - ${s.title.trim()}'.toLowerCase(),
      () => s,
    );
    byTitle.putIfAbsent(s.title.trim().toLowerCase(), () => s);
  }

  Song? matchByLabel(String? label) {
    if (label == null) return null;
    final clean = label.trim();
    if (clean.isEmpty) return null;
    final exact = byArtistTitle[clean.toLowerCase()];
    if (exact != null) return exact;
    final whole = byTitle[clean.toLowerCase()];
    if (whole != null) return whole;
    // "Artist - Title" where the artist part does not match our metadata:
    // fall back to the title after the first separator.
    final sep = clean.indexOf(' - ');
    if (sep >= 0) {
      return byTitle[clean.substring(sep + 3).trim().toLowerCase()];
    }
    return null;
  }

  final out = <Song>[];
  String? pendingLabel;

  void flushPending() {
    // An #EXTINF with no location line: resolve by label alone.
    final song = matchByLabel(pendingLabel);
    if (song != null) out.add(song);
    pendingLabel = null;
  }

  final extinf = RegExp(r'^#EXTINF:[^,]*,(.*)$', caseSensitive: false);
  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final line = rawLine.replaceFirst('\uFEFF', '').trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#')) {
      final m = extinf.firstMatch(line);
      if (m != null) {
        if (pendingLabel != null) flushPending();
        pendingLabel = m.group(1)!.trim();
      }
      continue; // #EXTM3U, #PLAYLIST, other directives
    }
    final song =
        byPath[line] ??
        byUri[line] ??
        byFileName[_fileName(line)] ??
        matchByLabel(pendingLabel);
    if (song != null) out.add(song);
    pendingLabel = null;
  }
  if (pendingLabel != null) flushPending();
  return out;
}

// ---------------------------------------------------------------------------
// ReplayGain
// ---------------------------------------------------------------------------

/// Parse a ReplayGain tag value such as `'-7.32 dB'`, `'+2.1'` or `'-3'`.
/// Returns null for null/empty/unparseable values.
double? parseReplayGainDb(String? tagValue) {
  if (tagValue == null) return null;
  final s = tagValue.trim().toLowerCase();
  if (s.isEmpty) return null;
  final m = RegExp(r'^([+-]?(?:\d+(?:[.,]\d*)?|[.,]\d+))\s*(?:db)?$')
      .firstMatch(s);
  if (m == null) return null;
  return double.tryParse(m.group(1)!.replaceAll(',', '.'));
}

/// Convert a ReplayGain adjustment (plus optional preamp) to a volume
/// multiplier in `0..1`: `10 ^ ((db + preampDb) / 20)`, capped at 1
/// (positive gain cannot push volume past full).
double gainToVolume(double db, {double preampDb = 0}) {
  if (db.isNaN || preampDb.isNaN) return 1.0;
  final volume = pow(10, (db + preampDb) / 20).toDouble();
  return volume.clamp(0.0, 1.0).toDouble();
}

// ---------------------------------------------------------------------------
// Lyrics offset
// ---------------------------------------------------------------------------

/// Format [d] as an LRC line timestamp, e.g. `[01:23.45]`.
/// Negative durations clamp to `[00:00.00]`; minutes may exceed 59.
String formatLrcTimestamp(Duration d) {
  final ms = d.isNegative ? 0 : d.inMilliseconds;
  final minutes = (ms ~/ Duration.millisecondsPerMinute).toString().padLeft(
    2,
    '0',
  );
  final seconds = ((ms ~/ 1000) % 60).toString().padLeft(2, '0');
  final centis = ((ms % 1000) ~/ 10).toString().padLeft(2, '0');
  return '[$minutes:$seconds.$centis]';
}

/// Shift every `[mm:ss.xx]` line timestamp and `<mm:ss.xx>` word timestamp
/// in [lrc] by [offsetMs] (positive = lyrics appear later), clamped at 0.
/// Timestamps are re-emitted as `mm:ss.cc`; metadata tags and text are
/// left untouched.
String shiftLrc(String lrc, int offsetMs) {
  final tag = RegExp(r'([\[<])(\d+):(\d{1,2})(?:[.:](\d{1,3}))?([\]>])');
  return lrc.replaceAllMapped(tag, (m) {
    final open = m.group(1)!;
    final close = m.group(5)!;
    // Only shift matching bracket pairs; leave anything else as-is.
    if ((open == '[') != (close == ']')) return m.group(0)!;
    final minutes = int.parse(m.group(2)!);
    final seconds = int.parse(m.group(3)!);
    var frac = m.group(4) ?? '0';
    frac = frac.padRight(3, '0').substring(0, 3);
    var totalMs =
        minutes * Duration.millisecondsPerMinute +
        seconds * 1000 +
        int.parse(frac) +
        offsetMs;
    if (totalMs < 0) totalMs = 0;
    final stamp = formatLrcTimestamp(Duration(milliseconds: totalMs));
    // formatLrcTimestamp returns [mm:ss.cc]; swap brackets for word tags.
    final inner = stamp.substring(1, stamp.length - 1);
    return '$open$inner$close';
  });
}
