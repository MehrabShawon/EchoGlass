import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:echoglass/replay_gain.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ReplayGain parsing', () {
    test('Vorbis comment style (FLAC/OGG)', () {
      final bytes = Uint8List.fromList(
        utf8.encode(
          'fLaC....REPLAYGAIN_TRACK_GAIN=-7.25 dB'
          'REPLAYGAIN_ALBUM_GAIN=-5.50 dB'
          'REPLAYGAIN_TRACK_PEAK=0.98'
          'REPLAYGAIN_ALBUM_PEAK=1.20',
        ),
      );
      final rg = parseReplayGain(bytes);
      expect(rg.trackGainDb, -7.25);
      expect(rg.albumGainDb, -5.50);
      expect(rg.trackPeak, 0.98);
      expect(rg.albumPeak, 1.20);
    });

    test('ID3 TXXX UTF-16 with nulls between characters', () {
      final text = 'REPLAYGAIN_TRACK_GAIN\x00-3.0 dB';
      final bytes = Uint8List.fromList(
        text.codeUnits.expand((c) => [c, 0]).toList(),
      );
      expect(parseReplayGain(bytes).trackGainDb, -3.0);
    });

    test('no tags means no change', () {
      final rg = parseReplayGain(Uint8List.fromList(utf8.encode('ID3....')));
      expect(rg.hasAny, isFalse);
      expect(rg.volumeFactor(ReplayGainMode.smart, 0), 1.0);
    });

    test('volume factor honours mode, preamp and peak', () {
      const rg = ReplayGain(trackGainDb: -6, albumGainDb: 6, trackPeak: 0.5);
      expect(rg.volumeFactor(ReplayGainMode.track, 0), closeTo(0.501, 0.01));
      // +6dB would double volume; peak 0.5 caps at 2x -> clamp 1.
      expect(rg.volumeFactor(ReplayGainMode.album, 0), 1.0);
      expect(rg.volumeFactor(ReplayGainMode.off, 6), 1.0);
      expect(rg.volumeFactor(ReplayGainMode.smart, 6), closeTo(1.0, 0.01));
    });
  });

  group('ReplayGain edge cases', () {
    test('positive gain with low peak never exceeds 1', () {
      const rg = ReplayGain(trackGainDb: 12, trackPeak: 0.25);
      expect(rg.volumeFactor(ReplayGainMode.track, 6), 1.0);
    });
    test('extreme negative gain floors at 0.05, never silent', () {
      const rg = ReplayGain(trackGainDb: -60);
      expect(rg.volumeFactor(ReplayGainMode.track, -6), 0.05);
    });
    test('album mode without album tag is unchanged', () {
      const rg = ReplayGain(trackGainDb: -6);
      expect(rg.volumeFactor(ReplayGainMode.album, 0), 1.0);
      expect(rg.volumeFactor(ReplayGainMode.smart, 0), closeTo(0.501, 0.01));
    });
    test('lowercase vorbis keys parse', () {
      final bytes = Uint8List.fromList(
        utf8.encode('replaygain_track_gain=-4.5 dB'),
      );
      expect(parseReplayGain(bytes).trackGainDb, -4.5);
    });
    test('explicit-plus gain and peak parse', () {
      final bytes = Uint8List.fromList(
        utf8.encode(
          'REPLAYGAIN_TRACK_GAIN=+3.50 dB'
          'REPLAYGAIN_ALBUM_GAIN=+.5 dB'
          'REPLAYGAIN_TRACK_PEAK=+0.98',
        ),
      );
      final rg = parseReplayGain(bytes);
      expect(rg.trackGainDb, 3.5);
      expect(rg.albumGainDb, 0.5);
      expect(rg.trackPeak, 0.98);
    });
    test('peak cap applies after the volume floor', () {
      // Peak 100 caps at 0.01; flooring to 0.05 after the cap
      // used to raise the factor back above 1/peak.
      const loud = ReplayGain(trackGainDb: 6, trackPeak: 100);
      expect(loud.volumeFactor(ReplayGainMode.track, 0), 0.01);
      const quiet = ReplayGain(trackGainDb: -60, trackPeak: 100);
      expect(quiet.volumeFactor(ReplayGainMode.track, 0), 0.01);
      // Without a peak the floor still keeps playback audible.
      const noPeak = ReplayGain(trackGainDb: -60);
      expect(noPeak.volumeFactor(ReplayGainMode.track, 0), 0.05);
    });
  });

  group('EQ presets', () {
    test('interpolates to device band count', () {
      expect(eqPresetGains('Flat', 5), [0, 0, 0, 0, 0]);
      final bass = eqPresetGains('Bass', 5);
      expect(bass.first, 7);
      expect(bass.last, 0);
      expect(eqPresetGains('Rock', 10).length, 10);
      expect(eqPresetGains('Unknown', 5), [0, 0, 0, 0, 0]);
    });

    test('single and zero band counts are safe', () {
      expect(eqPresetGains('Bass', 1), [7]);
      expect(eqPresetGains('Bass', 0), isEmpty);
    });

    test('frequency labels', () {
      expect(fmtFrequency(60), '60Hz');
      expect(fmtFrequency(1000), '1.0kHz');
      expect(fmtFrequency(14000), '14kHz');
    });
  });

  group('quality pass', () {
    test('ReplayGain fractional gain without leading zero', () {
      final bytes = Uint8List.fromList(
        utf8.encode('REPLAYGAIN_TRACK_GAIN=.5 dB'),
      );
      expect(parseReplayGain(bytes).trackGainDb, 0.5);
    });
    test('fitEqGains preserves custom shape across band counts', () {
      expect(fitEqGains([6, 3, 0], 'Custom', 5), [6, 3, 0, 0, 0]);
      expect(fitEqGains([6, 3, 0, -3, -6], 'Custom', 3), [6, 3, 0]);
      expect(fitEqGains([9, 9], 'Bass', 5).first, 7);
      expect(fitEqGains([1, 2], 'Custom', 0), isEmpty);
    });
  });
  group('album peak', () {
    // Peaks > 1 (inter-sample) so the unity clamp does not mask
    // which peak capped the factor.
    const rg = ReplayGain(
      trackGainDb: 6,
      albumGainDb: 6,
      trackPeak: 1.25,
      albumPeak: 2.0,
    );
    test('album mode caps by album peak, track by track peak', () {
      expect(rg.volumeFactor(ReplayGainMode.album, 0), closeTo(0.5, 0.001));
      expect(rg.volumeFactor(ReplayGainMode.track, 0), closeTo(0.8, 0.001));
      expect(rg.volumeFactor(ReplayGainMode.smart, 0), closeTo(0.8, 0.001));
    });
    test('smart with only album gain caps by album peak', () {
      const albumOnly = ReplayGain(albumGainDb: 6, albumPeak: 2.0);
      expect(
        albumOnly.volumeFactor(ReplayGainMode.smart, 0),
        closeTo(0.5, 0.001),
      );
    });
    test('album gain with only track peak keeps old fallback', () {
      const trackPeakOnly = ReplayGain(albumGainDb: 6, trackPeak: 2.0);
      expect(
        trackPeakOnly.volumeFactor(ReplayGainMode.album, 0),
        closeTo(0.5, 0.001),
      );
    });
    test('invalid album peaks parse to null; peak alone is no change', () {
      for (final v in ['0', '-1', '101']) {
        final bytes = Uint8List.fromList(
          utf8.encode('REPLAYGAIN_ALBUM_PEAK=$v'),
        );
        expect(parseReplayGain(bytes).albumPeak, isNull, reason: v);
      }
      const peakOnly = ReplayGain(albumPeak: 2.0);
      expect(peakOnly.volumeFactor(ReplayGainMode.album, 0), 1.0);
    });
  });

  group('replayGainFor file reading', () {
    late Directory dir;
    var seq = 0;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('orbital-rg-');
    });
    tearDown(() async {
      await dir.delete(recursive: true);
    });
    String nextId() => 'rg-test-${seq++}';

    Uint8List id3({required int major, required List<Uint8List> frames}) {
      final body = BytesBuilder();
      for (final f in frames) {
        body.add(f);
      }
      final b = body.toBytes();
      return (BytesBuilder()
            ..add(ascii.encode('ID3'))
            ..add([major, 0, 0])
            ..add([
              (b.length >> 21) & 0x7F,
              (b.length >> 14) & 0x7F,
              (b.length >> 7) & 0x7F,
              b.length & 0x7F,
            ])
            ..add(b))
          .toBytes();
    }

    Uint8List frame(String id, List<int> body, {required int major}) {
      final size = major >= 4
          ? [
              (body.length >> 21) & 0x7F,
              (body.length >> 14) & 0x7F,
              (body.length >> 7) & 0x7F,
              body.length & 0x7F,
            ]
          : [
              (body.length >> 24) & 0xFF,
              (body.length >> 16) & 0xFF,
              (body.length >> 8) & 0xFF,
              body.length & 0xFF,
            ];
      return (BytesBuilder()
            ..add(ascii.encode(id))
            ..add(size)
            ..add([0, 0])
            ..add(body))
          .toBytes();
    }

    Uint8List txxx(String text, {required int major}) =>
        frame('TXXX', [3, ...utf8.encode(text)], major: major);

    test('MP3 tags after >1MiB APIC are found (v2.4 and v2.3)', () async {
      for (final major in [4, 3]) {
        final artwork = Uint8List(1536 * 1024);
        // Key-like string inside artwork must not win.
        artwork.setRange(
          100,
          100 + 'REPLAYGAIN_TRACK_GAIN=99'.length,
          utf8.encode('REPLAYGAIN_TRACK_GAIN=99'),
        );
        final bytes = id3(
          major: major,
          frames: [
            frame('APIC', artwork, major: major),
            txxx('REPLAYGAIN_TRACK_GAIN\x00-7.25 dB', major: major),
            txxx('REPLAYGAIN_ALBUM_PEAK\x001.10', major: major),
          ],
        );
        final file = File('${dir.path}/big$major.mp3');
        await file.writeAsBytes(bytes);
        final rg = await replayGainFor(nextId(), file.path);
        expect(rg.trackGainDb, -7.25, reason: 'ID3v2.$major');
        expect(rg.albumPeak, 1.10, reason: 'ID3v2.$major');
      }
    });

    test('FLAC comment after >1MiB PICTURE block is found', () async {
      Uint8List block(int type, List<int> body, {bool last = false}) {
        return (BytesBuilder()
              ..add([
                (last ? 0x80 : 0) | type,
                (body.length >> 16) & 0xFF,
                (body.length >> 8) & 0xFF,
                body.length & 0xFF,
              ])
              ..add(body))
            .toBytes();
      }

      List<int> u32le(int v) => [
        v & 0xFF,
        (v >> 8) & 0xFF,
        (v >> 16) & 0xFF,
        (v >> 24) & 0xFF,
      ];
      final comment = 'REPLAYGAIN_TRACK_GAIN=-5.50 dB';
      final commentBody = BytesBuilder()
        ..add(u32le(0)) // vendor
        ..add(u32le(1)) // one comment
        ..add(u32le(comment.length))
        ..add(utf8.encode(comment));
      final bytes = BytesBuilder()
        ..add(ascii.encode('fLaC'))
        ..add(block(0, Uint8List(34))) // STREAMINFO
        ..add(block(6, Uint8List(1536 * 1024))) // PICTURE
        ..add(block(4, commentBody.toBytes(), last: true));
      final file = File('${dir.path}/big.flac');
      await file.writeAsBytes(bytes.toBytes());
      final rg = await replayGainFor(nextId(), file.path);
      expect(rg.trackGainDb, -5.50);
    });

    test('transient failure is not cached; success is', () async {
      final file = File('${dir.path}/later.mp3');
      final id = nextId();
      final missing = await replayGainFor(id, file.path);
      expect(missing.hasAny, isFalse);
      await file.writeAsBytes(
        id3(
          major: 4,
          frames: [txxx('REPLAYGAIN_TRACK_GAIN\x00-3.0 dB', major: 4)],
        ),
      );
      final found = await replayGainFor(id, file.path);
      expect(found.trackGainDb, -3.0, reason: 'failure must retry');
      // Successful read is cached even if the file then vanishes.
      await file.delete();
      final cached = await replayGainFor(id, file.path);
      expect(cached.trackGainDb, -3.0);
    });

    test('genuinely untagged file is cached as no-tags', () async {
      final file = File('${dir.path}/plain.mp3');
      final id = nextId();
      await file.writeAsBytes(id3(major: 4, frames: []));
      expect((await replayGainFor(id, file.path)).hasAny, isFalse);
      await file.writeAsBytes(
        id3(
          major: 4,
          frames: [txxx('REPLAYGAIN_TRACK_GAIN\x00-3.0 dB', major: 4)],
        ),
      );
      expect(
        (await replayGainFor(id, file.path)).hasAny,
        isFalse,
        reason: 'successful no-tags read stays cached',
      );
    });

    test('corrupt oversized ID3 header does not hang or invent gain', () async {
      final file = File('${dir.path}/corrupt.mp3');
      // Tag size claims ~256MiB synchsafe, file is tiny.
      await file.writeAsBytes([
        ...ascii.encode('ID3'),
        4,
        0,
        0,
        0x7F,
        0x7F,
        0x7F,
        0x7F,
        ...utf8.encode('REPLAYGAIN_TRACK_GAIN=-9.0'),
      ]);
      final rg = await replayGainFor(nextId(), file.path);
      // Bounded fallback scan may still see the literal key; the
      // invariant is no crash/hang and a sane value either way.
      expect(rg.trackGainDb == null || rg.trackGainDb == -9.0, isTrue);
    });
  });
}
