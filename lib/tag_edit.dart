import 'dart:convert';
import 'dart:typed_data';

/// Safe tag editing (Poweramp/HiBy-style, Orbital-safe route):
/// we never rewrite the user's file in place. The original stays
/// untouched — it IS the backup — and a tagged COPY is written
/// through the system document picker (SAF) wherever the user
/// chooses. This module only computes the replacement header;
/// native code streams header + original audio payload into the
/// new document, so multi-hundred-MB files never load in memory.
///
/// Supported containers, honestly:
///  - MP3: ID3v2.3/2.4 rewrite (unknown frames incl. artwork
///    APIC and lyrics USLT preserved byte-for-byte).
///  - FLAC: Vorbis comment block rewrite (streaminfo and every
///    other metadata block preserved).
/// Anything else returns null and the UI says so — no fake edits.

class TagEdits {
  const TagEdits({
    this.title = '',
    this.artist = '',
    this.album = '',
    this.genre = '',
    this.year = 0,
    this.track = 0,
  });
  final String title;
  final String artist;
  final String album;
  final String genre;
  final int year;
  final int track;

  bool get isEmpty =>
      _clean(title).isEmpty &&
      _clean(artist).isEmpty &&
      _clean(album).isEmpty &&
      _clean(genre).isEmpty &&
      (year < 1 || year > 9999) &&
      (track < 1 || track > 9999);
}

/// Replacement header + where the untouched audio payload starts
/// in the original file.
class TaggedHeader {
  const TaggedHeader(this.bytes, this.audioOffset);
  final Uint8List bytes;
  final int audioOffset;
}

const _maxHeaderBytes = 32 * 1024 * 1024;

/// Build a tagged header from the file's prefix bytes. [prefix]
/// must contain the whole existing header (native reads up to
/// 32MB); returns null when the container is unsupported, the
/// header is truncated/corrupt, or edits are empty.
TaggedHeader? buildTaggedHeader(Uint8List prefix, TagEdits edits) {
  if (edits.isEmpty || prefix.length < 4) return null;
  if (prefix[0] == 0x49 && prefix[1] == 0x44 && prefix[2] == 0x33) {
    return _id3Header(prefix, edits);
  }
  if (prefix[0] == 0x66 &&
      prefix[1] == 0x4C &&
      prefix[2] == 0x61 &&
      prefix[3] == 0x43) {
    return _flacHeader(prefix, edits);
  }
  // MP3 without any ID3 tag: audio starts at 0, prepend fresh tag.
  // Only claim this when it really looks like an MPEG frame sync.
  if (prefix[0] == 0xFF && (prefix[1] & 0xE0) == 0xE0) {
    final frames = _id3TextFrames(edits);
    return TaggedHeader(_wrapId3(frames), 0);
  }
  return null;
}

/// One-line, control-free field value. A pasted newline in a
/// FLAC comment value would otherwise forge extra KEY=value
/// lines in the copy; in ID3 it just looks broken in players.
String _clean(String v) =>
    v.replaceAll(RegExp(r'[\x00-\x1F\x7F]+'), ' ').trim();

bool tagEditSupportedPath(String path) {
  final p = path.toLowerCase();
  return p.endsWith('.mp3') || p.endsWith('.flac');
}

// ---------------- ID3v2 ----------------

const _id3Replace = {'TIT2', 'TPE1', 'TALB', 'TCON', 'TYER', 'TDRC', 'TRCK'};

List<Uint8List> _id3TextFrames(TagEdits e) {
  Uint8List frame(String id, String value) {
    final body = BytesBuilder()
      ..addByte(3) // UTF-8
      ..add(utf8.encode(_clean(value)));
    final b = body.toBytes();
    final out = BytesBuilder()
      ..add(ascii.encode(id))
      // v2.4 synchsafe frame size
      ..add([
        (b.length >> 21) & 0x7F,
        (b.length >> 14) & 0x7F,
        (b.length >> 7) & 0x7F,
        b.length & 0x7F,
      ])
      ..add([0, 0])
      ..add(b);
    return out.toBytes();
  }

  return [
    if (_clean(e.title).isNotEmpty) frame('TIT2', e.title),
    if (_clean(e.artist).isNotEmpty) frame('TPE1', e.artist),
    if (_clean(e.album).isNotEmpty) frame('TALB', e.album),
    if (_clean(e.genre).isNotEmpty) frame('TCON', e.genre),
    if (e.year >= 1 && e.year <= 9999) frame('TDRC', '${e.year}'),
    if (e.track >= 1 && e.track <= 9999) frame('TRCK', '${e.track}'),
  ];
}

Uint8List _wrapId3(List<Uint8List> frames) {
  final body = BytesBuilder();
  for (final f in frames) {
    body.add(f);
  }
  body.add(Uint8List(1024)); // padding for future edits
  final b = body.toBytes();
  final out = BytesBuilder()
    ..add(ascii.encode('ID3'))
    ..add([4, 0, 0]) // v2.4, no flags
    ..add([
      (b.length >> 21) & 0x7F,
      (b.length >> 14) & 0x7F,
      (b.length >> 7) & 0x7F,
      b.length & 0x7F,
    ])
    ..add(b);
  return out.toBytes();
}

TaggedHeader? _id3Header(Uint8List p, TagEdits edits) {
  if (p.length < 10) return null;
  final major = p[3];
  if (major != 3 && major != 4) return null; // v2.2: don't risk it
  final flags = p[5];
  // Unsynchronisation / extended header / footer change frame
  // offsets; refusing is safer than corrupting a copy silently.
  if (flags != 0) return null;
  // Synchsafe size bytes must have the top bit clear; masking a
  // corrupt size would put the audio offset in the wrong place
  // and silently cut/keep the wrong bytes in the copy.
  if ((p[6] | p[7] | p[8] | p[9]) & 0x80 != 0) return null;
  final tagSize =
      ((p[6] & 0x7F) << 21) |
      ((p[7] & 0x7F) << 14) |
      ((p[8] & 0x7F) << 7) |
      (p[9] & 0x7F);
  if (tagSize > _maxHeaderBytes) return null;
  final end = 10 + tagSize;
  if (end > p.length) return null; // truncated prefix
  final kept = <Uint8List>[];
  var pos = 10;
  while (pos + 10 <= end) {
    final id = latin1.decode(p.sublist(pos, pos + 4));
    if (id.replaceAll('\u0000', '').trim().isEmpty) break; // padding
    if (!RegExp(r'^[A-Z0-9]{4}$').hasMatch(id)) break;
    final size = major >= 4
        ? ((p[pos + 4] & 0x7F) << 21) |
              ((p[pos + 5] & 0x7F) << 14) |
              ((p[pos + 6] & 0x7F) << 7) |
              (p[pos + 7] & 0x7F)
        : (p[pos + 4] << 24) |
              (p[pos + 5] << 16) |
              (p[pos + 6] << 8) |
              p[pos + 7];
    if (major >= 4 &&
        (p[pos + 4] | p[pos + 5] | p[pos + 6] | p[pos + 7]) & 0x80 != 0) {
      return null; // non-synchsafe v2.4 frame size: corrupt
    }
    if (size < 0 || pos + 10 + size > end) return null; // corrupt
    // Frame flag bits mean different things in v2.3 vs v2.4
    // (compression/encryption/grouping shift by one bit).
    // Copying them verbatim into a v2.4 header could mark a
    // plain frame compressed; refusing flagged frames is the
    // safe-copy choice, same as flagged tag headers above.
    if (p[pos + 8] != 0 || p[pos + 9] != 0) return null;
    if (!_id3Replace.contains(id)) {
      // Preserve unknown frames (APIC/USLT/ReplayGain TXXX...)
      // byte-for-byte, but re-encode size as v2.4 synchsafe.
      final frame = BytesBuilder()
        ..add(ascii.encode(id))
        ..add([
          (size >> 21) & 0x7F,
          (size >> 14) & 0x7F,
          (size >> 7) & 0x7F,
          size & 0x7F,
        ])
        ..add([0, 0]) // flags verified zero above
        ..add(p.sublist(pos + 10, pos + 10 + size));
      kept.add(frame.toBytes());
    }
    pos += 10 + size;
  }
  return TaggedHeader(_wrapId3([..._id3TextFrames(edits), ...kept]), end);
}

// ---------------- FLAC / Vorbis comment ----------------

TaggedHeader? _flacHeader(Uint8List p, TagEdits edits) {
  var pos = 4;
  final blocks = <(int, Uint8List)>[]; // (type, body)
  var vendor = 'Orbital';
  final keptComments = <String>[];
  const replaceKeys = {
    'TITLE',
    'ARTIST',
    'ALBUM',
    'GENRE',
    'DATE',
    'YEAR',
    'TRACKNUMBER',
  };
  while (true) {
    if (pos + 4 > p.length) return null;
    final last = (p[pos] & 0x80) != 0;
    final type = p[pos] & 0x7F;
    // 127 is invalid, 7-126 reserved: a header claiming one is
    // corrupt, and copying it forward helps nobody.
    if (type > 6) return null;
    final len = (p[pos + 1] << 16) | (p[pos + 2] << 8) | p[pos + 3];
    if (len > _maxHeaderBytes || pos + 4 + len > p.length) return null;
    final body = Uint8List.fromList(p.sublist(pos + 4, pos + 4 + len));
    if (type == 4) {
      // Parse vendor + comments, keep everything we don't replace
      // (ReplayGain, lyrics, ISRC...).
      try {
        var q = 0;
        int u32() {
          final v =
              body[q] |
              (body[q + 1] << 8) |
              (body[q + 2] << 16) |
              (body[q + 3] << 24);
          q += 4;
          return v;
        }

        final vlen = u32();
        if (vlen < 0 || q + vlen > body.length) return null;
        vendor = utf8.decode(body.sublist(q, q + vlen), allowMalformed: true);
        q += vlen;
        final count = u32();
        if (count < 0 || count > 10000) return null;
        for (var i = 0; i < count; i++) {
          final clen = u32();
          if (clen < 0 || q + clen > body.length) return null;
          final comment = utf8.decode(
            body.sublist(q, q + clen),
            allowMalformed: true,
          );
          q += clen;
          final key = comment.split('=').first.toUpperCase();
          if (!replaceKeys.contains(key)) keptComments.add(comment);
        }
      } catch (_) {
        return null;
      }
    } else if (type != 1) {
      blocks.add((type, body)); // padding (1) regenerated below
    }
    pos += 4 + len;
    if (last) break;
    if (blocks.length > 64) return null;
  }
  if (blocks.isEmpty || blocks.first.$1 != 0) return null; // streaminfo
  if (blocks.skip(1).any((b) => b.$1 == 0)) return null; // dup streaminfo

  final comments = <String>[
    if (_clean(edits.title).isNotEmpty) 'TITLE=${_clean(edits.title)}',
    if (_clean(edits.artist).isNotEmpty) 'ARTIST=${_clean(edits.artist)}',
    if (_clean(edits.album).isNotEmpty) 'ALBUM=${_clean(edits.album)}',
    if (_clean(edits.genre).isNotEmpty) 'GENRE=${_clean(edits.genre)}',
    if (edits.year >= 1 && edits.year <= 9999) 'DATE=${edits.year}',
    if (edits.track >= 1 && edits.track <= 9999) 'TRACKNUMBER=${edits.track}',
    ...keptComments,
  ];
  final commentBody = BytesBuilder();
  void u32le(int v) => commentBody.add([
    v & 0xFF,
    (v >> 8) & 0xFF,
    (v >> 16) & 0xFF,
    (v >> 24) & 0xFF,
  ]);
  final vendorBytes = utf8.encode(vendor);
  u32le(vendorBytes.length);
  commentBody.add(vendorBytes);
  u32le(comments.length);
  for (final c in comments) {
    final b = utf8.encode(c);
    u32le(b.length);
    commentBody.add(b);
  }

  // streaminfo first, comment second, rest, padding last.
  final ordered = <(int, Uint8List)>[
    blocks.first,
    (4, commentBody.toBytes()),
    ...blocks.skip(1),
    (1, Uint8List(4096)),
  ];
  final out = BytesBuilder()..add(ascii.encode('fLaC'));
  for (var i = 0; i < ordered.length; i++) {
    final (type, body) = ordered[i];
    out.add([
      (i == ordered.length - 1 ? 0x80 : 0) | type,
      (body.length >> 16) & 0xFF,
      (body.length >> 8) & 0xFF,
      body.length & 0xFF,
    ]);
    out.add(body);
  }
  return TaggedHeader(out.toBytes(), pos);
}
