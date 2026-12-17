import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let stemProcessing = StemProcessing()

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    let library = IOSMusicLibrary(messenger: messenger)
    IOSMusicPlayback.register(messenger: messenger, library: library)
    IOSMusicHaptics.register(messenger: messenger, library: library)
    stemProcessing.register(messenger: messenger)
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
}

final class SceneDelegate: FlutterSceneDelegate {}
