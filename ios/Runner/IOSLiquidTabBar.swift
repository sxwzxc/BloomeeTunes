import Flutter
import UIKit

@MainActor
final class IOSLiquidTabBarFactory: NSObject, @preconcurrency FlutterPlatformViewFactory {
  static let viewType = "ls.bloomee/liquid_tab_bar"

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
    IOSLiquidTabBar(
      frame: frame,
      channel: FlutterMethodChannel(name: "\(Self.viewType)_\(viewId)", binaryMessenger: messenger),
      configuration: args
    )
  }
}

@MainActor
private final class IOSLiquidTabBar: NSObject, @preconcurrency FlutterPlatformView, UITabBarControllerDelegate {
  private let controller: UITabBarController
  private let host: TabBarHost
  private let channel: FlutterMethodChannel
  private var symbols: [String] = []

  init(frame: CGRect, channel: FlutterMethodChannel, configuration: Any?) {
    let controller = UITabBarController()
    self.controller = controller
    self.channel = channel
    host = TabBarHost(frame: frame, controller: controller)
    super.init()

    // A narrow iPad window uses the same bottom destinations as a phone.
    if UIDevice.current.userInterfaceIdiom == .pad {
      controller.traitOverrides.horizontalSizeClass = .compact
    }
    controller.tabBarMinimizeBehavior = .never
    controller.delegate = self
    configure(configuration)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.configure(call.arguments)
      result(nil)
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView { host }

  func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
    channel.invokeMethod("select", arguments: tabBarController.selectedIndex)
  }

  private func configure(_ arguments: Any?) {
    guard let config = arguments as? [String: Any],
          let labels = config["labels"] as? [String],
          let images = config["symbols"] as? [String],
          let index = (config["index"] as? NSNumber)?.intValue,
          labels.count == images.count, labels.indices.contains(index)
    else { return }

    if images != symbols {
      symbols = images
      controller.setViewControllers(labels.indices.map { position in
        // GoRouter owns and retains the actual content. These children only
        // supply the UIKit destinations, without painting over Flutter.
        let page = UIViewController()
        let surface = UIView()
        surface.isUserInteractionEnabled = false
        page.view = surface
        page.tabBarItem = UITabBarItem(
          title: labels[position], image: UIImage(systemName: images[position]), tag: position
        )
        return page
      }, animated: false)
    } else if let pages = controller.viewControllers {
      for (page, label) in zip(pages, labels) where page.tabBarItem.title != label {
        page.tabBarItem.title = label
      }
    }

    let rtl = config["rtl"] as? Bool == true
    let direction: UISemanticContentAttribute = rtl ? .forceRightToLeft : .forceLeftToRight
    host.semanticContentAttribute = direction
    controller.view.semanticContentAttribute = direction
    controller.overrideUserInterfaceStyle = config["dark"] as? Bool == true ? .dark : .light
    if let accent = (config["accent"] as? NSNumber)?.uint32Value {
      controller.view.tintColor = UIColor(
        red: CGFloat((accent >> 16) & 255) / 255,
        green: CGFloat((accent >> 8) & 255) / 255,
        blue: CGFloat(accent & 255) / 255,
        alpha: 1
      )
    }
    if controller.selectedIndex != index {
      controller.selectedIndex = index
    }
  }
}

private final class TabBarHost: UIView {
  private let controller: UITabBarController

  init(frame: CGRect, controller: UITabBarController) {
    self.controller = controller
    super.init(frame: frame)
    backgroundColor = .clear
  }

  required init?(coder: NSCoder) { return nil }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    let parent = window == nil ? nil : enclosingController
    guard parent !== controller.parent else { return }
    if controller.parent != nil {
      controller.willMove(toParent: nil)
      controller.view.removeFromSuperview()
      controller.removeFromParent()
    }
    guard let parent else { return }

    parent.addChild(controller)
    let content = controller.view!
    content.backgroundColor = .clear
    content.frame = bounds
    content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    addSubview(content)
    controller.didMove(toParent: parent)
  }

  private var enclosingController: UIViewController? {
    var responder = next
    while let current = responder {
      if let parent = current as? UIViewController { return parent }
      responder = current.next
    }
    return nil
  }
}
