import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_cover_aperture.dart';
import 'package:Bloomee/screens/widgets/visualizer/visualizer_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/player_test_fixture.dart';

void main() {
  const surface = VisualSurface.player;
  const minimumCover = {
    VisualStyle.retro: .82,
    VisualStyle.halo: .54,
    VisualStyle.aurora: .88,
    VisualStyle.warp: .79,
    VisualStyle.kaleidoscope: .48,
    VisualStyle.plasma: .88,
  };
  final effects = find.byWidgetPredicate(
      (widget) => widget is CustomPaint && widget.painter is VisualizerPainter);

  for (final (size, reduced, preview) in [
    (const Size(375, 440), false, false),
    (const Size(480, 236), true, false),
    (const Size(640, 520), false, true),
  ]) {
    testWidgets('cover stays under the effects at $size, preview=$preview',
        (tester) async {
      final player = TestMusicPlayer();
      final playback = BloomeePlayerCubit(player);
      final settings = VisualizerCubit(null);
      final cover = find.byType(PlayerCover);
      addTearDown(() async {
        await settings.close();
        await playback.close();
        await player.closeStreams();
      });

      void select(VisualStyle style,
          {PlayerVisualMode mode = PlayerVisualMode.both}) {
        settings.update(surface,
            settings.state[surface].copyWith(style: style, playerMode: mode));
      }

      select(VisualStyle.retro);
      await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider.value(value: playback),
          BlocProvider.value(value: settings),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Center(
              child: SizedBox.fromSize(
                size: size,
                child: MusicVisualizer(
                  surface: surface,
                  preview: preview,
                  edgeToEdge: !preview,
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      void checkOverlay(VisualStyle style) {
        final aperture = VisualizerCoverAperture.forStyle(style);
        final scene =
            find.ancestor(of: cover, matching: find.byType(Stack)).first;
        final layers = tester.widget<Stack>(scene).children;
        final effectLayer =
            aperture == null ? layers.last : layers[layers.length - 2];
        final effect =
            effectLayer is ShaderMask ? effectLayer.child : effectLayer;
        expect(effectLayer is ShaderMask, !preview);
        expect(effect, reduced ? isA<CustomPaint>() : isA<AnimatedSwitcher>());
        expect(cover, findsOneWidget);
        expect(tester.widget<PlayerCover>(cover).fit,
            aperture == null ? BoxFit.contain : BoxFit.cover);
        expect(find.ancestor(of: cover, matching: find.byType(ShaderMask)),
            findsNothing);
        if (aperture == null) {
          final clip = tester.widget<ClipRRect>(
              find.ancestor(of: cover, matching: find.byType(ClipRRect)));
          expect(clip.borderRadius, BorderRadius.circular(20));
        } else {
          final clip = tester.widget<ClipPath>(
              find.ancestor(of: cover, matching: find.byType(ClipPath)));
          final artwork = tester.getRect(cover);
          final outline = clip.clipper!.getClip(artwork.size);
          expect(outline.contains(artwork.size.center(Offset.zero)), isTrue);
          expect(outline.contains(const Offset(2, 2)), isFalse);
          final scene = tester.getRect(find.byType(MusicVisualizer));
          final opening = aperture.boundsFor(scene);
          expect(artwork.center.dx, closeTo(opening.center.dx, .01));
          expect(artwork.center.dy, closeTo(opening.center.dy, .01));
          expect(artwork.width, closeTo(opening.width, .01));
        }
        for (final element in effects.evaluate()) {
          final painter =
              (element.widget as CustomPaint).painter! as VisualizerPainter;
          expect(painter.transparentBackground, isTrue);
          expect(tester.getSize(find.byWidget(element.widget)), size);
        }
      }

      for (final style in VisualStyle.values) {
        select(style);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        checkOverlay(style);
        if (!reduced && style != VisualStyle.retro) {
          expect(effects, findsNWidgets(2), reason: style.name);
        }
        final artwork = tester.getRect(cover);
        final container = tester.getRect(find.byType(MusicVisualizer));
        expect(container.contains(artwork.topLeft), isTrue);
        expect(container.contains(artwork.bottomRight), isTrue);
        expect(artwork.width, closeTo(artwork.height, .001));
        if (minimumCover[style] case final fraction?) {
          expect(artwork.width, greaterThan(size.shortestSide * fraction),
              reason: style.name);
        }
        await tester.pumpAndSettle();
      }

      select(VisualStyle.plasma, mode: PlayerVisualMode.visualizer);
      await tester.pumpAndSettle();
      expect(cover, findsNothing);
      final painter =
          tester.widget<CustomPaint>(effects).painter! as VisualizerPainter;
      expect(painter.transparentBackground, !preview);
      select(VisualStyle.plasma);
      // Let the provider and media stream rebuild, but inspect the scene
      // before an outgoing 320 ms transition could finish on its own.
      for (var frame = 0; frame < 4 && cover.evaluate().isEmpty; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(cover, findsOneWidget);
      expect(effects, findsOneWidget);
      checkOverlay(VisualStyle.plasma);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
