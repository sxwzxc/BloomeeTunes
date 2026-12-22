import AVFoundation
import Flutter
import MediaPlayer
import UIKit

@MainActor
final class IOSSystemMediaVolume {
  private lazy var volumeView: MPVolumeView = {
    let view = MPVolumeView(frame: CGRect(x: -160, y: 0, width: 128, height: 44))
    view.showsRouteButton = false
    view.accessibilityElementsHidden = true
    view.isUserInteractionEnabled = false
    return view
  }()
  private var removal: DispatchWorkItem?

  func register(messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "ls.bloomee/system_media_volume", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "get": result(Double(AVAudioSession.sharedInstance().outputVolume))
        case "set":
          guard let number = call.arguments as? NSNumber, number.doubleValue.isFinite else {
            result(FlutterError(code: "invalid_volume", message: "Expected a finite level", details: nil))
            return
          }
          guard let self else { result(nil); return }
          self.apply(Float(min(max(number.doubleValue, 0), 1)), attempts: 4, result: result)
        default: result(FlutterMethodNotImplemented)
        }
      }
  }

  private func apply(_ level: Float, attempts: Int, result: @escaping FlutterResult) {
    guard let window = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .first(where: { $0.activationState == .foregroundActive && $0.keyWindow != nil })?.keyWindow
    else { result(nil); return }
    if volumeView.window !== window {
      window.insertSubview(volumeView, at: 0)
      volumeView.setNeedsLayout()
      volumeView.layoutIfNeeded()
    }

    // Do not keep a hidden control attached after the gesture; it can suppress the system HUD.
    removal?.cancel()
    let detach = DispatchWorkItem { [weak self] in self?.volumeView.removeFromSuperview() }
    removal = detach
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(180), execute: detach)

    // outputVolume is read-only. Forward the user's drag through MPVolumeView's UISlider.
    guard let slider = volumeView.subviews.compactMap({ $0 as? UISlider }).first else {
      if attempts > 1 {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(25)) { [weak self] in
          guard let self else { result(nil); return }
          self.apply(level, attempts: attempts - 1, result: result)
        }
      } else {
        result(nil)
      }
      return
    }
    guard slider.isEnabled && !slider.isHidden else { result(nil); return }
    slider.setValue(level, animated: false)
    slider.sendActions(for: .valueChanged)
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(32)) {
      result(Double(AVAudioSession.sharedInstance().outputVolume))
    }
  }
}
