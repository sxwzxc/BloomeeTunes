import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// A pinned toolbar painted above [ScrollEdgeBody], rather than in its blur.
class ScrollEdgeAppBar extends AppBar {
  ScrollEdgeAppBar(
    BuildContext context, {
    super.key,
    super.title,
    super.leading,
    super.leadingWidth,
    super.actions,
    super.automaticallyImplyLeading,
    super.centerTitle,
    super.iconTheme,
    super.actionsIconTheme,
    super.foregroundColor,
    SystemUiOverlayStyle? overlayStyle,
  }) : super(
          forceMaterialTransparency: true,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          systemOverlayStyle:
              overlayStyle?.copyWith(statusBarColor: Colors.transparent) ??
                  ScrollEdgeBody.overlayStyleOf(context),
        );
}

/// Lets a scroll view paint behind the top chrome. Add [topInsetOf] to its
/// leading scroll padding so the first item starts clear of the chrome.
class ScrollEdgeBody extends StatelessWidget {
  const ScrollEdgeBody({
    super.key,
    required this.builder,
    this.ambientBackground = false,
    this.tint,
    this.fadeLength = 24,
    this.overlayStyle,
  });

  final WidgetBuilder builder;
  final bool ambientBackground;
  final Color? tint;
  final double fadeLength;
  final SystemUiOverlayStyle? overlayStyle;

  static double topInsetOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_EdgeInset>()?.height ?? 0;

  static SystemUiOverlayStyle overlayStyleOf(BuildContext context) {
    final theme = Theme.of(context);
    return (AppBarTheme.of(context).systemOverlayStyle ??
            (theme.brightness == Brightness.dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark))
        .copyWith(statusBarColor: Colors.transparent);
  }

  @override
  Widget build(BuildContext context) {
    // With extendBodyBehindAppBar, Scaffold includes its measured toolbar in
    // this padding. For sliver headers it is just the system's top inset.
    final inset = MediaQuery.paddingOf(context).top;

    return _EdgeInset(
      height: inset,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (ambientBackground)
            const AsterTuneBackdrop(child: SizedBox.expand()),
          Builder(builder: builder),
          if (inset > 0)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: inset + fadeLength,
              child: IgnorePointer(
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: overlayStyle ?? overlayStyleOf(context),
                  child: _EdgeMaterial(
                    inset: inset,
                    fadeLength: fadeLength,
                    tint: tint,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EdgeInset extends InheritedWidget {
  const _EdgeInset({required this.height, required super.child});

  final double height;

  @override
  bool updateShouldNotify(_EdgeInset oldWidget) => height != oldWidget.height;
}

class _EdgeMaterial extends StatefulWidget {
  const _EdgeMaterial({
    required this.inset,
    required this.fadeLength,
    required this.tint,
  });

  final double inset;
  final double fadeLength;
  final Color? tint;

  @override
  State<_EdgeMaterial> createState() => _EdgeMaterialState();
}

class _EdgeMaterialState extends State<_EdgeMaterial> {
  static Future<ui.FragmentProgram?>? _loading;
  ui.FragmentShader? _shader;

  static Future<ui.FragmentProgram?> _load() async {
    try {
      return await ui.FragmentProgram.fromAsset('shaders/scroll_edge.frag');
    } on Exception catch (error) {
      debugPrint('Scroll edge shader unavailable: $error');
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    if (ui.ImageFilter.isShaderFilterSupported) _prepareShader();
  }

  Future<void> _prepareShader() async {
    final program = await (_loading ??= _load());
    if (mounted && program != null) {
      setState(() => _shader = program.fragmentShader());
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    final shoulder = math.max(0.0, widget.inset - 12);
    final solid = highContrast ? .96 : .70;
    final extent = widget.inset + widget.fadeLength;
    final tint = widget.tint;
    final Widget overlay = tint == null
        ? const SizedBox.expand()
        : DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  tint.withValues(alpha: solid),
                  tint.withValues(alpha: solid),
                  tint.withValues(alpha: solid * .27),
                  tint.withValues(alpha: 0),
                ],
                stops: [
                  0,
                  shoulder / extent,
                  (widget.inset + widget.fadeLength / 3) / extent,
                  1
                ],
              ),
            ),
          );
    final shader = _shader;
    // Without shader filtering, preserve an explicitly requested scrim only.
    if (shader == null || (highContrast && tint != null)) return overlay;

    // Feather the blur through the chrome instead of keeping a full-strength
    // band until its lower edge. Keep the taper's end and iOS path unchanged.
    final featherBlur =
        tint == null && (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS);
    final blurShoulder = featherBlur
        ? math.min(shoulder, MediaQuery.viewPaddingOf(context).top / 3)
        : shoulder;
    return ClipRect(
      child: _EdgeFilter(
        config: (
          shader: shader,
          dpr: View.of(context).devicePixelRatio,
          shoulder: blurShoulder
        ),
        child: overlay,
      ),
    );
  }
}

typedef _EdgeFilterConfig = ({
  ui.FragmentShader shader,
  double dpr,
  double shoulder,
});

class _EdgeFilter extends SingleChildRenderObjectWidget {
  const _EdgeFilter({required this.config, required super.child});

  final _EdgeFilterConfig config;

  @override
  _RenderEdgeFilter createRenderObject(BuildContext context) =>
      _RenderEdgeFilter(config);

  @override
  void updateRenderObject(
      BuildContext context, _RenderEdgeFilter renderObject) {
    renderObject.config = config;
  }
}

class _RenderEdgeFilter extends RenderProxyBox {
  _RenderEdgeFilter(this._config);

  static final _blur = ui.ImageFilter.blur(
    sigmaX: 7,
    sigmaY: 7,
    tileMode: ui.TileMode.clamp,
  );
  _EdgeFilterConfig _config;
  ({double start, double end})? _lastUniforms;

  set config(_EdgeFilterConfig value) {
    if (value == _config) return;
    _config = value;
    _lastUniforms = null;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty || child == null) return;
    final (:shader, :dpr, :shoulder) = _config;
    // The backdrop sampler is in physical pixels of the parent render target.
    final top = localToGlobal(Offset.zero).dy;
    final uniforms = (
      start: (top + shoulder) * dpr,
      end: (top + size.height) * dpr,
    );
    final previous = layer as BackdropFilterLayer?;
    final backdrop = previous ?? BackdropFilterLayer();
    if (previous == null || _lastUniforms != uniforms) {
      shader
        ..setFloat(2, uniforms.start)
        ..setFloat(3, uniforms.end);
      backdrop.filter = ui.ImageFilter.compose(
        inner: _blur,
        outer: ui.ImageFilter.shader(shader),
      );
      // The shader emits premultiplied coverage. A clear pixel must reveal
      // the original list, so this layer cannot use replacement blending.
      backdrop.blendMode = BlendMode.srcOver;
      _lastUniforms = uniforms;
    }
    layer = backdrop;
    context.pushLayer(backdrop, super.paint, offset);
  }
}
