import 'package:echoglass/cue.dart';
import 'package:echoglass/models.dart';
import 'package:echoglass/player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

Song albumFile() => Song(
  id: '42',
  uri: 'content://media/external/audio/media/42',
  path: '/storage/emulated/0/Music/AM/AM.flac',
  title: 'AM',
  artist: 'Arctic Monkeys',
  album: 'AM',
  albumId: 7,
  durationMs: 240000,
  folder: '/storage/emulated/0/Music/AM',
  dateAdded: 1,
);

const sheet = '''
REM GENRE Alternative
REM DATE 2013
PERFORMER "Arctic Monkeys"
TITLE "AM"
FILE "AM.flac" WAVE
  TRACK 01 AUDIO
    TITLE "Do I Wanna Know?"
    INDEX 01 00:00:00
  TRACK 02 AUDIO
    TITLE "R U Mine?"
    PERFORMER "Arctic Monkeys"
    INDEX 00 01:58:00
    INDEX 01 02:00:37
  TRACK 03 AUDIO
    TITLE "One for the Road"
    INDEX 01 03:30:00
''';

void main() {
  test('parses album, tracks, frames at 75fps', () {
    final cue = parseCue(sheet)!;
    expect(cue.fileName, 'AM.flac');
    expect(cue.albumTitle, 'AM');
    expect(cue.genre, 'Alternative');
    expect(cue.year, 2013);
    expect(cue.tracks.length, 3);
    // 2:00 + 37/75s = 120493ms; pregap INDEX 00 ignored.
    expect(cue.tracks[1].startMs, 120493);
  });

  test('expands into virtual tracks with slice durations', () {
    final tracks = expandCue(albumFile(), parseCue(sheet)!)!;
    expect(tracks.map((t) => t.title), [
      'Do I Wanna Know?',
      'R U Mine?',
      'One for the Road',
    ]);
    expect(tracks[0].durationMs, 120493);
    expect(tracks[1].durationMs, 210000 - 120493);
    expect(tracks[2].durationMs, 30000);
    expect(tracks[1].id, '42#cue2');
    expect(tracks[1].isCue, isTrue);
    expect(tracks[1].trackNumber, 2);
    expect(tracks[1].uri, albumFile().uri);
  });

  test('mismatched FILE keeps original song', () {
    final other = sheet.replaceAll('AM.flac', 'Other.flac');
    expect(expandCue(albumFile(), parseCue(other)!), isNull);
  });

  test('malformed sheets rejected', () {
    expect(parseCue(''), isNull);
    expect(
      parseCue('FILE "x.flac" WAVE\n TRACK 01 AUDIO\n INDEX 01 00:00:00'),
      isNull,
    ); // single track
    expect(
      parseCue(
        'FILE "x.flac" WAVE\n'
        ' TRACK 01 AUDIO\n  INDEX 01 01:00:00\n'
        ' TRACK 02 AUDIO\n  INDEX 01 00:30:00\n',
      ),
      isNull, // non-increasing
    );
  });

  test('slice beyond file duration rejected', () {
    final s = Song(
      id: '1',
      uri: 'content://x/1',
      path: '/m/AM.flac',
      title: 'AM',
      artist: 'A',
      album: 'AM',
      albumId: 0,
      durationMs: 60000,
      folder: '/m',
      dateAdded: 0,
    );
    expect(expandCue(s, parseCue(sheet)!), isNull);
  });

  test('cue source clips, plain source does not', () {
    final tracks = expandCue(albumFile(), parseCue(sheet)!)!;
    final src = sourceFor(tracks[1]);
    expect(src, isA<ClippingAudioSource>());
    final clip = src as ClippingAudioSource;
    expect(clip.start, const Duration(milliseconds: 120493));
    expect(clip.end, const Duration(milliseconds: 210000));
    expect(sourceFor(albumFile()), isA<UriAudioSource>());
  });

  test('media item carries art, genre, track number', () {
    final tracks = expandCue(albumFile(), parseCue(sheet)!)!;
    final item = mediaItemFor(tracks[1]);
    expect(item.title, 'R U Mine?');
    expect(item.genre, 'Alternative');
    expect(item.artUri.toString(), 'content://media/external/audio/albumart/7');
    expect(item.extras?['trackNumber'], 2);
    expect(item.duration, tracks[1].duration);
  });
}
