import 'package:flutter/services.dart';

/// Flutter's legacy immersive flags alone cannot hide both system bars when
/// edge-to-edge is enforced (target API 36). Older Android uses SystemChrome.
Future<void> setAndroidStageFullscreen(bool fullscreen) async {
  const channel = MethodChannel('ls.bloomee/visualizer');
  try {
    if (await channel.invokeMethod<bool>('fullscreen', fullscreen) == true) {
      return;
    }
  } on MissingPluginException {
    // A detached activity can be replaced while closing the stage.
  }
  if (!fullscreen) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
        overlays: SystemUiOverlay.values);
  }
  await SystemChrome.setEnabledSystemUIMode(
      fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
}
