import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:Bloomee/screens/widgets/liquid_tab_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const destinations = [
    (
      title: 'Titel',
      icon: Icons.music_note_outlined,
      selectedIcon: Icons.music_note_rounded
    ),
    (
      title: 'Playlists',
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music_rounded,
    ),
    (
      title: 'Einstellungen',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_rounded
    ),
  ];
  final shortDestinations = [
    for (final (index, item) in destinations.indexed)
      (
        title: const ['Songs', 'Library', 'Settings'][index],
        icon: item.icon,
        selectedIcon: item.selectedIcon,
      ),
  ];

  for (final (mode, bottomInset) in [
    (ThemeMode.light, 34.0),
    (ThemeMode.dark, 0.0),
  ]) {
    testWidgets('$mode tabs are compact and stay above the system inset',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      tester.view.padding = FakeViewPadding(bottom: bottomInset);
      tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme().lightThemeData,
        darkTheme: AppTheme().defaultThemeData,
        themeMode: mode,
        home: Scaffold(
          bottomNavigationBar: LiquidTabBar(
            destinations: shortDestinations,
            selectedIndex: 0,
            enabled: true,
            onSelected: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final bar = tester.getRect(find.byType(LiquidTabBar));
      expect(bar.bottom, 812);
      expect(bar.height - bottomInset, inInclusiveRange(52, 54));
      for (final item in shortDestinations) {
        final bounds = tester.getRect(find.byTooltip(item.title));
        expect(bounds.bottom, bar.bottom - bottomInset);
        expect(bounds.size.shortestSide, greaterThanOrEqualTo(48));
      }
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (size, direction, reducedMotion) in [
    (const Size(320, 680), TextDirection.ltr, false),
    (const Size(740, 375), TextDirection.rtl, true),
  ]) {
    testWidgets('Tabs keep stable targets and identify the selection at $size',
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

      final dot = find.byKey(const ValueKey('navigation-selection-dot'));
      List<Offset> checkDestinations() => [
            for (final destination in destinations)
              (() {
                final label = find.text(destination.title);
                final target = find.byTooltip(destination.title);
                expect(label.hitTestable(), findsOneWidget);
                final selected = destinations[index] == destination;
                expect(
                    find.byIcon(
                        selected ? destination.selectedIcon : destination.icon),
                    findsOneWidget);
                expect(tester.getSize(target).shortestSide,
                    greaterThanOrEqualTo(48));
                return tester.getCenter(label);
              })(),
          ];
      final labelCenters = checkDestinations();
      if (reducedMotion) {
        expect(tester.getSize(dot), const Size.square(4));
        expect(tester.getCenter(dot).dx, closeTo(labelCenters.first.dx, .5));
      } else {
        expect(dot, findsNothing);
        final icon =
            tester.widget<Icon>(find.byIcon(destinations.first.selectedIcon));
        expect(icon.color, AsterTuneTheme.twilightNebula.colors.primary);
        expect(icon.shadows, isNotEmpty);
      }
      await tester.tap(find.text(destinations.last.title));
      await tester.pumpAndSettle();
      expect(index, 2);
      if (reducedMotion) {
        expect(tester.getCenter(dot).dx, closeTo(labelCenters.last.dx, .5));
      }
      expect(checkDestinations(), labelCenters,
          reason: 'selection must not move the labels');
      expect(tester.takeException(), isNull);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }

  testWidgets('Android scrolling keeps a translucent lightweight surface',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme().defaultThemeData,
      home: Scaffold(
        bottomNavigationBar: LiquidTabBar(
          destinations: destinations,
          selectedIndex: 0,
          enabled: true,
          blur: false,
          onSelected: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final panel = tester.widget<AsterTuneGlassPanel>(find.byType(AsterTuneGlassPanel));
    expect(panel.lightweight, isTrue);
    expect(panel.solid, isFalse);
    expect(find.byType(BackdropFilter), findsNothing);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('Keyboard navigation works with an opaque high-contrast bar',
      (tester) async {
    final theme = AppTheme().defaultThemeData;
    int? selected;
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(highContrast: true),
        child: child!,
      ),
      home: Scaffold(
        bottomNavigationBar: LiquidTabBar(
          destinations: destinations,
          selectedIndex: 0,
          onSelected: (index) => selected = index,
          enabled: true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, 1);
    final button = tester.widget<TextButton>(
        find.widgetWithText(TextButton, destinations[1].title));
    expect(button.style!.side!.resolve({WidgetState.focused}),
        BorderSide(color: theme.colorScheme.primary, width: 2));
    expect(tester.takeException(), isNull);
  });
}
