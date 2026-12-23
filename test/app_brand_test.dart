import 'package:Bloomee/core/constants/app_brand.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/about.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  for (final size in [
    const Size(360, 740),
    const Size(740, 360),
    const Size(1400, 900),
  ]) {
    testWidgets('About renders the AsterTune brand at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      PackageInfo.setMockInitialValues(
        appName: AppBrand.name,
        packageName: 'ls.bloomee.musicplayer',
        version: '5.6.3',
        buildNumber: '0',
        buildSignature: '',
      );
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: TextScaler.linear(1.5),
          ),
          child: child!,
        ),
        home: const About(),
      ));
      await tester.pumpAndSettle();

      expect(find.text(AppBrand.name), findsOneWidget);
      expect(find.image(const AssetImage(AppBrand.icon)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
