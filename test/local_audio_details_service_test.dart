import 'dart:io';

import 'package:Bloomee/plugins/utils/media_id.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/ios_music_library.dart';
import 'package:Bloomee/services/local_audio_details_service.dart';
import 'package:Bloomee/src/rust/api/audio_properties.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mediaId = 'archive::track';
  const wav = AudioFileProperties(
    format: 'WAV',
    codec: 'PCM',
    audioBitrateKbps: 4608,
    sampleRateHz: 96000,
    bitDepth: 24,
    channels: 2,
  );

  Future<File> createFile() async {
    final folder = await Directory.systemTemp.createTemp('audio-details-');
    final file = File(p.join(folder.path, 'Session 07.wav'));
    await file.writeAsBytes([1, 2, 3, 4]);
    addTearDown(() async {
      await file.delete();
      await folder.delete();
    });
    return file;
  }

  void mockIos(Future<Object?> Function(MethodCall) handler) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(IosMusicLibrary.channel, handler);
    addTearDown(() =>
        messenger.setMockMethodCallHandler(IosMusicLibrary.channel, null));
  }

  test('inspects the resolved local file instead of the song ID or URL',
      () async {
    final file = await createFile();
    final service = LocalAudioDetailsService(
      findRecord: (requestedId) async {
        expect(requestedId, mediaId);
        return DownloadDB(
          fileName: p.basename(file.path),
          filePath: file.parent.path,
          lastDownloaded: null,
          mediaId: mediaId,
        );
      },
      readProperties: ({required filePath}) async {
        expect(filePath, file.path);
        return wav;
      },
    );
    final details = (await service.load(mediaId))!;
    expect(details.fileName, 'Session 07.wav');
    expect(details.location, file.path);
    expect(details.sizeBytes, 4);
    expect(details.audio, wav);
  });

  test('an unsupported file retains its name, path and size', () async {
    final file = await createFile();
    final service = LocalAudioDetailsService(
      findRecord: (_) async => DownloadDB(
        fileName: p.basename(file.path),
        filePath: file.parent.path,
        lastDownloaded: null,
        mediaId: mediaId,
      ),
      readProperties: ({required filePath}) async =>
          throw const FormatException('unsupported audio'),
    );
    final details = (await service.load(mediaId))!;
    expect(details.fileName, p.basename(file.path));
    expect(details.location, file.path);
    expect(details.sizeBytes, 4);
    expect(details.audio, isNull);
  });

  test('a legacy Android document retains its exact URI without probing it',
      () async {
    const uri = 'content://provider/document/primary%3AMusic%2Fa.flac';
    final service = LocalAudioDetailsService(
      findRecord: (_) async => DownloadDB(
        fileName: 'a.flac',
        filePath: uri,
        lastDownloaded: null,
        mediaId: mediaId,
      ),
      readProperties: ({required filePath}) async => fail('Not a file path'),
    );
    final details = (await service.load(mediaId))!;
    expect(details.fileName, 'a.flac');
    expect(details.location, uri);
    expect(details.audio, isNull);
  });

  test('the iOS folder lease remains active during inspection and is released',
      () async {
    final file = await createFile();
    const ref = IosMusicReference(
        IosMusicKind.folder, ['folder-id', 'Album', 'Original name.wav']);
    final calls = <String>[];
    mockIos((call) async {
      calls.add(call.method);
      if (call.method == 'acquireMetadata') {
        expect(call.arguments, {'uri': ref.uri.toString()});
        return {'path': file.path, 'token': 'file-lease'};
      }
      expect(call.method, 'releaseAccess');
      expect(call.arguments, {'token': 'file-lease'});
      return null;
    });
    final service = LocalAudioDetailsService(
      findRecord: (_) async => fail('iOS directories have their own resolver'),
      readProperties: ({required filePath}) async {
        expect(filePath, file.path);
        expect(calls, ['acquireMetadata']);
        return wav;
      },
    );

    final details = (await service.load(ref.mediaId))!;
    expect(details.fileName, 'Original name.wav');
    expect(details.location, file.path);
    expect(details.audio, wav);
    expect(calls, ['acquireMetadata', 'releaseAccess']);
  });

  test('an unavailable iOS folder still shows its known file name', () async {
    const ref = IosMusicReference(IosMusicKind.folder, ['folder-id', 'a.flac']);
    mockIos((_) async => throw PlatformException(code: 'no_access'));
    final details = (await const LocalAudioDetailsService().load(ref.mediaId))!;
    expect(details.fileName, 'a.flac');
    expect(details.location, isNull);
    expect(details.audio, isNull);
  });

  test('an opaque iOS music-library address does not invent a file name',
      () async {
    const ref = IosMusicReference(IosMusicKind.system, ['41']);
    mockIos((call) async {
      expect(call.method, 'systemTrackDetails');
      expect(call.arguments, {'uri': ref.uri.toString()});
      return {
        'location': 'ipod-library://item/item.m4a?id=41',
        'codec': 'AAC',
        'audioBitrateKbps': 256,
        'sampleRateHz': 44100,
        'channels': 2,
      };
    });
    final details = (await const LocalAudioDetailsService().load(ref.mediaId))!;
    expect(details.fileName, isNull);
    expect(details.location, 'ipod-library://item/item.m4a?id=41');
    expect(details.audio?.codec, 'AAC');
    expect(details.audio?.audioBitrateKbps, 256);
    expect(details.audio?.bitDepth, isNull);
  });
}
