import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    let library = IOSMusicLibrary(messenger: messenger)
    IOSMusicPlayback.register(messenger: messenger, library: library)
    IOSMusicHaptics.register(messenger: messenger, library: library)
  }
}

final class SceneDelegate: FlutterSceneDelegate {}
