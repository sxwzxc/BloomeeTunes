import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/liquid_tab_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const destinations = [
    (title: 'Titel', icon: Icons.music_note_rounded, symbol: 'music.note'),
    (
      title: 'Playlists',
      icon: Icons.playlist_play_rounded,
      symbol: 'music.note.list'
    ),
    (title: 'Einstellungen', icon: Icons.settings_rounded, symbol: 'gearshape'),
  ];

  for (final (size, direction, reducedMotion) in [
    (const Size(320, 680), TextDirection.ltr, false),
    (const Size(740, 375), TextDirection.rtl, true),
  ]) {
    testWidgets('Android keeps labels and moves the glass selection at $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      var index = 0;
      await tester.pumpWidget(MaterialApp(
        theme: reducedMotion
            ? AppTheme().lightThemeData
            : AppTheme().defaultThemeData,
        home: Directionality(
          textDirection: direction,
          child: Builder(
              builder: (context) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      disableAnimations: reducedMotion,
                      textScaler: const TextScaler.linear(2),
                    ),
                    child: StatefulBuilder(
                        builder: (context, setState) => Scaffold(
                              bottomNavigationBar: LiquidTabBar(
                                destinations: destinations,
                                selectedIndex: index,
                                enabled: true,
                                onSelected: (value) =>
                                    setState(() => index = value),
                              ),
                            )),
                  )),
        ),
      ));
      await tester.pumpAndSettle();

      final slider = find.byKey(const ValueKey('glass-tab-selection'));
      List<Offset> checkDestinations() => [
            for (final destination in destinations)
              (() {
                final label = find.text(destination.title);
                final target = find.byTooltip(destination.title);
                expect(label.hitTestable(), findsOneWidget);
                expect(find.byIcon(destination.icon), findsOneWidget);
                expect(tester.getSize(target).shortestSide,
                    greaterThanOrEqualTo(48));
                return tester.getCenter(label);
              })(),
          ];
      final labelCenters = checkDestinations();
      final start = tester.getCenter(slider).dx;
      final end = labelCenters.last.dx;
      expect(start, closeTo(labelCenters.first.dx, .5));
      await tester.tap(find.text(destinations.last.title));
      await tester.pump();
      if (reducedMotion) {
        expect(tester.getCenter(slider).dx, closeTo(end, .5));
      } else {
        await tester.pump(const Duration(milliseconds: 90));
        expect(tester.getCenter(slider).dx, inExclusiveRange(start, end));
      }
      await tester.pumpAndSettle();
      expect(index, 2);
      expect(tester.getCenter(slider).dx, closeTo(end, .5));
      expect(checkDestinations(), labelCenters, reason: 'only the lens moves');
      expect(tester.takeException(), isNull);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }
}
