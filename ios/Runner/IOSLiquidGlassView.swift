import Flutter
import UIKit

final class IOSLiquidGlassViewFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "ls.bloomee/liquid_glass"

  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    IOSLiquidGlassPlatformView(
      frame: frame,
      viewId: viewId,
      arguments: args as? [String: Any],
      messenger: messenger
    )
  }
}

private final class PassThroughGlassHostView: UIView {
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    nil
  }
}

private final class IOSLiquidGlassPlatformView: NSObject, FlutterPlatformView {
  private let containerView: PassThroughGlassHostView
  private let effectView: UIVisualEffectView
  private let channel: FlutterMethodChannel

  init(
    frame: CGRect,
    viewId: Int64,
    arguments: [String: Any]?,
    messenger: FlutterBinaryMessenger
  ) {
    containerView = PassThroughGlassHostView(frame: frame)
    containerView.backgroundColor = .clear
    containerView.isOpaque = false
    containerView.clipsToBounds = false
    containerView.isUserInteractionEnabled = false

    effectView = UIVisualEffectView(effect: nil)
    effectView.frame = containerView.bounds
    effectView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    effectView.backgroundColor = .clear
    effectView.isOpaque = false
    effectView.isUserInteractionEnabled = false
    containerView.addSubview(effectView)

    channel = FlutterMethodChannel(
      name: "\(IOSLiquidGlassViewFactory.viewType)_\(viewId)",
      binaryMessenger: messenger
    )
    super.init()

    apply(arguments: arguments ?? [:])

    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      DispatchQueue.main.async { [weak self] in
        self?.apply(arguments: args)
        result(nil)
      }
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView {
    containerView
  }

  private func apply(arguments: [String: Any]) {
    let cornerRadius = CGFloat((arguments["cornerRadius"] as? NSNumber)?.doubleValue ?? 24.0)
    let capsule = (arguments["capsule"] as? Bool) ?? false
    let isLight = (arguments["brightness"] as? String) == "light"
    let styleName = (arguments["style"] as? String) ?? "regular"
    let interactive = (arguments["interactive"] as? Bool) ?? false
    let tintColor = Self.color(from: arguments["tintColor"] as? NSNumber)

    let interfaceStyle: UIUserInterfaceStyle = isLight ? .light : .dark
    containerView.overrideUserInterfaceStyle = interfaceStyle
    effectView.overrideUserInterfaceStyle = interfaceStyle

    if #available(iOS 26.0, *) {
      let glassStyle: UIGlassEffect.Style = styleName == "clear" ? .clear : .regular
      let glass = UIGlassEffect(style: glassStyle)
      glass.isInteractive = interactive
      glass.tintColor = tintColor
      effectView.effect = glass
      if capsule {
        effectView.cornerConfiguration = .capsule()
      } else if cornerRadius > 0 {
        effectView.cornerConfiguration = .corners(radius: .fixed(cornerRadius))
      } else {
        effectView.cornerConfiguration = .corners(radius: .fixed(0))
      }
    } else {
      effectView.effect = UIBlurEffect(
        style: isLight ? .systemThinMaterialLight : .systemThinMaterialDark
      )
      effectView.layer.cornerRadius = cornerRadius
      effectView.layer.cornerCurve = .continuous
      effectView.clipsToBounds = cornerRadius > 0
    }
  }

  private static func color(from argb: NSNumber?) -> UIColor? {
    guard let value = argb?.uint32Value, value != 0 else { return nil }
    let alpha = CGFloat((value >> 24) & 0xFF) / 255.0
    guard alpha > 0 else { return nil }
    let red = CGFloat((value >> 16) & 0xFF) / 255.0
    let green = CGFloat((value >> 8) & 0xFF) / 255.0
    let blue = CGFloat(value & 0xFF) / 255.0
    return UIColor(red: red, green: green, blue: blue, alpha: alpha)
  }
}