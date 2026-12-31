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
    i = i.clamp(0, text.length);
    final span = end - start;
    return start +
        Duration(microseconds: span.inMicroseconds * i ~/ text.length);
  }

  Duration letterEnd(int i) {
    if (text.isEmpty) return end;
    i = i.clamp(-1, text.length - 1);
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
/// letter to letter (Maximoff 1.0.2: "smooth like butter").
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

  /// Same lyrics shifted earlier by [by] (CUE slice: whole-file
  /// lyrics compared against slice position). Lines ending
  /// before zero are dropped; times clamp at zero. When
  /// [sliceDuration] is given, lines starting at/after the
  /// slice end (the next CUE track's lyrics) are dropped and
  /// a crossing line is clamped to the slice end (Pass 17).
  Lyrics shiftedBy(Duration by, {Duration? sliceDuration}) {
    if ((by <= Duration.zero && sliceDuration == null) || !synced) {
      return this;
    }
    Duration shift(Duration d) {
      var v = d > by ? d - by : Duration.zero;
      if (sliceDuration != null && v > sliceDuration) v = sliceDuration;
      return v;
    }

    return Lyrics(
      [
        for (final line in lines)
          if (line.end > by &&
              (sliceDuration == null || line.start < by + sliceDuration))
            LyricLine(shift(line.start), shift(line.end), [
              for (final w in line.words)
                LyricWord(w.text, shift(w.start), shift(w.end)),
            ]),
      ],
      synced: synced,
      source: source,
    );
  }

  int lineIndexAt(Duration pos) {
    // Binary search: called per frame, lyrics can be thousands
    // of lines (audiobooks / long mixes).
    var lo = 0;
    var hi = lines.length - 1;
    var idx = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (pos >= lines[mid].start) {
        idx = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return idx;
  }
}

Duration? _parseTs(String s) {
  // h:mm:ss.frac (long mixes / audiobooks). The fraction is
  // required: a bare 1:02:03 keeps its established mm:ss:cs
  // reading instead of silently becoming an hour.
  final h = RegExp(r'^(\d{1,4}):(\d{1,2}):(\d{1,2})[.:](\d{1,3})$')
      .firstMatch(s);
  if (h != null) {
    final hours = int.tryParse(h.group(1)!) ?? -1;
    final mins = int.tryParse(h.group(2)!) ?? -1;
    final secs = int.tryParse(h.group(3)!) ?? -1;
    if (hours < 0 || hours * 60 + mins > 100000) return null;
    final ms = int.tryParse(h.group(4)!.padRight(3, '0')) ?? 0;
    return Duration(
      hours: hours,
      minutes: mins,
      seconds: secs,
      milliseconds: ms,
    );
  }
  final m = RegExp(r'(\d{1,7}):(\d{1,3})(?:[.:](\d{1,3}))?').firstMatch(s);
  if (m == null) return null;
  // tryParse + bounds: a hostile timestamp must not throw
  // (int.parse overflow) or create absurd durations.
  final min = int.tryParse(m.group(1)!);
  final sec = int.tryParse(m.group(2)!);
  if (min == null || sec == null || min > 100000) return null;
  var frac = m.group(3) ?? '0';
  frac = frac.padRight(3, '0').substring(0, 3);
  final ms = int.tryParse(frac) ?? 0;
  // Seconds >= 60 normalize into minutes (some taggers emit them).
  return Duration(seconds: min * 60 + sec, milliseconds: ms);
}

/// Parse LRC text. Supports:
///  [mm:ss.xx]line text
///  [mm:ss.xx]<mm:ss.xx>word <mm:ss.xx>word   (enhanced / karaoke)
/// Multiple line timestamps on one line are expanded.
/// Unsynced plain text becomes evenly-spread lines only if [spreadOver] given,
/// otherwise lines get zero timing and synced=false.
Lyrics parseLrc(String rawIn, {Duration? trackDuration, String source = ''}) {
  var raw = rawIn.replaceFirst('\uFEFF', '');
  // [offset:+/-ms] shifts all timestamps (positive = lyrics earlier
  // in most players' convention: subtract offset from line times).
  var offsetMs = 0;
  final off = RegExp(
    r'\[offset:\s*([+-]?\d+)\s*\]',
    caseSensitive: false,
  ).firstMatch(raw);
  if (off != null) {
    offsetMs = (int.tryParse(off.group(1)!) ?? 0).clamp(-3600000, 3600000);
  }
  final lineTag = RegExp(r'\[(\d+:\d{1,2}(?::\d{1,2})?(?:[.:]\d{1,3})?)\]');
  final wordTag = RegExp(r'<(\d+:\d{1,2}(?::\d{1,2})?(?:[.:]\d{1,3})?)>');
  final rawLines = <(Duration, String)>[];
  final plain = <String>[];

  for (final rawLine in raw.split(RegExp(r'\r\n|\r|\n'))) {
    final tags = lineTag.allMatches(rawLine).toList();
    if (tags.isEmpty) {
      final t = rawLine.trim();
      // skip metadata like [ti:...] [ar:...]
      if (t.isNotEmpty &&
          plain.length < 50000 &&
          !RegExp(r'^\[[a-zA-Z#]+:').hasMatch(t)) {
        plain.add(t);
      }
      continue;
    }
    final text = rawLine.replaceAll(lineTag, '').trim();
    for (final tag in tags) {
      final ts = _parseTs(tag.group(1)!);
      if (ts != null) {
        final shifted = ts - Duration(milliseconds: offsetMs);
        if (rawLines.length < 50000) {
          rawLines.add((
            shifted < Duration.zero ? Duration.zero : shifted,
            text,
          ));
        }
      }
    }
  }

  // Global word budget: repeat timestamps x a long line (or a
  // plain-text flood) must not expand a few KB of input into
  // millions of word objects. Lines past the budget keep their
  // timing and simply carry no words.
  final budget = _WordBudget();
  if (rawLines.isEmpty) {
    if (plain.isEmpty) return Lyrics(const [], synced: false, source: source);
    // Unsynced lyrics: show as lines, no karaoke timing.
    final lines = plain
        .map(
          (t) => LyricLine(
            Duration.zero,
            Duration.zero,
            _splitProportional(t, Duration.zero, Duration.zero, budget),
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
    lines.add(
      LyricLine(
        start,
        end,
        _wordsFor(text, start, end, wordTag, offsetMs, budget),
      ),
    );
  }
  return Lyrics(lines, synced: true, source: source);
}

/// Remaining word objects this parse may still create.
class _WordBudget {
  int left = 250000;
}

List<LyricWord> _wordsFor(
  String text,
  Duration start,
  Duration end,
  RegExp wordTag,
  int offsetMs,
  _WordBudget budget,
) {
  if (budget.left <= 0) return const [];
  Duration shifted(Duration d) {
    final v = d - Duration(milliseconds: offsetMs);
    return v < Duration.zero ? Duration.zero : v;
  }

  final matches = wordTag.allMatches(text).toList();
  if (matches.isNotEmpty) {
    // Enhanced karaoke: each <ts> begins a word. Word tags get
    // the same [offset:] shift as line tags — without it the
    // offset clamps every word to the line edges.
    final words = <LyricWord>[];
    // Text before the first word tag is sung too; it used to
    // be silently dropped.
    final lead = text.substring(0, matches.first.start).trim();
    if (lead.isNotEmpty) {
      final firstStart = shifted(_parseTs(matches.first.group(1)!) ?? start);
      final leadEnd = firstStart < start
          ? start
          : (firstStart > end ? end : firstStart);
      words.addAll(_splitProportional(lead, start, leadEnd, budget));
    }
    for (var i = 0; i < matches.length && words.length < 2000; i++) {
      final wStart = shifted(_parseTs(matches[i].group(1)!) ?? start);
      final segEnd = i + 1 < matches.length
          ? matches[i + 1].start
          : text.length;
      final wText = text.substring(matches[i].end, segEnd).trim();
      final wEnd = i + 1 < matches.length
          ? shifted(_parseTs(matches[i + 1].group(1)!) ?? end)
          : end;
      if (wText.isNotEmpty) {
        // Clamp hostile/out-of-order word tags into the line so
        // karaoke timing can never run backwards.
        final cs = wStart < start ? start : (wStart > end ? end : wStart);
        final ce = wEnd < cs ? cs : (wEnd > end ? end : wEnd);
        words.addAll(_splitProportional(wText, cs, ce, budget));
      }
    }
    if (words.isNotEmpty) {
      // Authored order is display order; out-of-order tags
      // clamp timing, they don't reshuffle the lyric.
      return words.length > 2000 ? words.sublist(0, 2000) : words;
    }
  }
  final clean = text.replaceAll(wordTag, '').trim();
  if (clean.isEmpty) return const [];
  return _splitProportional(clean, start, end, budget);
}

String _capWord(String w) {
  if (w.length <= 200) return w;
  var end = 200;
  final unit = w.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end--;
  return w.substring(0, end);
}

/// Split text into words, sharing [start]..[end] by character weight so
/// longer words get more time — letters then interpolate inside each word.
List<LyricWord> _splitProportional(
  String text,
  Duration start,
  Duration end,
  _WordBudget budget,
) {
  if (budget.left <= 0) return const [];
  // Per-line cap: a real lyric line is far under 2000 words;
  // past that it is a flood, and letter rendering is per word.
  final cap = budget.left < 2000 ? budget.left : 2000;
  final parts = text
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .take(cap)
      // One giant token must not become a giant letter span.
      .map(_capWord)
      .toList();
  if (parts.isEmpty) return const [];
  budget.left -= parts.length;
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
