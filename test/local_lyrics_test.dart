import 'dart:async';
import 'dart:io';

import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/lyrics_models.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/lyrics_dao.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/global_db.dart';
import 'package:Bloomee/services/local_lyrics_service.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/src/rust/api/plugin/models.dart'
    show Track, Artwork, ImageLayout;
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:path/path.dart' as p;

import 'support/player_test_fixture.dart';

class _Cache extends LyricsDAO {
  _Cache() : super(Completer<Isar>().future);
  @override
  Future<Lyrics?> getLyrics(String mediaID) async => null;
}

class _Settings extends SettingsDAO {
  _Settings() : super(Completer<Isar>().future);
  @override
  Future<String?> getSettingStr(String key, {String? defaultValue}) async =>
      defaultValue;
}

class _Downloads implements DownloadDAO {
  _Downloads(this.record);

  final DownloadDB? record;

  @override
  Future<DownloadDB?> getDownloadRecord(String mediaId) async =>
      record?.mediaId == mediaId ? record : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const track = Track(
      id: 'current',
      title: 'Diagnostic song',
      artists: [],
      thumbnail: Artwork(url: '', layout: ImageLayout.square),
      isExplicit: false);

  LyricsCubit setup({bool online = false, DownloadDB? file}) {
    final player = TestMusicPlayer();
    final playerCubit = BloomeePlayerCubit(player);
    final cubit = LyricsCubit(playerCubit,
        lyricsDao: _Cache(),
        settingsDao: _Settings(),
        pluginService: PluginService(),
        allowOnlineLookup: online,
        loadLocalLyrics: LocalLyricsService(_Downloads(file)).load);
    addTearDown(() async {
      await cubit.close();
      await playerCubit.close();
      await player.closeStreams();
    });
    return cubit;
  }

  test('local playback without cached lyrics finishes the lookup', () async {
    final cubit = setup();
    await cubit.getLyrics(track);
    expect(cubit.state,
        isA<LyricsError>().having((s) => s.track.id, 'id', track.id));
    expect(cubit.state, isNot(isA<LyricsNoPlugin>()));
  });

  test('an unavailable online plugin also finishes the lookup', () async {
    final cubit = setup(online: true);
    await cubit.getLyrics(track);
    expect(cubit.state, isA<LyricsNoPlugin>());
  });

  for (final (extension, text, start) in [
    ('.lrc', '\uFEFF[ar:Example]\r\n[00:03.25]First line\r\n', 3250),
    ('.LRC', 'First line', null),
  ]) {
    test('offline lyrics loads $extension for the current track', () async {
      final folder = await Directory.systemTemp.createTemp('local-lyrics-');
      final sidecar = File(p.join(folder.path, 'Demo track$extension'));
      addTearDown(() async {
        if (await sidecar.exists()) await sidecar.delete();
        await folder.delete();
      });
      await sidecar.writeAsString(text);
      final cubit = setup(
          file: DownloadDB(
              mediaId: track.id,
              fileName: 'Demo track.mp3',
              filePath: folder.path,
              lastDownloaded: null));

      await cubit.getLyrics(track);
      expect(cubit.state, isA<LyricsLoaded>());
      expect(cubit.state.lyrics.mediaID, track.id);
      expect(cubit.state.lyrics.provider, LyricsProvider.local);
      expect(cubit.state.lyrics.lyricsPlain, 'First line');
      expect(
          cubit.state.lyrics.parsedLyrics?.lyrics.single.start.inMilliseconds,
          start);
    });
  }
}
