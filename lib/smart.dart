import 'dart:convert';

import 'models.dart';

/// Smart playlists, listening stats and duplicate finding —
/// pure logic, no Flutter, fully testable offline.

enum SmartField {
  artist,
  album,
  genre,
  folder,
  title,
  favorite,
  neverPlayed,
  minPlays,
  maxMinutes,
  minYear,
  addedDays,
}

extension SmartFieldX on SmartField {
  String get label => switch (this) {
    SmartField.artist => 'Artist contains',
    SmartField.album => 'Album contains',
    SmartField.genre => 'Genre contains',
    SmartField.folder => 'Folder contains',
    SmartField.title => 'Title contains',
    SmartField.favorite => 'Is favorite',
    SmartField.neverPlayed => 'Never played',
    SmartField.minPlays => 'Plays at least',
    SmartField.maxMinutes => 'Under minutes',
    SmartField.minYear => 'Year from',
    SmartField.addedDays => 'Added in days',
  };
  bool get needsText => switch (this) {
    SmartField.artist ||
    SmartField.album ||
    SmartField.genre ||
    SmartField.folder ||
    SmartField.title => true,
    _ => false,
  };
  bool get needsNumber => switch (this) {
    SmartField.minPlays ||
    SmartField.maxMinutes ||
    SmartField.minYear ||
    SmartField.addedDays => true,
    _ => false,
  };
}

class SmartRule {
  SmartRule({required this.field, this.text = '', this.number = 0});
  SmartField field;
  String text;
  int number;

  String get describe => switch (field) {
    SmartField.favorite => 'Favorites only',
    SmartField.neverPlayed => 'Never played',
    _ when field.needsText => '${field.label} “$text”',
    _ => '${field.label} $number',
  };

  String? _needleFor;
  String _needle = '';

  bool matches(
    Song s, {
    required Map<String, int> playCounts,
    required Set<String> favorites,
    required int nowMs,
  }) {
    // Cache the normalized needle: evaluate() calls this per song,
    // and re-normalizing the rule text 20k times is pure waste.
    if (_needleFor != text) {
      _needleFor = text;
      _needle = normalizeForSearch(text.trim());
    }
    bool contains(String v) =>
        _needle.isEmpty || normalizeForSearch(v).contains(_needle);
    return switch (field) {
      SmartField.artist =>
        contains(s.artist) || contains(s.effectiveAlbumArtist),
      SmartField.album => contains(s.album),
      SmartField.genre => contains(s.genreLabels.join(' ')),
      SmartField.folder => contains(s.folder),
      SmartField.title => contains(s.title),
      SmartField.favorite => favorites.contains(s.id),
      SmartField.neverPlayed => (playCounts[s.id] ?? 0) == 0,
      SmartField.minPlays => (playCounts[s.id] ?? 0) >= number,
      SmartField.maxMinutes =>
        number > 0 && s.durationMs > 0 && s.durationMs <= number * 60000,
      SmartField.minYear => s.year >= number && s.year > 0,
      SmartField.addedDays =>
        number > 0 &&
            s.dateAdded > 0 &&
            nowMs - _addedMs(s.dateAdded) <= number * 86400000 &&
            _addedMs(s.dateAdded) <= nowMs + 86400000,
    };
  }

  Map<String, dynamic> toJson() => {
    'field': field.name,
    'text': text,
    'number': number,
  };
  factory SmartRule.fromJson(Map<String, dynamic> j) {
    final field = SmartField.values
        .where((f) => f.name == j['field'])
        .firstOrNull;
    if (field == null) {
      // Unknown/future field: never-match, not match-all. An
      // empty artist-contains rule used to match every song,
      // silently broadening a restored smart playlist. As a
      // never-match it is absorbing under matchAll and neutral
      // under matchAny — never broader than intended.
      return SmartRule(field: SmartField.artist, text: '\u0000');
    }
    return SmartRule(
      field: field,
      text: j['text'] is String ? truncateSafe(j['text'] as String, 200) : '',
      number: j['number'] is num && (j['number'] as num).isFinite
          ? (j['number'] as num).round().clamp(0, 100000)
          : 0,
    );
  }
}

/// MediaStore DATE_ADDED is seconds; tolerate milliseconds too.
int _addedMs(int v) => v > 100000000000 ? v : v * 1000;

enum SmartSort { title, mostPlayed, recentlyAdded, shortest, longest }

extension SmartSortX on SmartSort {
  String get label => switch (this) {
    SmartSort.title => 'Title',
    SmartSort.mostPlayed => 'Most played',
    SmartSort.recentlyAdded => 'Recently added',
    SmartSort.shortest => 'Shortest',
    SmartSort.longest => 'Longest',
  };
}

class SmartPlaylist {
  SmartPlaylist({
    required this.name,
    required this.rules,
    this.matchAll = true,
    this.sort = SmartSort.title,
    this.limit = 0,
  });
  String name;
  List<SmartRule> rules;
  bool matchAll;
  SmartSort sort;
  int limit; // 0 = no limit

  String get describe => rules.isEmpty
      ? 'All songs'
      : rules.map((r) => r.describe).join(matchAll ? ' • ' : ' or ');

  List<Song> evaluate(
    List<Song> songs, {
    required Map<String, int> playCounts,
    required Set<String> favorites,
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final out = songs.where((s) {
      if (rules.isEmpty) return true;
      bool m(SmartRule r) => r.matches(
        s,
        playCounts: playCounts,
        favorites: favorites,
        nowMs: now,
      );
      return matchAll ? rules.every(m) : rules.any(m);
    }).toList();
    int byTitle(Song a, Song b) {
      if (a.hasUnknownTitle != b.hasUnknownTitle) {
        return a.hasUnknownTitle ? 1 : -1;
      }
      final c = compareLibraryText(a.title, b.title);
      if (c != 0) return c;
      final artist = compareLibraryText(a.artist, b.artist);
      return artist != 0 ? artist : a.path.compareTo(b.path);
    }

    switch (sort) {
      case SmartSort.title:
        out.sort(byTitle);
      case SmartSort.mostPlayed:
        out.sort((a, b) {
          final c = (playCounts[b.id] ?? 0).compareTo(playCounts[a.id] ?? 0);
          return c != 0 ? c : byTitle(a, b);
        });
      case SmartSort.recentlyAdded:
        out.sort((a, b) {
          final c = b.dateAdded.compareTo(a.dateAdded);
          return c != 0 ? c : byTitle(a, b);
        });
      case SmartSort.shortest:
        out.sort((a, b) {
          final c = a.durationMs.compareTo(b.durationMs);
          return c != 0 ? c : byTitle(a, b);
        });
      case SmartSort.longest:
        out.sort((a, b) {
          final c = b.durationMs.compareTo(a.durationMs);
          return c != 0 ? c : byTitle(a, b);
        });
    }
    return limit > 0 && out.length > limit ? out.sublist(0, limit) : out;
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'matchAll': matchAll,
    'sort': sort.name,
    'limit': limit,
    'rules': rules.map((r) => r.toJson()).toList(),
  };
  factory SmartPlaylist.fromJson(Map<String, dynamic> j) => SmartPlaylist(
    name: j['name'] is String && (j['name'] as String).trim().isNotEmpty
        ? truncateSafe((j['name'] as String).trim(), 500)
        : 'Smart playlist',
    // Strict bool: a hand-edited "false" string is not false.
    matchAll: j['matchAll'] is bool ? j['matchAll'] as bool : true,
    sort:
        SmartSort.values.where((s) => s.name == j['sort']).firstOrNull ??
        SmartSort.title,
    limit: j['limit'] is num && (j['limit'] as num).isFinite
        ? (j['limit'] as num).round().clamp(0, 100000)
        : 0,
    rules: j['rules'] is List
        ? (j['rules'] as List)
              .whereType<Map<String, dynamic>>()
              .take(20)
              .map(SmartRule.fromJson)
              .toList()
        : [],
  );

  static String encodeAll(List<SmartPlaylist> ps) =>
      jsonEncode(ps.map((p) => p.toJson()).toList());
  static List<SmartPlaylist> decodeAll(String? s) {
    if (s == null || s.isEmpty) return [];
    try {
      final d = jsonDecode(s);
      if (d is! List) return [];
      return d
          .whereType<Map<String, dynamic>>()
          .take(1000)
          .map(SmartPlaylist.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }
}

class ListeningStats {
  ListeningStats({
    required this.totalSongs,
    required this.totalPlays,
    required this.playedSongs,
    required this.neverPlayed,
    required this.favorites,
    required this.libraryDuration,
    required this.listenedEstimate,
    required this.topSongs,
    required this.topArtists,
    required this.topAlbums,
    required this.topGenres,
    required this.decades,
  });
  final int totalSongs;
  final int totalPlays;
  final int playedSongs;
  final int neverPlayed;
  final int favorites;
  final Duration libraryDuration;

  /// Plays × track length. An estimate, labelled as such in UI.
  final Duration listenedEstimate;
  final List<(Song, int)> topSongs;
  final List<(String, int)> topArtists;
  final List<(String, int)> topAlbums;
  final List<(String, int)> topGenres;

  /// Decade label → song count, oldest first.
  final List<(String, int)> decades;

  double get playedShare => totalSongs == 0 ? 0 : playedSongs / totalSongs;
}

ListeningStats computeStats(
  List<Song> songs, {
  required Map<String, int> playCounts,
  required Set<String> favorites,
}) {
  var plays = 0;
  var played = 0;
  var libraryMs = 0;
  var listenedMs = 0;
  // Aggregate by identity, not raw spelling: "Beyoncé" and
  // "beyonce" are one top artist, a compilation is one top
  // album (not one per track artist), and "Rock; Pop" counts
  // toward both genres. Labels are the representative spelling.
  final artists = <String, (Map<String, int>, int)>{};
  final albumSongs = <String, List<Song>>{};
  final albumPlays = <String, int>{};
  final genres = <String, (Map<String, int>, int)>{};
  final decades = <int, int>{};
  final ranked = <(Song, int)>[];

  void addLabelled(
    Map<String, (Map<String, int>, int)> map,
    String key,
    String label,
    int count,
  ) {
    final entry = map[key] ?? (<String, int>{}, 0);
    entry.$1[label] = (entry.$1[label] ?? 0) + count;
    map[key] = (entry.$1, entry.$2 + count);
  }

  for (final s in songs) {
    final c = playCounts[s.id] ?? 0;
    plays += c;
    if (c > 0) {
      played++;
      ranked.add((s, c));
      addLabelled(artists, s.artistKey, s.artist, c);
      albumSongs.putIfAbsent(s.albumKey, () => []).add(s);
      albumPlays[s.albumKey] = (albumPlays[s.albumKey] ?? 0) + c;
      for (var i = 0; i < s.genreLabels.length; i++) {
        addLabelled(genres, s.genreKeys[i], s.genreLabels[i], c);
      }
    }
    libraryMs += s.durationMs.clamp(0, 86400000);
    listenedMs += c * s.durationMs.clamp(0, 86400000);
    if (s.year > 0) {
      final d = (s.year ~/ 10) * 10;
      decades[d] = (decades[d] ?? 0) + 1;
    }
  }
  ranked.sort((a, b) {
    final c = b.$2.compareTo(a.$2);
    return c != 0 ? c : compareLibraryText(a.$1.title, b.$1.title);
  });
  List<(String, int)> topLabelled(Map<String, (Map<String, int>, int)> m) {
    final entries =
        m.values
            .map(
              (e) => (
                representativeLabel(
                  e.$1.entries.expand((x) => List.filled(x.value, x.key)),
                ),
                e.$2,
              ),
            )
            .toList()
          ..sort((a, b) {
            final c = b.$2.compareTo(a.$2);
            return c != 0 ? c : compareLibraryText(a.$1, b.$1);
          });
    return entries.take(5).toList();
  }

  final topAlbums =
      albumPlays.entries.map((e) {
        final group = albumSongs[e.key]!;
        final album = representativeLabel(group.map((s) => s.album));
        return ('$album — ${albumArtistLabel(group)}', e.value);
      }).toList()..sort((a, b) {
        final c = b.$2.compareTo(a.$2);
        return c != 0 ? c : compareLibraryText(a.$1, b.$1);
      });
  final decadeList = decades.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  return ListeningStats(
    totalSongs: songs.length,
    totalPlays: plays,
    playedSongs: played,
    neverPlayed: songs.length - played,
    favorites: songs.where((s) => favorites.contains(s.id)).length,
    libraryDuration: Duration(milliseconds: libraryMs),
    listenedEstimate: Duration(milliseconds: listenedMs),
    topSongs: ranked.take(5).toList(),
    topArtists: topLabelled(artists),
    topAlbums: topAlbums.take(5).toList(),
    topGenres: topLabelled(genres),
    decades: decadeList.map((e) => ('${e.key}s', e.value)).toList(),
  );
}

class DuplicateGroup {
  DuplicateGroup(this.songs, this.keep);
  final List<Song> songs;

  /// Suggested keeper: favorite first, then most played, then
  /// earliest added. Nothing is deleted automatically, ever.
  final Song keep;
  String get title => keep.title;
  String get artist => keep.artist;
}

String _dupKey(String v) =>
    // Parentheticals first: search normalization folds the
    // brackets themselves to spaces, after which "(Remaster)"
    // would survive as a word and split the duplicate group.
    normalizeForSearch(v.replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' '))
        // Unicode letters, not just a-z: a Bangla/Hindi/CJK title
        // must keep its identity instead of collapsing to '' and
        // grouping every same-artist song as "duplicates".
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');

/// Same normalized title + artist with durations within 3s of
/// each other (or unknown duration). CUE slices of one file are
/// never duplicates of each other.
List<DuplicateGroup> findDuplicates(
  List<Song> songs, {
  required Map<String, int> playCounts,
  required Set<String> favorites,
}) {
  final byKey = <String, List<Song>>{};
  for (final s in songs) {
    if (s.isCue) continue;
    // Untagged files all share "Unknown title" — that is missing
    // identity, not evidence two files are the same song.
    if (s.hasUnknownTitle) continue;
    final titleKey = _dupKey(s.title);
    if (titleKey.isEmpty) continue;
    final key = '$titleKey|${_dupKey(s.artist)}';
    byKey.putIfAbsent(key, () => []).add(s);
  }
  final groups = <DuplicateGroup>[];
  for (final list in byKey.values) {
    if (list.length < 2) continue;
    // Cluster by duration proximity so a live version (much
    // longer) doesn't merge with the studio cut.
    final sorted = [...list]
      ..sort((a, b) => a.durationMs.compareTo(b.durationMs));
    var cluster = <Song>[sorted.first];
    void flush() {
      if (cluster.length < 2) return;
      final ranked = [...cluster]
        ..sort((a, b) {
          final fav =
              (favorites.contains(b.id) ? 1 : 0) -
              (favorites.contains(a.id) ? 1 : 0);
          if (fav != 0) return fav;
          final plays = (playCounts[b.id] ?? 0).compareTo(
            playCounts[a.id] ?? 0,
          );
          if (plays != 0) return plays;
          // Same length, bigger file = higher bitrate copy.
          final size = b.sizeBytes.compareTo(a.sizeBytes);
          if (size != 0) return size;
          final added = a.dateAdded.compareTo(b.dateAdded);
          return added != 0 ? added : a.path.compareTo(b.path);
        });
      groups.add(DuplicateGroup(cluster, ranked.first));
    }

    // Anchor on the cluster's first known duration: chaining
    // "within 3s of the previous" let 180s, 183s, 186s, …
    // walk into one cluster spanning minutes, and a leading
    // unknown duration (0) chained everything after it.
    int? anchorMs = cluster.first.durationMs > 0
        ? cluster.first.durationMs
        : null;
    for (final s in sorted.skip(1)) {
      final close =
          s.durationMs == 0 ||
          anchorMs == null ||
          (s.durationMs - anchorMs).abs() <= 3000;
      if (close) {
        cluster.add(s);
        anchorMs ??= s.durationMs > 0 ? s.durationMs : null;
      } else {
        flush();
        cluster = [s];
        anchorMs = s.durationMs > 0 ? s.durationMs : null;
      }
    }
    flush();
  }
  groups.sort((a, b) {
    final c = b.songs.length.compareTo(a.songs.length);
    return c != 0 ? c : compareLibraryText(a.title, b.title);
  });
  return groups;
}
