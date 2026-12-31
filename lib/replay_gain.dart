import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// ReplayGain values read from a file's own tags (Poweramp /
/// Neutron / UAPP / ReChord all honour these). Orbital stays
/// 100% offline: tags are parsed locally from the file header,
/// nothing is fetched and no loudness is invented — a song
/// without ReplayGain tags simply plays at full volume.
class ReplayGain {
  const ReplayGain({
    this.trackGainDb,
    this.albumGainDb,
    this.trackPeak,
    this.albumPeak,
  });
  final double? trackGainDb;
  final double? albumGainDb;
  final double? trackPeak;
  final double? albumPeak;

  bool get hasAny => trackGainDb != null || albumGainDb != null;

  /// Volume factor (0..1) for [mode] with [preampDb] added.
  /// Peak clipping prevention: never boost past 1/peak.
  double volumeFactor(ReplayGainMode mode, double preampDb) {
    final gainDb = switch (mode) {
      ReplayGainMode.off => null,
      ReplayGainMode.track => trackGainDb,
      ReplayGainMode.album => albumGainDb,
      ReplayGainMode.smart => trackGainDb ?? albumGainDb,
    };
    // Peak must match the gain actually chosen: album gain with
    // a per-track cap would attenuate each track by a different
    // amount and break the album balance album mode exists to
    // preserve. Fall back to whichever peak the file has.
    final chosenPeak = switch (mode) {
      ReplayGainMode.off => null,
      ReplayGainMode.track => trackPeak ?? albumPeak,
      ReplayGainMode.album => albumPeak ?? trackPeak,
      ReplayGainMode.smart =>
        trackGainDb != null
            ? (trackPeak ?? albumPeak)
            : (albumPeak ?? trackPeak),
    };
    if (gainDb == null || !gainDb.isFinite) return 1.0;
    final safePreamp = preampDb.isFinite ? preampDb.clamp(-30, 30) : 0.0;
    final safeGain = gainDb.clamp(-60, 60);
    var factor = math.pow(10, (safeGain + safePreamp) / 20).toDouble();
    if (!factor.isFinite) return 1.0;
    // Floor first, peak cap last: clamping to the 0.05 floor
    // after the cap raised a peak-capped factor back above
    // 1/peak (peak 100 capped at 0.01, then floored to 0.05),
    // defeating the clipping prevention the cap exists for.
    factor = factor.clamp(0.05, 1.0);
    final peak = chosenPeak;
    if (peak != null && peak.isFinite && peak > 0) {
      factor = math.min(factor, 1.0 / peak.clamp(0.01, 100));
    }
    return factor;
  }
}

enum ReplayGainMode { off, track, album, smart }

extension ReplayGainModeX on ReplayGainMode {
  String get label => switch (this) {
    ReplayGainMode.off => 'Off',
    ReplayGainMode.track => 'Track',
    ReplayGainMode.album => 'Album',
    ReplayGainMode.smart => 'Smart',
  };
}

/// Parse ReplayGain tags out of raw header bytes. Works across
/// containers because every tagger writes the same keys:
/// ID3v2 TXXX frames (MP3), Vorbis comments (FLAC/OGG/Opus).
/// Null bytes are stripped first so UTF-16 ID3 text (a null
/// between every character) becomes readable too.
ReplayGain parseReplayGain(Uint8List bytes) {
  final cleaned = Uint8List.fromList(bytes.where((b) => b != 0).toList());
  final text = String.fromCharCodes(cleaned);
  double? find(String key) {
    // [+-]? not -?: taggers write explicit-plus gains
    // ("+3.50 dB"), which the old pattern never matched.
    final re = RegExp(
      '$key\\s*[=:]?\\s*([+-]?(?:\\d+(?:\\.\\d+)?|\\.\\d+))',
      caseSensitive: false,
    );
    final m = re.firstMatch(text);
    final v = m == null ? null : double.tryParse(m.group(1)!);
    if (v == null || !v.isFinite) return null;
    // Gains beyond +-60dB / peaks beyond 100 are tag corruption,
    // not loudness data.
    return key.contains('PEAK')
        ? (v > 0 && v <= 100 ? v : null)
        : v.clamp(-60, 60);
  }

  return ReplayGain(
    trackGainDb: find('REPLAYGAIN_TRACK_GAIN'),
    albumGainDb: find('REPLAYGAIN_ALBUM_GAIN'),
    trackPeak: find('REPLAYGAIN_TRACK_PEAK'),
    albumPeak: find('REPLAYGAIN_ALBUM_PEAK'),
  );
}

final _cache = <String, ReplayGain>{};
final _inFlight = <String, Future<ReplayGain>>{};

const _maxRgHeaderBytes = 32 * 1024 * 1024;
const _rgFallbackBytes = 1024 * 1024;

/// Read + parse [path]'s tags. Cached per song id+path, but
/// only on a successful read: a transient failure (scoped
/// storage not yet granted, SD card unmounted, stale path)
/// must not stick for the session — the next play retries.
/// A genuinely untagged file is cached, so it is not re-read
/// on every play.
Future<ReplayGain> replayGainFor(String songId, String path) {
  // Key on id+path: a replaced file at a new path must not
  // inherit the old file's gain from cache.
  final cacheKey = '$songId|$path';
  final hit = _cache[cacheKey];
  if (hit != null) return Future.value(hit);
  final pending = _inFlight[cacheKey];
  if (pending != null) return pending;
  final future = _readReplayGain(cacheKey, path);
  _inFlight[cacheKey] = future;
  return future.whenComplete(() {
    if (identical(_inFlight[cacheKey], future)) {
      _inFlight.remove(cacheKey);
    }
  });
}

Future<ReplayGain> _readReplayGain(String cacheKey, String path) async {
  if (path.isEmpty) return const ReplayGain();
  try {
    final raf = await File(path).open();
    try {
      final bytes = await _readTagBytes(raf);
      if (bytes == null) return const ReplayGain(); // unreadable: retry later
      final result = parseReplayGain(bytes);
      if (_cache.length > 512) _cache.clear();
      _cache[cacheKey] = result;
      return result;
    } finally {
      await raf.close();
    }
  } catch (_) {
    // Unreadable path (scoped storage etc.): no gain this time,
    // full volume, and deliberately NOT cached.
    return const ReplayGain();
  }
}

/// Bytes worth regex-scanning for ReplayGain keys, or null when
/// the file could not be read at all.
///
/// A plain first-MiB read misses tags that sit after large
/// embedded artwork (APIC frame / FLAC PICTURE block), and can
/// false-positive on key-like strings inside image metadata.
/// So for ID3v2 and FLAC, walk the header structure and collect
/// only the text/comment payloads, seeking past artwork without
/// reading it. Anything else (OGG/Opus/unknown, flagged or
/// corrupt headers) keeps the bounded first-MiB scan.
Future<Uint8List?> _readTagBytes(RandomAccessFile raf) async {
  final length = await raf.length();
  if (length <= 0) return null;
  final head = await raf.read(length < 10 ? length : 10);
  if (head.length < 4) return head;
  // ID3v2 (MP3)
  if (head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33) {
    final collected = await _id3TextBytes(raf, head, length);
    if (collected != null) return collected;
  }
  // FLAC
  if (head[0] == 0x66 &&
      head[1] == 0x4C &&
      head[2] == 0x61 &&
      head[3] == 0x43) {
    final collected = await _flacCommentBytes(raf, length);
    if (collected != null) return collected;
  }
  await raf.setPosition(0);
  return raf.read(_rgFallbackBytes);
}

/// TXXX frame bodies of an ID3v2.3/2.4 tag, artwork skipped by
/// seeking. Null = header shape we don't walk (v2.2, flags,
/// corrupt sizes): caller falls back to the bounded scan.
Future<Uint8List?> _id3TextBytes(
  RandomAccessFile raf,
  Uint8List head,
  int fileLength,
) async {
  if (head.length < 10) return null;
  final major = head[3];
  if (major != 3 && major != 4) return null;
  if (head[5] != 0) return null; // unsync/extended/footer shift offsets
  if ((head[6] | head[7] | head[8] | head[9]) & 0x80 != 0) return null;
  final tagSize =
      ((head[6] & 0x7F) << 21) |
      ((head[7] & 0x7F) << 14) |
      ((head[8] & 0x7F) << 7) |
      (head[9] & 0x7F);
  if (tagSize > _maxRgHeaderBytes) return null;
  final end = 10 + tagSize;
  if (end > fileLength) return null; // truncated
  final out = BytesBuilder();
  var pos = 10;
  while (pos + 10 <= end) {
    await raf.setPosition(pos);
    final fh = await raf.read(10);
    if (fh.length < 10) return null;
    final id = String.fromCharCodes(fh.sublist(0, 4));
    if (id.replaceAll('\u0000', '').trim().isEmpty) break; // padding
    if (!RegExp(r'^[A-Z0-9]{4}$').hasMatch(id)) break;
    if (major >= 4 && (fh[4] | fh[5] | fh[6] | fh[7]) & 0x80 != 0) {
      return null; // non-synchsafe v2.4 frame size: corrupt
    }
    final size = major >= 4
        ? ((fh[4] & 0x7F) << 21) |
              ((fh[5] & 0x7F) << 14) |
              ((fh[6] & 0x7F) << 7) |
              (fh[7] & 0x7F)
        : (fh[4] << 24) | (fh[5] << 16) | (fh[6] << 8) | fh[7];
    if (size < 0 || pos + 10 + size > end) return null; // corrupt
    if (id == 'TXXX' && size <= _rgFallbackBytes) {
      // Position is already at the frame body after the header read.
      out.add(await raf.read(size));
      out.addByte(0);
    }
    pos += 10 + size;
  }
  return out.toBytes();
}

/// Vorbis comment block (type 4) of a FLAC file, PICTURE and
/// other blocks skipped by seeking. Null = corrupt/reserved
/// block shape: caller falls back to the bounded scan.
Future<Uint8List?> _flacCommentBytes(
  RandomAccessFile raf,
  int fileLength,
) async {
  var pos = 4;
  for (var blocks = 0; blocks < 64; blocks++) {
    if (pos + 4 > fileLength) return null;
    await raf.setPosition(pos);
    final bh = await raf.read(4);
    if (bh.length < 4) return null;
    final last = (bh[0] & 0x80) != 0;
    final type = bh[0] & 0x7F;
    if (type > 6) return null; // reserved/invalid: corrupt
    final len = (bh[1] << 16) | (bh[2] << 8) | bh[3];
    if (len > _maxRgHeaderBytes || pos + 4 + len > fileLength) return null;
    if (type == 4) {
      if (len > _rgFallbackBytes) return Uint8List(0);
      return raf.read(len); // position is at the block body
    }
    pos += 4 + len;
    if (last) break;
  }
  return Uint8List(0); // valid FLAC, no comment block: no tags
}

/// Equalizer presets as gain curves over normalized band
/// position (0 = lowest band, 1 = highest), interpolated to
/// however many bands the device actually exposes (typically
/// 5 on Android). Values in dB.
const eqPresets = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0],
  'Bass': [7, 5, 2, 0, 0],
  'Vocal': [-2, 1, 5, 4, 1],
  'Rock': [5, 3, -1, 3, 5],
  'Jazz': [4, 2, 0, 2, 4],
  'Classical': [3, 1, -1, 1, 3],
  'Treble': [0, 0, 1, 4, 6],
};

List<double> eqPresetGains(String preset, int bandCount) {
  final curve = eqPresets[preset] ?? eqPresets['Flat']!;
  if (bandCount <= 0) return const [];
  if (bandCount == 1) return [curve.first];
  bandCount = bandCount.clamp(1, 64);
  return List.generate(bandCount, (i) {
    final pos = i / (bandCount - 1) * (curve.length - 1);
    final lo = pos.floor().clamp(0, curve.length - 1);
    final hi = (lo + 1).clamp(0, curve.length - 1);
    final t = pos - lo;
    return curve[lo] * (1 - t) + curve[hi] * t;
  });
}

String fmtFrequency(double hz) {
  if (!hz.isFinite || hz <= 0) return '0Hz';
  return hz >= 1000
      ? '${(hz / 1000).toStringAsFixed(hz >= 10000 ? 0 : 1)}kHz'
      : '${hz.round()}Hz';
}

/// Fit saved EQ gains to the device's band count. A custom curve
/// from another device (different band count) is padded/truncated
/// so the user's shape survives; a named preset is re-derived
/// from its curve at the new resolution.
List<double> fitEqGains(List<double> gains, String preset, int bandCount) {
  if (bandCount <= 0) return const [];
  if (gains.length == bandCount) return List.of(gains);
  if (preset == 'Custom') {
    return List.generate(
      bandCount,
      (i) => i < gains.length && gains[i].isFinite
          ? gains[i].clamp(-15, 15).toDouble()
          : 0.0,
    );
  }
  return eqPresetGains(preset, bandCount);
}
