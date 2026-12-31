import 'models.dart';

/// CUE sheet support (HiBy/UAPP/Poweramp staple): one audio file
/// + a sibling .cue describing its tracks becomes virtual tracks
/// in the library. Read-only by design — unlike tag editing this
/// can never corrupt the user's files; a malformed sheet simply
/// leaves the original song untouched.
class CueTrack {
  CueTrack({
    required this.number,
    required this.title,
    required this.performer,
    required this.startMs,
  });
  final int number;
  final String title;
  final String performer;
  final int startMs;
}

class CueSheet {
  CueSheet({
    required this.fileName,
    required this.albumTitle,
    required this.albumPerformer,
    required this.genre,
    required this.year,
    required this.tracks,
  });
  final String fileName;
  final String albumTitle;
  final String albumPerformer;
  final String genre;
  final int year;
  final List<CueTrack> tracks;
}

String _unquote(String v) {
  v = v.trim();
  if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
    v = v.substring(1, v.length - 1);
  }
  return v.trim();
}

/// Parse a CUE sheet. Returns null when there is nothing usable
/// (no FILE, fewer than 2 timed tracks, non-increasing times).
/// INDEX 01 mm:ss:ff, ff = frames at 75/sec. INDEX 00 (pregap)
/// is ignored; the track starts at INDEX 01 like every player.
CueSheet? parseCue(String text) {
  var fileName = '';
  var albumTitle = '';
  var albumPerformer = '';
  var genre = '';
  var year = 0;
  final tracks = <CueTrack>[];

  int? number;
  var title = '';
  var performer = '';
  int? startMs;

  void flush() {
    if (number != null && startMs != null) {
      tracks.add(
        CueTrack(
          number: number!,
          title: title,
          performer: performer,
          startMs: startMs!,
        ),
      );
    }
    number = null;
    title = '';
    performer = '';
    startMs = null;
  }

  final indexRe = RegExp(r'^INDEX\s+0*1\s+(\d{1,7}):(\d{1,2}):(\d{1,2})');
  var seenFile = false;
  var pastFirstFile = false;
  for (final raw
      in text.replaceFirst('\uFEFF', '').split(RegExp(r'\r\n|\r|\n'))) {
    final line = raw.trim().replaceAll(
      RegExp(
        r'^(FILE|TRACK|TITLE|PERFORMER|REM GENRE|REM DATE)\t+',
        caseSensitive: false,
      ),
      r'$1 ',
    );
    if (line.isEmpty) continue;
    final upper = line.toUpperCase();
    if (upper.startsWith('FILE ')) {
      if (seenFile) {
        // Multi-file sheet: one song can only expand its own
        // file's tracks; ignore later FILE sections entirely
        // instead of attributing their tracks to this file.
        flush();
        pastFirstFile = true;
        continue;
      }
      seenFile = true;
      // FILE "name.flac" WAVE — take the quoted part if present.
      final q = RegExp(r'"([^"]+)"').firstMatch(line);
      fileName =
          q?.group(1) ?? line.substring(5).trim().split(RegExp(r'\s+')).first;
    } else if (pastFirstFile) {
      continue;
    } else if (upper.startsWith('TRACK ')) {
      flush();
      final m = RegExp(r'^TRACK\s+(\d+)').firstMatch(upper);
      final parsed = m == null ? null : int.tryParse(m.group(1)!);
      number = (parsed == null || parsed <= 0 || parsed > 9999)
          ? tracks.length + 1
          : parsed;
    } else if (upper.startsWith('TITLE ')) {
      final v = _unquote(line.substring(6));
      if (number == null) {
        albumTitle = v;
      } else {
        title = v;
      }
    } else if (upper.startsWith('PERFORMER ')) {
      final v = _unquote(line.substring(10));
      if (number == null) {
        albumPerformer = v;
      } else {
        performer = v;
      }
    } else if (upper.startsWith('REM GENRE ')) {
      genre = _unquote(line.substring(10));
    } else if (upper.startsWith('REM DATE ')) {
      final y =
          int.tryParse(
            RegExp(r'^\d{1,4}')
                    .firstMatch(line.substring(9).trim())
                    ?.group(0) ??
                '',
          ) ??
          0;
      year = (y >= 0 && y <= 9999) ? y : 0;
    } else {
      final m = indexRe.firstMatch(upper);
      if (m != null && number != null) {
        final mm = int.tryParse(m.group(1)!) ?? -1;
        final ss = int.tryParse(m.group(2)!) ?? -1;
        final ff = int.tryParse(m.group(3)!) ?? -1;
        if (mm >= 0 && mm <= 100000 && ss < 60 && ff < 75) {
          startMs = ((mm * 60 + ss) * 1000) + (ff * 1000 ~/ 75);
        }
      }
    }
  }
  flush();
  if (fileName.isEmpty || tracks.length < 2) return null;
  for (var i = 1; i < tracks.length; i++) {
    if (tracks[i].startMs <= tracks[i - 1].startMs) return null;
  }
  return CueSheet(
    fileName: fileName,
    albumTitle: albumTitle,
    albumPerformer: albumPerformer,
    genre: genre,
    year: year,
    tracks: tracks,
  );
}

String _baseName(String path) =>
    path.replaceAll('\\', '/').split('/').last.toLowerCase();

/// Expand [song] into virtual CUE tracks, or return null to keep
/// the original. Safety rails: the sheet's FILE must name this
/// song's file (when a path is known), every start must lie
/// inside the file, and each slice must be at least a second.
List<Song>? expandCue(Song song, CueSheet sheet) {
  if (song.path.isNotEmpty &&
      _baseName(sheet.fileName) != _baseName(song.path)) {
    return null;
  }
  if (song.durationMs <= 0) return null;
  final out = <Song>[];
  final usedIds = <String>{};
  for (var i = 0; i < sheet.tracks.length; i++) {
    final t = sheet.tracks[i];
    final endMs = i + 1 < sheet.tracks.length
        ? sheet.tracks[i + 1].startMs
        : song.durationMs;
    if (t.startMs < 0 || endMs <= t.startMs + 1000) return null;
    if (t.startMs >= song.durationMs) return null;
    final albumTitle = cleanTagText(sheet.albumTitle);
    final albumPerformer = cleanTagText(sheet.albumPerformer);
    final performer = cleanTagText(t.performer);
    out.add(
      Song(
        // Virtual id: favorites/counts/history stay per-track,
        // while uri/path/artwork still point at the real file.
        id: usedIds.add('${song.id}#cue${t.number}')
            ? '${song.id}#cue${t.number}'
            : '${song.id}#cue${t.number}-$i',
        uri: song.uri,
        path: song.path,
        title: isUnknownLabel(t.title)
            ? 'Track ${t.number}'
            : cleanTagText(t.title),
        artist: !isUnknownLabel(performer)
            ? performer
            : (!isUnknownLabel(albumPerformer) ? albumPerformer : song.artist),
        album: albumTitle.isNotEmpty ? albumTitle : song.album,
        // The file's MediaStore album id names the *file's*
        // album. When the sheet titles a different album, keeping
        // the id would merge these tracks into that other album.
        albumId:
            albumTitle.isNotEmpty &&
                identityKey(albumTitle) != identityKey(song.album)
            ? 0
            : song.albumId,
        durationMs: endMs - t.startMs,
        folder: song.folder,
        dateAdded: song.dateAdded,
        genre: genreLabelsOf(sheet.genre.isNotEmpty ? sheet.genre : song.genre)
            .join('; '),
        year: sheet.year > 0 ? sheet.year : song.year,
        cueStartMs: t.startMs,
        cueEndMs: endMs,
        trackNumber: t.number,
        discNumber: song.discNumber,
        // Album artist is what keeps a various-artists CUE album
        // one album instead of splitting per track performer.
        albumArtist: !isUnknownLabel(albumPerformer)
            ? albumPerformer
            : song.albumArtist,
        composer: song.composer,
        mimeType: song.mimeType,
      ),
    );
  }
  return out.length >= 2 ? out : null;
}
