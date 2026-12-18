import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/player_views/viper_audio_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _page(
        {required bool expanded,
        Locale locale = const Locale('zh'),
        ViperAudioSettings settings = ViperAudioSettings.defaults}) =>
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: child!,
      ),
      home: Scaffold(
          body: StatefulBuilder(
        builder: (context, setState) => SingleChildScrollView(
            child: ViperAudioControls(
          settings: settings,
          expanded: expanded,
          onChanged: (next) => setState(() => settings = next),
        )),
      )),
    );

void main() {
  testWidgets('limiter exposes release only in peak and classic modes',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_page(expanded: true));
    await tester.pumpAndSettle();
    final strings = await AppLocalizations.delegate.load(const Locale('zh'));
    await tester.tap(find.descendant(
      of: find.byKey(const Key('audio-viper-limiter')),
      matching: find.byType(BloomeeSwitch),
    ));
    await tester.pumpAndSettle();
    final release = find.byKey(const Key('audio-viper-limiter-limiterRelease'));
    final mode = find.byKey(const Key('audio-viper-limiter-limiterMode'));
    expect(release, findsOneWidget);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    await tester.tap(find.text(strings.viperSoftClip).last);
    await tester.pumpAndSettle();
    expect(release, findsNothing);
    expect(tester.widget<SettingDropdownTile<int>>(mode).value, 1);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ViPER ${strings.viperClassic}').last);
    await tester.pumpAndSettle();
    expect(release, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'older runtimes hide new controls without hiding original effects',
      (tester) async {
    await tester.pumpWidget(_page(expanded: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio-viper-limiter')), findsNothing);
    expect(find.byKey(const Key('audio-viper-ddc')), findsNothing);
    expect(find.byKey(const Key('audio-viper-differential')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('parametric and dynamic EQ controls can expand without overflow',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 620);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final initial = ViperAudioSettings.defaults
        .withEnabled(ViperEffect.dynamicEq, true)
        .withParametricEq(
            ViperAudioSettings.defaults.parametricEq.copyWith(enabled: true));
    await tester.pumpWidget(
        _page(expanded: true, settings: initial, locale: const Locale('de')));
    await tester.pumpAndSettle();
    final band = find.byKey(const Key('audio-viper-dynamicEq-band-0'));
    await tester.ensureVisible(band);
    await tester.pumpAndSettle();
    await tester.tap(band);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio-viper-dynamicEq-eq1Threshold')),
        findsOneWidget);
    final strings = await AppLocalizations.delegate.load(const Locale('de'));
    final add = find.text(strings.viperAddBand);
    await tester.ensureVisible(add);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio-viper-peq-band-0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
