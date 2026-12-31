import 'dart:convert';
import 'dart:typed_data';

import 'package:echoglass/tag_edit.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List frame23(String id, List<int> body) {
  final out = BytesBuilder()
    ..add(ascii.encode(id))
    ..add([
      (body.length >> 24) & 0xFF,
      (body.length >> 16) & 0xFF,
      (body.length >> 8) & 0xFF,
      body.length & 0xFF,
      0,
      0,
    ])
    ..add(body);
  return out.toBytes();
}

Uint8List id3File(List<Uint8List> frames, {int major = 3, int flags = 0}) {
  final body = BytesBuilder();
  for (final f in frames) {
    body.add(f);
  }
  body.add(Uint8List(64));
  final b = body.toBytes();
  final out = BytesBuilder()
    ..add(ascii.encode('ID3'))
    ..add([major, 0, flags])
    ..add([
      (b.length >> 21) & 0x7F,
      (b.length >> 14) & 0x7F,
      (b.length >> 7) & 0x7F,
      b.length & 0x7F,
    ])
    ..add(b)
    ..add([0xFF, 0xFB, 1, 2, 3]); // fake audio payload
  return out.toBytes();
}

String asText(Uint8List b) => latin1.decode(b);

void main() {
  group('tag editing (safe copy)', () {
    test('MP3: replaces text, preserves APIC/USLT, offset at audio', () {
      final file = id3File([
        frame23('TIT2', [3, ...utf8.encode('Old Title')]),
        frame23('APIC', [0, 1, 2, 3, 4, 5]),
        frame23('USLT', [
          3,
          ...ascii.encode('eng'),
          0,
          ...utf8.encode('la la'),
        ]),
      ]);
      final h = buildTaggedHeader(
        file,
        const TagEdits(title: 'New Title', artist: 'Someone', year: 2026),
      )!;
      final text = asText(h.bytes);
      expect(text, contains('New Title'));
      expect(text, contains('Someone'));
      expect(text, contains('2026'));
      expect(text, isNot(contains('Old Title')));
      expect(text, contains('APIC'));
      expect(text, contains('USLT'));
      expect(text, contains('la la'));
      // Audio payload starts exactly where the old tag ended.
      expect(file[h.audioOffset], 0xFF);
      expect(file[h.audioOffset + 1], 0xFB);
      // New header is valid ID3v2.4.
      expect(h.bytes.sublist(0, 3), ascii.encode('ID3'));
      expect(h.bytes[3], 4);
    });

    test('MP3 without ID3: prepends tag, offset 0', () {
      final h = buildTaggedHeader(
        Uint8List.fromList([0xFF, 0xFB, 9, 9, 9]),
        const TagEdits(title: 'Fresh'),
      )!;
      expect(h.audioOffset, 0);
      expect(asText(h.bytes), contains('Fresh'));
    });

    test('refuses v2.2, flagged, truncated, corrupt, empty, ogg', () {
      const edits = TagEdits(title: 'X');
      expect(
        buildTaggedHeader(
          id3File([
            frame23('TIT2', [3, 65]),
          ], major: 2),
          edits,
        ),
        isNull,
      );
      expect(
        buildTaggedHeader(
          id3File([
            frame23('TIT2', [3, 65]),
          ], flags: 0x80),
          edits,
        ),
        isNull,
      );
      final truncated = id3File([
        frame23('TIT2', [3, 65]),
      ]).sublist(0, 14);
      expect(buildTaggedHeader(Uint8List.fromList(truncated), edits), isNull);
      expect(
        buildTaggedHeader(Uint8List.fromList(ascii.encode('OggS....')), edits),
        isNull,
      );
      expect(
        buildTaggedHeader(
          Uint8List.fromList([0xFF, 0xFB, 1]),
          const TagEdits(),
        ),
        isNull,
      );
    });

    test('FLAC: replaces comment, keeps streaminfo + ReplayGain', () {
      Uint8List block(int type, List<int> body, {bool last = false}) {
        return Uint8List.fromList([
          (last ? 0x80 : 0) | type,
          (body.length >> 16) & 0xFF,
          (body.length >> 8) & 0xFF,
          body.length & 0xFF,
          ...body,
        ]);
      }

      final comment = BytesBuilder();
      void u32le(int v) => comment.add([
        v & 0xFF,
        (v >> 8) & 0xFF,
        (v >> 16) & 0xFF,
        (v >> 24) & 0xFF,
      ]);
      final vendor = utf8.encode('ref libFLAC');
      u32le(vendor.length);
      comment.add(vendor);
      final comments = ['TITLE=Old', 'REPLAYGAIN_TRACK_GAIN=-3.00 dB'];
      u32le(comments.length);
      for (final c in comments) {
        final b = utf8.encode(c);
        u32le(b.length);
        comment.add(b);
      }
      final streaminfo = List<int>.filled(34, 7);
      final file = BytesBuilder()
        ..add(ascii.encode('fLaC'))
        ..add(block(0, streaminfo))
        ..add(block(4, comment.toBytes()))
        ..add(block(1, List.filled(100, 0), last: true))
        ..add([0xFF, 0xF8, 1, 2]); // frame sync payload
      final bytes = file.toBytes();
      final h = buildTaggedHeader(
        bytes,
        const TagEdits(title: 'New', track: 3),
      )!;
      final text = asText(h.bytes);
      expect(text, contains('TITLE=New'));
      expect(text, contains('TRACKNUMBER=3'));
      expect(text, contains('REPLAYGAIN_TRACK_GAIN=-3.00 dB'));
      expect(text, isNot(contains('TITLE=Old')));
      expect(bytes[h.audioOffset], 0xFF);
      expect(bytes[h.audioOffset + 1], 0xF8);
      // Streaminfo preserved verbatim right after fLaC + block hdr.
      expect(h.bytes.sublist(8, 42), streaminfo);
    });

    test('supported path gate', () {
      expect(tagEditSupportedPath('/m/a.mp3'), isTrue);
      expect(tagEditSupportedPath('/m/a.FLAC'), isTrue);
      expect(tagEditSupportedPath('/m/a.ogg'), isFalse);
      expect(tagEditSupportedPath('/m/a.m4a'), isFalse);
    });

    test('sanitizes newlines, clamps year/track, refuses flags', () {
      final file = id3File([
        frame23('TIT2', [3, ...utf8.encode('Old')]),
      ]);
      final h = buildTaggedHeader(
        file,
        const TagEdits(title: 'A\nB', year: 99999, track: 10000),
      )!;
      final text = asText(h.bytes);
      expect(text, contains('A B'));
      expect(text, isNot(contains('99999')));
      expect(text, isNot(contains('10000')));
      expect(const TagEdits(title: '\n', year: 0).isEmpty, isTrue);
      // Flagged kept frame (v2.3 compression bit) refused.
      final flagged = frame23('APIC', [1, 2, 3]);
      flagged[9] = 0x80;
      expect(
        buildTaggedHeader(id3File([flagged]), const TagEdits(title: 'X')),
        isNull,
      );
      // Non-synchsafe tag size refused.
      final corrupt = id3File([
        frame23('TIT2', [3, 65]),
      ]);
      corrupt[6] = 0x80;
      expect(buildTaggedHeader(corrupt, const TagEdits(title: 'X')), isNull);
    });
  });
}
