# Transparent status bar and scroll-edge blur

## Apple: native scroll-edge effects

- **UIKit (iOS 26+):** Scroll views under native navigation bars and toolbars get an edge effect automatically. For custom controls, add `UIScrollEdgeElementContainerInteraction` to their overlay `UIView` and set its `scrollView` to the actual `UIScrollView` and its `edge` to the relevant edge. `scrollView.topEdgeEffect.style` controls the top effect; `.soft` gives a soft edge, while `.hard` has a sharp cutoff and a divider. [UIKit WWDC25 (11:07)][uikit-wwdc], [attachment API][uikit-attach], [top edge][uikit-top], [styles][uikit-styles].
- **SwiftUI (iOS 26+):** Apple describes the automatic effect under system toolbars as a subtle blur and fade. `scrollEdgeEffectStyle(.soft, for: .top)` selects the soft style for scrolling views in that SwiftUI hierarchy. The public APIs describe appearance, not Apple's blur-kernel algorithm. [SwiftUI WWDC25 (10:33)][swiftui-wwdc], [style modifier][swiftui-style], [soft style][swiftui-soft].
- **Flutter boundary:** `ListView` and `CustomScrollView` use Flutter's `Scrollable`; the iOS engine hosts Flutter in a `FlutterView : UIView`, not a `UIScrollView`. There is no native scroll view corresponding to a regular Flutter list to pass to the UIKit interaction. A platform view can embed an actual native `UIView` (including a native scroll view), but that does not convert the Flutter list or attach the effect to its scroll position. [Flutter scroll-view source][flutter-scroll], [iOS host source][flutter-host], [iOS platform views][platform-views].

## Flutter: underlap and system icons

Transparency only reveals pixels that are laid out behind the status bar. With a translucent `AppBar`, `Scaffold.extendBodyBehindAppBar` aligns the body with the bar's top; `MediaQuery.viewPaddingOf(context).top` gives the system inset for keeping controls clear without necessarily insetting the painted surface. `statusBarBrightness` is iOS-only; `statusBarIconBrightness` and `statusBarColor` are Android-only. For Android target SDK 35, Flutter defaults to edge-to-edge; for target SDK 36+, there is no opt-out and `statusBarColor` cannot override it. Overlay style controls legibility, not blur. [Scaffold][underlap], [system inset][insets], [overlay fields][style], [target SDK behavior][system-chrome].

## Flutter: crossfade versus variable blur

- **Crossfade:** `BackdropFilter` filters already-painted content inside the ancestor clip, then paints its child. `ImageFilter.blur` takes one pair of Gaussian sigmas for the whole filter. Blending that fixed blurred result into the sharp backdrop with a vertical alpha ramp fades its *visibility*, not its kernel. Fading only the filter's child does not fade the backdrop, and a tint gradient by itself does not blur. Flutter also warns that an ancestor save layer (for example `Opacity`) can change backdrop blending, so a mask wrapper is not proof of a correct crossfade. [BackdropFilter][backdrop], [Gaussian filter][gaussian].
- **True variable blur:** The kernel changes with pixel position, e.g. `sigma(y)` tapers to zero. Flutter's public API path is a fragment shader in `ImageFilter.shader` used as the backdrop filter; shader image filters require Impeller, checked with `ImageFilter.isShaderFilterSupported`. The pinned `progressive_blur` example computes sigma from a strength texture and changes the sample weights and radius. It demonstrates the math, not a drop-in backdrop: it filters its own child via `ImageFiltered` or captures that child via `AnimatedSampler`. [Shader API][shader], [backend check][shader-support], [example kernel][example-kernel], [example widget][example-widget].

BloomeeTunes now uses the crossfade above: an engine Gaussian is applied to
the backdrop first, then a shader fades it into the original without shifting
any pixels. The previous sparse variable-radius kernel reproduced multiple
separate copies of a thin stroke at high pixel density. See
[Android glass rendering](android-glass-rendering.md) for the comparison.
Lyrics and settings opt for blur only, with no themed color wash. Songs and
Library explicitly retain their scrim; on backends without shader filters,
the blur-only variant is transparent instead of painting a color fallback.

[uikit-wwdc]: https://developer.apple.com/videos/play/wwdc2025/284/?time=667
[uikit-attach]: https://developer.apple.com/documentation/uikit/uiscrolledgeelementcontainerinteraction
[uikit-top]: https://developer.apple.com/documentation/uikit/uiscrollview/topedgeeffect
[uikit-styles]: https://developer.apple.com/documentation/uikit/uiscrolledgeeffect/style-swift.class
[swiftui-wwdc]: https://developer.apple.com/videos/play/wwdc2025/323/?time=633
[swiftui-style]: https://developer.apple.com/documentation/swiftui/view/scrolledgeeffectstyle(_:for:)
[swiftui-soft]: https://developer.apple.com/documentation/swiftui/scrolledgeeffectstyle/soft
[flutter-scroll]: https://github.com/flutter/flutter/blob/3.47.7/packages/flutter/lib/src/widgets/scroll_view.dart#L515-L536
[flutter-host]: https://github.com/flutter/flutter/blob/3.47.7/engine/src/flutter/shell/platform/darwin/ios/framework/Source/FlutterView.h#L49
[platform-views]: https://docs.flutter.dev/platform-integration/ios/platform-views
[underlap]: https://api.flutter.dev/flutter/material/Scaffold/extendBodyBehindAppBar.html
[insets]: https://api.flutter.dev/flutter/widgets/MediaQuery/viewPaddingOf.html
[style]: https://api.flutter.dev/flutter/services/SystemUiOverlayStyle-class.html
[system-chrome]: https://api.flutter.dev/flutter/services/SystemChrome/setSystemUIOverlayStyle.html
[backdrop]: https://api.flutter.dev/flutter/widgets/BackdropFilter-class.html
[gaussian]: https://api.flutter.dev/flutter/dart-ui/ImageFilter/ImageFilter.blur.html
[shader]: https://api.flutter.dev/flutter/dart-ui/ImageFilter/ImageFilter.shader.html
[shader-support]: https://api.flutter.dev/flutter/dart-ui/ImageFilter/isShaderFilterSupported.html
[example-kernel]: https://github.com/kekland/progressive_blur/blob/cd04cda88e5b0658b39283ee457c8a67f7876fa3/lib/shaders/progressive_blur.frag#L26-L61
[example-widget]: https://github.com/kekland/progressive_blur/blob/cd04cda88e5b0658b39283ee457c8a67f7876fa3/lib/progressive_blur.dart#L18-L34
