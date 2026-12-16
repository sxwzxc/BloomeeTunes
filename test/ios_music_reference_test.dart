import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('decoded reference contains source relative path and no sandbox path',
      () {
    const ref = IosMusicReference(IosMusicKind.folder, [
      '6A71E19B-F339-4A08-B46C-3F6776EA4BC0',
      'Album + #1',
      '01 % intro.m4a',
    ]);
    final decoded = IosMusicReference.fromMediaId(ref.mediaId)!;
    expect(decoded.kind, IosMusicKind.folder);
    expect(decoded.path, ref.path);
    expect(decoded.source, ref.path.first);
    expect(decoded.isExternal, isTrue);
    expect(MusicHapticsConfig.isLocalUri(ref.uri), isTrue);
  });

  test('invalid source references cannot become managed deletion targets', () {
    for (final raw in [
      'local::bloomee-ios://folder/folder/%2Fetc',
      'local::bloomee-ios://folder/folder/%2e%2e',
      'local::bloomee-ios://managed/hash/Music.mp3',
      'local::bloomee-ios://system/file',
      'local::bloomee-ios://system/42?file=Music.mp3',
      'plugin::bloomee-ios://system/42',
    ]) {
      expect(IosMusicReference.fromMediaId(raw), isNull, reason: raw);
    }
  });
}
