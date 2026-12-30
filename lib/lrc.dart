/// Synced lyrics engine: parses LRC (line + enhanced word timestamps),
/// interpolates word and letter timing so every letter can light up in sync.
class LyricWord {
  final String text;
  final Duration start;
  final Duration end;
  const LyricWord(this.text, this.start, this.end);

  /// Start time of letter [i] inside this word (letters share word duration).
  Duration letterStart(int i) {
    if (text.isEmpty) return start;
    final span = end - start;
    return start +
        Duration(microseconds: span.inMicroseconds * i ~/ text.length);
  }

  Duration letterEnd(int i) {
    if (text.isEmpty) return end;
    final span = end - start;
    return start +
        Duration(microseconds: span.inMicroseconds * (i + 1) ~/ text.length);
  }
}

/// Fraction of a letter's own time slice that has elapsed at [pos],
/// 0 before it starts singing, 1 once it is fully sung. Continuous, so
/// a fill sweep driven by it never steps.
double letterFillFraction(Duration pos, Duration start, Duration end) {
  final span = (end - start).inMicroseconds;
  if (span <= 0) return pos >= end ? 1 : 0;
  final f = (pos - start).inMicroseconds / span;
  return f < 0 ? 0 : (f > 1 ? 1 : f);
}

/// How "lit" a letter is at [pos], 0..1, eased with smoothstep over a
/// window that starts a little before the letter's slice and ends a
/// little after it. Neighbouring letters therefore overlap mid-fade and
/// the highlight flows across the word like a wave instead of snapping
/// letter to letter (Maximoff 1.0.1: "smooth like butter").
double letterActivation(Duration pos, Duration start, Duration end) {
  final spanUs = (end - start).inMicroseconds;
  if (spanUs <= 0) return pos >= end ? 1 : 0;
  // Lead/trail scale with the letter's pace, clamped so very fast
  // letters still melt into each other and slow ones don't pre-light
  // half the word.
  var shoulderUs = (spanUs * 0.75).round();
  const minShoulderUs = 45000; // 45ms
  const maxShoulderUs = 110000; // 110ms
  if (shoulderUs < minShoulderUs) shoulderUs = minShoulderUs;
  if (shoulderUs > maxShoulderUs) shoulderUs = maxShoulderUs;
  final t =
      ((pos - start).inMicroseconds + shoulderUs) / (spanUs + 2 * shoulderUs);
  final c = t < 0 ? 0.0 : (t > 1 ? 1.0 : t);
  return c * c * (3 - 2 * c); // smoothstep: zero slope at both ends
}

class LyricLine {
  final Duration start;
  final Duration end;
  final List<LyricWord> words;
  const LyricLine(this.start, this.end, this.words);
  String get text => words.map((w) => w.text).join(' ');
}

class Lyrics {
  final List<LyricLine> lines;
  final bool synced;
  final String source; // demo / sidecar / embedded / picked
  const Lyrics(this.lines, {this.synced = true, this.source = ''});

  int lineIndexAt(Duration pos) {
    var idx = -1;
    for (var i = 0; i < lines.length; i++) {
      if (pos >= lines[i].start) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }
}

Duration? _parseTs(String s) {
  final m = RegExp(r'(\d+):(\d{1,2})(?:[.:](\d{1,3}))?').firstMatch(s);
  if (m == null) return null;
  final min = int.parse(m.group(1)!);
  final sec = int.parse(m.group(2)!);
  var frac = m.group(3) ?? '0';
  frac = frac.padRight(3, '0').substring(0, 3);
  return Duration(minutes: min, seconds: sec, milliseconds: int.parse(frac));
}

/// Parse LRC text. Supports:
///  [mm:ss.xx]line text
///  [mm:ss.xx]<mm:ss.xx>word <mm:ss.xx>word   (enhanced / karaoke)
/// Multiple line timestamps on one line are expanded.
/// Unsynced plain text becomes evenly-spread lines only if [spreadOver] given,
/// otherwise lines get zero timing and synced=false.
Lyrics parseLrc(String raw, {Duration? trackDuration, String source = ''}) {
  final lineTag = RegExp(r'\[(\d+:\d{1,2}(?:[.:]\d{1,3})?)\]');
  final wordTag = RegExp(r'<(\d+:\d{1,2}(?:[.:]\d{1,3})?)>');
  final rawLines = <(Duration, String)>[];
  final plain = <String>[];

  for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
    final tags = lineTag.allMatches(rawLine).toList();
    if (tags.isEmpty) {
      final t = rawLine.trim();
      // skip metadata like [ti:...] [ar:...]
      if (t.isNotEmpty && !RegExp(r'^\[[a-zA-Z#]+:').hasMatch(t)) plain.add(t);
      continue;
    }
    final text = rawLine.replaceAll(lineTag, '').trim();
    for (final tag in tags) {
      final ts = _parseTs(tag.group(1)!);
      if (ts != null) rawLines.add((ts, text));
    }
  }

  if (rawLines.isEmpty) {
    if (plain.isEmpty) return Lyrics(const [], synced: false, source: source);
    // Unsynced lyrics: show as lines, no karaoke timing.
    final lines = plain
        .map(
          (t) => LyricLine(
            Duration.zero,
            Duration.zero,
            t
                .split(RegExp(r'\s+'))
                .map((w) => LyricWord(w, Duration.zero, Duration.zero))
                .toList(),
          ),
        )
        .toList();
    return Lyrics(lines, synced: false, source: source);
  }

  rawLines.sort((a, b) => a.$1.compareTo(b.$1));
  final lines = <LyricLine>[];
  for (var i = 0; i < rawLines.length; i++) {
    final start = rawLines[i].$1;
    final nextStart = i + 1 < rawLines.length
        ? rawLines[i + 1].$1
        : (trackDuration != null && trackDuration > start
              ? trackDuration
              : start + const Duration(seconds: 4));
    // A line's singing usually ends before the next line starts; cap the
    // interpolation window so letters don't crawl across long gaps.
    var end = nextStart;
    final maxSpan = start + const Duration(seconds: 8);
    if (end > maxSpan && i + 1 < rawLines.length) end = maxSpan;
    final text = rawLines[i].$2;
    lines.add(LyricLine(start, end, _wordsFor(text, start, end, wordTag)));
  }
  return Lyrics(lines, synced: true, source: source);
}

List<LyricWord> _wordsFor(
  String text,
  Duration start,
  Duration end,
  RegExp wordTag,
) {
  final matches = wordTag.allMatches(text).toList();
  if (matches.isNotEmpty) {
    // Enhanced karaoke: each <ts> begins a word.
    final words = <LyricWord>[];
    for (var i = 0; i < matches.length; i++) {
      final wStart = _parseTs(matches[i].group(1)!) ?? start;
      final segEnd = i + 1 < matches.length
          ? matches[i + 1].start
          : text.length;
      final wText = text.substring(matches[i].end, segEnd).trim();
      final wEnd = i + 1 < matches.length
          ? (_parseTs(matches[i + 1].group(1)!) ?? end)
          : end;
      if (wText.isNotEmpty) {
        // A segment may still contain spaces; split proportionally.
        words.addAll(_splitProportional(wText, wStart, wEnd));
      }
    }
    if (words.isNotEmpty) return words;
  }
  final clean = text.replaceAll(wordTag, '').trim();
  if (clean.isEmpty) return const [];
  return _splitProportional(clean, start, end);
}

/// Split text into words, sharing [start]..[end] by character weight so
/// longer words get more time — letters then interpolate inside each word.
List<LyricWord> _splitProportional(String text, Duration start, Duration end) {
  final parts = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (parts.isEmpty) return const [];
  final totalWeight = parts.fold<int>(0, (a, w) => a + w.length + 1);
  final spanUs = (end - start).inMicroseconds;
  final words = <LyricWord>[];
  var acc = 0;
  for (final part in parts) {
    final wStart = start + Duration(microseconds: spanUs * acc ~/ totalWeight);
    acc += part.length + 1;
    final wEnd = start + Duration(microseconds: spanUs * acc ~/ totalWeight);
    words.add(LyricWord(part, wStart, wEnd));
  }
  return words;
}

const demoLyricsLrc = '''
[ti:Orbital Demo]
[ar:Orbital]
[00:00.50]Welcome to Orbital tonight
[00:04.50]Every letter lights in time
[00:08.50]Tap a word and jump right there
[00:12.50]Liquid glass is in the air
[00:16.50]Black as midnight, colors pop
[00:20.50]Feel the rhythm, never stop
[00:24.50]Sing along and watch it glow
[00:28.50]Every syllable will flow
[00:32.50]Orbital, your song, your light
''';
