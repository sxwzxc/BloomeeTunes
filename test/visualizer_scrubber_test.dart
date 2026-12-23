import 'dart:ui' show SemanticsAction;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/player_progress_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

void main() {
  testWidgets('stage time bar has incremental seek actions and a keyboard stop',
      (tester) async {
    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    addTearDown(() async {
      await cubit.close();
      await player.closeStreams();
    });
    await tester.pumpWidget(BlocProvider.value(
      value: cubit,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: PlayerProgressBar(stage: true)),
      ),
    ));
    await tester.pumpAndSettle();
    final bar = find.byType(Slider);
    expect(tester.getSize(bar).height, greaterThanOrEqualTo(48));
    final seek = find.semantics.byValue('0:31 / 3:00');
    final data = seek.evaluate().single.getSemanticsData();
    expect(data.label, 'Time bar');
    expect(data.hasAction(SemanticsAction.increase), isTrue);
    expect(data.hasAction(SemanticsAction.decrease), isTrue);
    expect(data.hasAction(SemanticsAction.tap), isFalse);
    tester.semantics.increase(seek);
    await tester.pumpAndSettle();
    final increased = player.lastSeek!;
    expect(increased, greaterThan(const Duration(seconds: 31)));
    expect(increased, lessThan(const Duration(seconds: 90)));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(player.lastSeek!, lessThan(increased));
    final previous = player.lastSeek;
    final drag = await tester.startGesture(tester.getCenter(bar));
    await drag.moveBy(const Offset(100, 0));
    await tester.pump();
    expect(player.lastSeek, previous);
    await drag.up();
    await tester.pumpAndSettle();
    expect(player.lastSeek!, greaterThan(const Duration(seconds: 90)));

    final committed = player.lastSeek;
    final cancelled = await tester.startGesture(tester.getCenter(bar));
    await cancelled.moveBy(const Offset(-120, 0));
    await cancelled.cancel();
    await tester.pumpAndSettle();
    expect(player.lastSeek, committed);

    final stale = await tester.startGesture(tester.getCenter(bar));
    await stale.moveBy(const Offset(-140, 0));
    player.setCurrentTrack(player.currentTrackInfo); // New play, same track id.
    await tester.pump();
    await stale.up();
    await tester.pumpAndSettle();
    expect(player.lastSeek, committed);
  });
}
