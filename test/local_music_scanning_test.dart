import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/services/local_music_scan_scope.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('an empty saved library does not trigger an unrequested startup scan',
      () async {
    final service = _LocalMusicIndex(autoScan: false);
    final cubit = LocalMusicCubit(service: service);
    addTearDown(cubit.close);

    await cubit.load(atStartup: true);
    expect(cubit.state, isA<LocalMusicLoaded>());
    expect(service.scans, 0);

    await cubit.scan();
    expect(service.scans, 1);
  });

  test('explicit startup opt-in scans once', () async {
    final service = _LocalMusicIndex(autoScan: true);
    final cubit = LocalMusicCubit(service: service);
    addTearDown(cubit.close);

    await cubit.load(atStartup: true);
    expect(cubit.state, isA<LocalMusicLoaded>());
    expect(service.scans, 1);
  });

  test('scan exclusions cover descendants without excluding siblings', () {
    final scope = LocalMusicScanScope(
      included: ['/music', '/music/voice/explicitly-included'],
      excluded: ['/music/voice'],
      paths: p.posix,
    );
    expect(scope.includesFile('/music/voice/explicitly-included/test.mp3'),
        isFalse);
    expect(scope.includesFile('/music/voiceover/test.mp3'), isTrue);
    expect(scope.includesFile('/music-backup/test.mp3'), isFalse);
  });

  test('without include rules, only excluded folders are skipped', () {
    final scope = LocalMusicScanScope(
      included: [],
      excluded: [r'C:\Audio\Recordings'],
      paths: p.windows,
    );
    expect(scope.includesFile(r'c:\audio\RECORDINGS\test.wav'), isFalse);
    expect(scope.includesFile(r'C:\Audio\Recordings 2020\test.wav'), isTrue);
    expect(scope.includesFile(r'D:\Other\test.wav'), isTrue);
  });
}

class _LocalMusicIndex implements LocalMusicService {
  _LocalMusicIndex({required this.autoScan});

  final bool autoScan;
  int scans = 0;

  @override
  Future<bool> getAutoScan() async => autoScan;

  @override
  Future<bool> hasScanPermission() async => true;

  @override
  Future<bool> ensureScanPermission() async => true;

  @override
  Future<List<Track>> getLocalTracks() async => [];

  @override
  Future<List<String>> getFolders() async => [];

  @override
  Future<List<Track>> scanAndPersist() async {
    scans++;
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
