import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/liquid_glass.dart';
import 'package:Bloomee/screens/widgets/more_bottom_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Windows edge-to-edge action sheets keep a lighter glass pass',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme().defaultThemeData,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => const ContextActionSheetSurface(
                      surfaceKey: ValueKey('windows-action-sheet'),
                      edgeToEdgeGlass: true,
                      child: SizedBox(height: 160),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      final glass = find.byType(LiquidGlassSurface);
      expect(glass, findsOneWidget);
      expect(tester.widget<LiquidGlassSurface>(glass).enabled, isFalse);

      await tester.pumpAndSettle();
      expect(tester.widget<LiquidGlassSurface>(glass).enabled, isTrue);
      expect(tester.widget<LiquidGlassSurface>(glass).blurSigma, 8);
      expect(tester.widget<LiquidGlassSurface>(glass).fallbackBlurSigma, 10);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
