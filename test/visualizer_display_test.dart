import 'package:Bloomee/services/visualizer_display.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const stage = MethodChannel('ls.bloomee/visualizer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final system = <MethodCall>[];

  setUp(() {
    system.clear();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      system.add(call);
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(stage, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('native insets controller owns both fullscreen and restoration',
      () async {
    final toggles = <bool>[];
    messenger.setMockMethodCallHandler(stage, (call) async {
      expect(call.method, 'fullscreen');
      toggles.add(call.arguments as bool);
      return true;
    });
    await setAndroidStageFullscreen(true);
    await setAndroidStageFullscreen(false);
    expect(toggles, [true, false]);
    expect(system, isEmpty);
  });

  for (final reason in ['old Android', 'detached activity']) {
    test('SystemChrome restores both bars on $reason', () async {
      if (reason == 'old Android') {
        messenger.setMockMethodCallHandler(stage, (_) async => false);
      }
      await setAndroidStageFullscreen(true);
      await setAndroidStageFullscreen(false);
      expect(system.map((call) => call.method), [
        'SystemChrome.setEnabledSystemUIMode',
        'SystemChrome.setEnabledSystemUIOverlays',
        'SystemChrome.setEnabledSystemUIMode',
      ]);
      expect(system.first.arguments, 'SystemUiMode.immersiveSticky');
      expect(system[1].arguments,
          ['SystemUiOverlay.top', 'SystemUiOverlay.bottom']);
      expect(system.last.arguments, 'SystemUiMode.edgeToEdge');
    });
  }
}
