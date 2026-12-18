import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let stemProcessing = StemProcessing()
  private var stemWantsScreenAwake = false

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    let library = IOSMusicLibrary(messenger: messenger)
    IOSMusicPlayback.register(messenger: messenger, library: library)
    IOSMusicHaptics.register(messenger: messenger, library: library)
    stemProcessing.register(messenger: messenger)
    FlutterMethodChannel(name: "ls.bloomee/stem_display", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "setAwake" else { result(FlutterMethodNotImplemented); return }
        self?.stemWantsScreenAwake = call.arguments as? Bool == true
        self?.updateStemScreenWake()
        result(nil)
      }
    for name in [UIScene.didActivateNotification, UIScene.didEnterBackgroundNotification,
                 UIScene.didDisconnectNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(stemSceneVisibilityChanged(_:)), name: name, object: nil)
    }
    FlutterMethodChannel(name: "ls.bloomee/stem_source", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        let model = "assets/models/mdx/UVR-MDX-NET-Inst_HQ_4.onnx"
        guard call.method == "modelPath" else { result(FlutterMethodNotImplemented); return }
        guard let args = call.arguments as? [String: String], args["asset"] == model else {
          result(nil); return
        }
        let key = FlutterDartProject.lookupKey(forAsset: model)
        let bundle = Bundle.main
        let fallback = bundle.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/\(model)").path
        result(bundle.path(forResource: key, ofType: nil) ??
               (FileManager.default.fileExists(atPath: fallback) ? fallback : nil))
      }
  }

  @objc private func stemSceneVisibilityChanged(_ notification: Notification) {
    if notification.name == UIScene.didActivateNotification {
      updateStemScreenWake()
    } else {
      stemProcessing.interruptForegroundBenchmark()
      UIApplication.shared.isIdleTimerDisabled = false
    }
  }

  private func updateStemScreenWake() {
    let app = UIApplication.shared
    app.isIdleTimerDisabled = stemWantsScreenAwake && app.applicationState != .background
  }
}

final class SceneDelegate: FlutterSceneDelegate {}
