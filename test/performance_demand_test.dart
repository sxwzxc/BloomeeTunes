import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

void main() {
  test('UI progress shares one source and reconnects from the current engine',
      () async {
    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player, engines: player.engines);
    final firstEngine = player.engine as TestPlayerEngine;
    addTearDown(player.closeStreams);
    addTearDown(cubit.close);
    expect(firstEngine.positions.hasListener, isFalse);

    final a = <ProgressBarStreams>[];
    final b = <ProgressBarStreams>[];
    final first = cubit.progressStreams.listen(a.add);
    final second = cubit.progressStreams.listen(b.add);
    Future<void> drain() => Future<void>.delayed(Duration.zero);
    await drain();
    expect(a.single.position, const Duration(seconds: 31));
    expect(b.single.buffered, const Duration(minutes: 1));
    await first.cancel();
    expect(firstEngine.positions.hasListener, isTrue);

    cubit.setProgressWindowVisible(false);
    await drain();
    expect(firstEngine.positions.hasListener, isFalse);
    final replacement = TestPlayerEngine();
    addTearDown(firstEngine.closeStreams);
    player.engine = replacement;
    player.engines.add(replacement);
    replacement.positions.add(const Duration(seconds: 80));
    await drain();
    expect(replacement.positions.hasListener, isFalse);
    expect(b, hasLength(1));
    expect(cubit.progressSnapshot.position, const Duration(seconds: 80));
    cubit.setProgressWindowVisible(true);
    await drain();
    expect(b, hasLength(2));
    expect(b.last.position, const Duration(seconds: 80));
    await second.cancel();
    await drain();
    expect(replacement.positions.hasListener, isFalse);
  });

  test('local artwork coalesces aliases without opening files', () {
    final primary = Uri.file('/test/covers/missing.png').toString();
    final alias = Uri.file('/test/covers/other/../missing.png').toString();
    expect(localArtworkProviders(primary, alias), hasLength(1));
    expect(localArtworkProviders('file://remote/cover.png', 'https://a/b'),
        isEmpty);
    expect(localArtworkProviders('', primary), hasLength(1));
  });
}
