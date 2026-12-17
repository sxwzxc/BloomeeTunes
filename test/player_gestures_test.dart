import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/screen/player_views/fullscreen_lyrics_view.dart';
import 'package:Bloomee/screens/widgets/volume_slider.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:responsive_framework/responsive_framework.dart';

import 'support/player_test_fixture.dart';

class _Lyrics extends Cubit<LyricsState> implements LyricsCubit {
  _Lyrics(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<TestPlayerEngine> mount(WidgetTester tester, Size size) async {
    final player = TestMusicPlayer();
    final cubit = BloomeePlayerCubit(player);
    final mini = MiniPlayerCubit(playerCubit: cubit);
    final overlay = PlayerOverlayCubit();
    final lyrics = _Lyrics(LyricsNoPlugin(player.currentTrackInfo));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await lyrics.close();
      await overlay.close();
      await mini.close();
      await cubit.close();
      await player.closeStreams();
    });

    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider.value(value: cubit),
        BlocProvider.value(value: mini),
        BlocProvider.value(value: overlay),
        BlocProvider<LyricsCubit>.value(value: lyrics),
      ],
      child: MaterialApp(
        theme: AppTheme().defaultThemeData,
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => ResponsiveBreakpoints.builder(
          child: child!,
          breakpoints: const [
            Breakpoint(start: 0, end: 800, name: TABLET),
            Breakpoint(start: 801, end: double.infinity, name: DESKTOP),
          ],
        ),
        home: const AudioPlayerView(),
      ),
    ));
    await tester.pumpAndSettle();
    return player.engine as TestPlayerEngine;
  }

  final artwork = find.descendant(
    of: find.byType(PlayerArtwork),
    matching: find.byType(AspectRatio),
  );
  final volumeSlider = find.descendant(
    of: find.byType(PlayerVolumeEdge),
    matching: find.byType(Slider),
  );
  final lyricsPage = find.byType(FullscreenLyricsView);

  for (final size in [const Size(360, 800), const Size(740, 400)]) {
    testWidgets('artwork tap and either swipe open lyrics at $size',
        (tester) async {
      final engine = await mount(tester, size);
      for (final swipe in [0.0, -90.0, 90.0]) {
        if (swipe == 0) {
          await tester.tap(artwork);
        } else {
          await tester.drag(artwork, Offset(swipe, 0));
        }
        await tester.pumpAndSettle();
        expect(lyricsPage, findsOneWidget);
        expect(engine.volume, 0.7);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(lyricsPage, findsNothing);
        expect(artwork.hitTestable(), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('volume requires a vertical drag from the right edge at $size',
        (tester) async {
      final engine = await mount(tester, size);
      final edge = Offset(size.width - 6, size.height / 2);
      expect(volumeSlider.hitTestable(), findsNothing);
      await tester.tapAt(edge);
      await tester.dragFrom(edge, const Offset(-90, 0));
      await tester.drag(artwork, const Offset(0, -80));
      await tester.drag(artwork, const Offset(27, 0));
      await tester.sendEventToBinding(PointerScrollEvent(
        position: tester.getCenter(artwork),
        scrollDelta: const Offset(0, -100),
      ));
      await tester.dragFrom(edge - const Offset(15, 0), const Offset(15, -55));
      await tester.pumpAndSettle();
      expect(lyricsPage, findsNothing);
      expect(volumeSlider.hitTestable(), findsNothing);
      expect(engine.volume, 0.7);

      final gesture = await tester.startGesture(edge);
      await gesture.moveBy(const Offset(0, -40));
      await tester.pumpAndSettle();
      expect(volumeSlider.hitTestable(), findsOneWidget);
      expect(engine.volume, closeTo(0.9, 0.001));
      await tester.pump(const Duration(seconds: 4));
      expect(volumeSlider.hitTestable(), findsOneWidget);
      await gesture.up();

      await tester.dragFrom(edge, const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(engine.volume, closeTo(0.6, 0.001));
      await tester.tapAt(tester.getCenter(volumeSlider));
      await tester.pumpAndSettle();
      expect(engine.volume, closeTo(0.5, 0.05));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(volumeSlider.hitTestable(), findsNothing);
      expect(lyricsPage, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
