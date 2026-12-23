import Flutter
import UIKit

@_silgen_name("bloomee_stem_set_foreground")
private func setStemForeground(_ active: Int32)

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let stemProcessing = StemProcessing()
  private let systemMediaVolume = IOSSystemMediaVolume()
  private var stemWantsScreenAwake = false

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let registrar = engineBridge.applicationRegistrar
    let messenger = registrar.messenger()
    registrar.register(
      IOSLiquidGlassViewFactory(messenger: messenger),
      withId: IOSLiquidGlassViewFactory.viewType
    )
    registrar.register(
      IOSLiquidTabBarFactory(messenger: messenger),
      withId: IOSLiquidTabBarFactory.viewType
    )
    systemMediaVolume.register(messenger: messenger)
    let library = IOSMusicLibrary(messenger: messenger)
    IOSMusicPlayback.register(messenger: messenger, library: library)
    IOSMusicHaptics.register(messenger: messenger, library: library)
    stemProcessing.register(messenger: messenger)
    setStemForeground(UIApplication.shared.applicationState == .background ? 0 : 1)
    FlutterMethodChannel(name: "ls.bloomee/stem_display", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "setAwake" else { result(FlutterMethodNotImplemented); return }
        self?.stemWantsScreenAwake = call.arguments as? Bool == true
        self?.updateStemScreenWake()
        result(nil)
      }
    for name in [UIScene.willEnterForegroundNotification, UIScene.didActivateNotification,
                 UIScene.didEnterBackgroundNotification, UIScene.didDisconnectNotification] {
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
    switch notification.name {
    case UIScene.didActivateNotification:
      setStemForeground(1)
      updateStemScreenWake()
    case UIScene.willEnterForegroundNotification:
      setStemForeground(1)
    case UIScene.didEnterBackgroundNotification, UIScene.didDisconnectNotification:
      setStemForeground(0)
      stemProcessing.interruptForegroundBenchmark()
      UIApplication.shared.isIdleTimerDisabled = false
    default:
      break
    }
  }

  private func updateStemScreenWake() {
    let app = UIApplication.shared
    app.isIdleTimerDisabled = stemWantsScreenAwake && app.applicationState != .background
  }
}

final class SceneDelegate: FlutterSceneDelegate {}
