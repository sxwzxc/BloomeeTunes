import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// Native iOS `UIGlassEffect` style when running on iOS 26+.
enum LiquidGlassIosStyle {
  regular,
  clear,
}

/// Groups multiple [LiquidGlassSurface] widgets so Impeller shares a single
/// backdrop texture capture across siblings.
class LiquidGlassGroup extends StatelessWidget {
  const LiquidGlassGroup({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (LiquidGlassSurface.useNativeIosGlass) {
      return child;
    }
    return BackdropGroup(child: child);
  }
}

/// Platform-adaptive Liquid Glass surface.
///
/// - On iOS: embeds the system `UIGlassEffect` (`UIVisualEffectView`) via
///   [UiKitView] so Apple's native Liquid Glass renders directly behind the
///   Flutter foreground controls.
/// - On Android, Windows, and other platforms: uses `shaders/liquid_glass.frag`
///   to refract a Gaussian-blurred backdrop when Impeller supports shader
///   filters, and degrades to Gaussian blur + asymmetric specular
///   rim highlights when running on Skia or while the shader loads.
class LiquidGlassSurface extends StatefulWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 26.0,
    this.bezelWidth = 20.0,
    this.refraction = 1.25,
    this.blurSigma = 8,
    this.fallbackBlurSigma = 12.0,
    this.brightness,
    this.tintColor,
    this.fallbackTintColor,
    this.iosTintColor,
    this.iosStyle = LiquidGlassIosStyle.regular,
    this.capsule = false,
    this.grouped = false,
    this.enabled = true,
    this.repaintBoundary = true,
  });

  /// Registered platform-view identifier on iOS.
  static const String iosViewType = 'ls.bloomee/liquid_glass';

  /// Fragment shader asset registered in `pubspec.yaml`.
  static const String shaderAsset = 'shaders/liquid_glass.frag';

  /// Test override to exercise the native iOS [UiKitView] path on non-iOS hosts.
  @visibleForTesting
  static bool? debugUseNativeIosGlass;

  /// Whether the current host should render Apple's native UIGlassEffect.
  static bool get useNativeIosGlass {
    if (debugUseNativeIosGlass != null) return debugUseNativeIosGlass!;
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.iOS && Platform.isIOS;
  }

  final Widget child;
  final double borderRadius;
  final double bezelWidth;
  final double refraction;
  final double blurSigma;
  final double fallbackBlurSigma;
  final Brightness? brightness;

  /// Use [Colors.transparent] for a clear lens without a face tint or sheen.
  final Color? tintColor;

  /// A flat tint for the blur fallback, when a surface needs a fixed opacity.
  final Color? fallbackTintColor;
  final Color? iosTintColor;
  final LiquidGlassIosStyle iosStyle;
  final bool capsule;
  final bool grouped;
  final bool enabled;
  final bool repaintBoundary;

  @override
  State<LiquidGlassSurface> createState() => _LiquidGlassSurfaceState();
}

class _LiquidGlassSurfaceState extends State<LiquidGlassSurface> {
  static ui.FragmentProgram? _cachedProgram;
  static Future<ui.FragmentProgram>? _loadingProgram;

  ui.FragmentShader? _shader;
  MethodChannel? _iosChannel;
  _IosGlassConfig? _lastSentIosConfig;
  _IosGlassConfig? _pendingIosConfig;

  bool get _useNativeIos => LiquidGlassSurface.useNativeIosGlass;

  @override
  void initState() {
    super.initState();
    if (!_useNativeIos) {
      _initShader();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_useNativeIos) {
      _syncIosConfig();
    } else if (_shader == null) {
      _initShader();
    }
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_useNativeIos) {
      _syncIosConfig();
    } else if (_shader == null) {
      _initShader();
    }
  }

  Future<void> _initShader() async {
    if (!ui.ImageFilter.isShaderFilterSupported || _shader != null) return;
    if (_cachedProgram != null) {
      if (mounted) {
        setState(() {
          _shader = _cachedProgram!.fragmentShader();
        });
      }
      return;
    }
    try {
      _loadingProgram ??=
          ui.FragmentProgram.fromAsset(LiquidGlassSurface.shaderAsset);
      final program = await _loadingProgram!;
      _cachedProgram = program;
      if (mounted && !_useNativeIos && _shader == null) {
        setState(() {
          _shader = program.fragmentShader();
        });
      }
    } catch (_) {
      // Keep the graceful blur fallback if the shader asset fails to load.
      _loadingProgram = null;
    }
  }

  Brightness _resolveBrightness(BuildContext context) =>
      widget.brightness ?? Theme.of(context).brightness;

  _IosGlassConfig _currentIosConfig(BuildContext context) => _IosGlassConfig(
        cornerRadius: widget.borderRadius,
        capsule: widget.capsule,
        brightness: _resolveBrightness(context),
        style: widget.iosStyle,
        tintColorArgb: widget.iosTintColor?.toARGB32(),
      );

  void _onIosViewCreated(int viewId) {
    _iosChannel = MethodChannel('${LiquidGlassSurface.iosViewType}_$viewId');
    final config = _pendingIosConfig;
    if (config != null && config != _lastSentIosConfig) {
      _sendIosUpdate(config);
    }
  }

  void _syncIosConfig() {
    final config = _currentIosConfig(context);
    _pendingIosConfig = config;
    if (_iosChannel != null && config != _lastSentIosConfig) {
      _sendIosUpdate(config);
    }
  }

  void _sendIosUpdate(_IosGlassConfig config) {
    _lastSentIosConfig = config;
    unawaited(
      _iosChannel
          ?.invokeMethod<void>('update', config.toParams())
          .catchError((Object _) {}),
    );
  }

  @override
  void dispose() {
    _shader?.dispose();
    _shader = null;
    _iosChannel = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = _useNativeIos
        ? _buildNativeIos(context)
        : _buildShaderOrFallback(context);
    return widget.repaintBoundary ? RepaintBoundary(child: content) : content;
  }

  Widget _buildNativeIos(BuildContext context) {
    final config = _currentIosConfig(context);
    _pendingIosConfig = config;
    _lastSentIosConfig ??= config;
    final radius = BorderRadius.circular(widget.borderRadius);

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          // A covered UiKitView must leave the composition, not just stop
          // receiving touches. Keep it mounted for the return to the shell.
          child: Offstage(
            offstage: !widget.enabled,
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: UiKitView(
                  viewType: LiquidGlassSurface.iosViewType,
                  hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                  creationParams: config.toParams(),
                  creationParamsCodec: const StandardMessageCodec(),
                  onPlatformViewCreated: _onIosViewCreated,
                ),
              ),
            ),
          ),
        ),
        ClipRRect(
          borderRadius: radius,
          child: widget.child,
        ),
      ],
    );
  }

  Widget _buildShaderOrFallback(BuildContext context) {
    final brightness = _resolveBrightness(context);
    final isLight = brightness == Brightness.light;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final radius = BorderRadius.circular(widget.borderRadius);
    final useShader = _shader != null && ui.ImageFilter.isShaderFilterSupported;

    final shaderTint = widget.tintColor ??
        (isLight
            ? const Color(0xFFFCF9FF).withValues(alpha: 0.48)
            : const Color(0xFF0E1118).withValues(alpha: 0.56));
    final clear = shaderTint.a == 0;

    final foreground = CustomPaint(
      foregroundPainter: _LiquidGlassRimPainter(
        borderRadius: widget.borderRadius,
        isLight: isLight,
        shaderActive: useShader,
        clear: clear,
      ),
      child: useShader || (clear && widget.fallbackTintColor == null)
          ? widget.child
          : DecoratedBox(
              decoration: _fallbackDecoration(
                radius: radius,
                isLight: isLight,
                tintColor: widget.tintColor,
              ),
              child: widget.child,
            ),
    );

    final Widget filtered;
    if (useShader) {
      filtered = _LiquidGlassShaderBackdrop(
        shader: _shader!,
        borderRadius: widget.borderRadius,
        bezelWidth: widget.bezelWidth,
        refraction: widget.refraction,
        blurSigma: widget.blurSigma,
        devicePixelRatio: dpr,
        isLight: isLight,
        tintColor: shaderTint,
        enabled: widget.enabled,
        backdropKey:
            widget.grouped ? BackdropGroup.of(context)?.backdropKey : null,
        child: foreground,
      );
    } else {
      final blur = ui.ImageFilter.blur(
        sigmaX: widget.fallbackBlurSigma,
        sigmaY: widget.fallbackBlurSigma,
      );
      filtered = widget.grouped
          ? BackdropFilter.grouped(
              enabled: widget.enabled,
              filter: blur,
              child: foreground,
            )
          : BackdropFilter(
              enabled: widget.enabled,
              filter: blur,
              child: foreground,
            );
    }

    return ClipRRect(
      borderRadius: radius,
      child: filtered,
    );
  }

  BoxDecoration _fallbackDecoration({
    required BorderRadius radius,
    required bool isLight,
    required Color? tintColor,
  }) {
    if (widget.fallbackTintColor case final tint?) {
      return BoxDecoration(borderRadius: radius, color: tint);
    }
    if (tintColor != null) {
      final base = tintColor.withValues(alpha: 1.0);
      final topAlpha = (tintColor.a * 1.45).clamp(0.18, 0.72);
      final bottomAlpha = (tintColor.a * 1.85).clamp(0.24, 0.80);
      return BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(base, Colors.white, isLight ? 0.25 : 0.08)!
                .withValues(alpha: topAlpha),
            base.withValues(alpha: bottomAlpha),
          ],
        ),
      );
    }

    return BoxDecoration(
      borderRadius: radius,
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.45, 1.0],
        colors: isLight
            ? [
                const Color(0xFFFFFFFF).withValues(alpha: 0.70),
                const Color(0xFFFAF6FC).withValues(alpha: 0.56),
                const Color(0xFFF1EAF6).withValues(alpha: 0.66),
              ]
            : [
                const Color(0xFF282E3E).withValues(alpha: 0.46),
                const Color(0xFF141824).withValues(alpha: 0.54),
                const Color(0xFF0C0F18).withValues(alpha: 0.62),
              ],
      ),
    );
  }
}

class _IosGlassConfig {
  const _IosGlassConfig({
    required this.cornerRadius,
    required this.capsule,
    required this.brightness,
    required this.style,
    required this.tintColorArgb,
  });

  final double cornerRadius;
  final bool capsule;
  final Brightness brightness;
  final LiquidGlassIosStyle style;
  final int? tintColorArgb;

  Map<String, Object?> toParams() => <String, Object?>{
        'cornerRadius': cornerRadius,
        'capsule': capsule,
        'brightness': brightness == Brightness.light ? 'light' : 'dark',
        'style': style.name,
        'interactive': false,
        if (tintColorArgb != null) 'tintColor': tintColorArgb,
      };

  @override
  bool operator ==(Object other) =>
      other is _IosGlassConfig &&
      other.cornerRadius == cornerRadius &&
      other.capsule == capsule &&
      other.brightness == brightness &&
      other.style == style &&
      other.tintColorArgb == tintColorArgb;

  @override
  int get hashCode =>
      Object.hash(cornerRadius, capsule, brightness, style, tintColorArgb);
}

class _LiquidGlassShaderBackdrop extends SingleChildRenderObjectWidget {
  const _LiquidGlassShaderBackdrop({
    required this.shader,
    required this.borderRadius,
    required this.bezelWidth,
    required this.refraction,
    required this.blurSigma,
    required this.devicePixelRatio,
    required this.isLight,
    required this.tintColor,
    required this.enabled,
    required this.backdropKey,
    super.child,
  });

  final ui.FragmentShader shader;
  final double borderRadius;
  final double bezelWidth;
  final double refraction;
  final double blurSigma;
  final double devicePixelRatio;
  final bool isLight;
  final Color tintColor;
  final bool enabled;
  final BackdropKey? backdropKey;

  @override
  _RenderLiquidGlassShaderBackdrop createRenderObject(BuildContext context) {
    return _RenderLiquidGlassShaderBackdrop(
      shader: shader,
      borderRadius: borderRadius,
      bezelWidth: bezelWidth,
      refraction: refraction,
      blurSigma: blurSigma,
      devicePixelRatio: devicePixelRatio,
      isLight: isLight,
      tintColor: tintColor,
      enabled: enabled,
      backdropKey: backdropKey,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLiquidGlassShaderBackdrop renderObject,
  ) {
    renderObject.updateConfig(
      shader: shader,
      borderRadius: borderRadius,
      bezelWidth: bezelWidth,
      refraction: refraction,
      blurSigma: blurSigma,
      devicePixelRatio: devicePixelRatio,
      isLight: isLight,
      tintColor: tintColor,
      enabled: enabled,
      backdropKey: backdropKey,
    );
  }
}

class _RenderLiquidGlassShaderBackdrop extends RenderProxyBox {
  _RenderLiquidGlassShaderBackdrop({
    required ui.FragmentShader shader,
    required double borderRadius,
    required double bezelWidth,
    required double refraction,
    required double blurSigma,
    required double devicePixelRatio,
    required bool isLight,
    required Color tintColor,
    required bool enabled,
    required BackdropKey? backdropKey,
  })  : _shader = shader,
        _borderRadius = borderRadius,
        _bezelWidth = bezelWidth,
        _refraction = refraction,
        _blurSigma = blurSigma,
        _devicePixelRatio = devicePixelRatio,
        _isLight = isLight,
        _tintColor = tintColor,
        _enabled = enabled,
        _backdropKey = backdropKey;

  ui.FragmentShader _shader;
  double _borderRadius;
  double _bezelWidth;
  double _refraction;
  double _blurSigma;
  double _devicePixelRatio;
  bool _isLight;
  Color _tintColor;
  bool _enabled;
  BackdropKey? _backdropKey;

  Rect? _lastGlobalRect;
  ui.ImageFilter? _cachedFilter;
  bool _filterDirty = true;

  void updateConfig({
    required ui.FragmentShader shader,
    required double borderRadius,
    required double bezelWidth,
    required double refraction,
    required double blurSigma,
    required double devicePixelRatio,
    required bool isLight,
    required Color tintColor,
    required bool enabled,
    required BackdropKey? backdropKey,
  }) {
    final shaderChanged = !identical(_shader, shader) ||
        _borderRadius != borderRadius ||
        _bezelWidth != bezelWidth ||
        _refraction != refraction ||
        _blurSigma != blurSigma ||
        _devicePixelRatio != devicePixelRatio ||
        _isLight != isLight ||
        _tintColor != tintColor;
    final stateChanged = _enabled != enabled || _backdropKey != backdropKey;

    if (!shaderChanged && !stateChanged) return;

    _shader = shader;
    _borderRadius = borderRadius;
    _bezelWidth = bezelWidth;
    _refraction = refraction;
    _blurSigma = blurSigma;
    _devicePixelRatio = devicePixelRatio;
    _isLight = isLight;
    _tintColor = tintColor;
    _enabled = enabled;
    _backdropKey = backdropKey;

    if (shaderChanged) {
      _filterDirty = true;
    }
    markNeedsPaint();
  }

  @override
  BackdropFilterLayer? get layer => super.layer as BackdropFilterLayer?;

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_enabled || child == null) {
      layer = null;
      super.paint(context, offset);
      return;
    }

    final topLeft = localToGlobal(Offset.zero);
    final bottomRight = localToGlobal(size.bottomRight(Offset.zero));
    final globalRect = Rect.fromPoints(topLeft, bottomRight);

    if (_filterDirty ||
        _cachedFilter == null ||
        _lastGlobalRect != globalRect) {
      final dpr = _devicePixelRatio <= 0 ? 1.0 : _devicePixelRatio;
      _shader
        ..setFloat(2, globalRect.left * dpr)
        ..setFloat(3, globalRect.top * dpr)
        ..setFloat(4, globalRect.width * dpr)
        ..setFloat(5, globalRect.height * dpr)
        ..setFloat(6, _borderRadius * dpr)
        ..setFloat(7, _bezelWidth * dpr)
        ..setFloat(8, _refraction)
        ..setFloat(9, dpr)
        ..setFloat(10, _isLight ? 1.0 : 0.0)
        ..setFloat(11, _tintColor.r)
        ..setFloat(12, _tintColor.g)
        ..setFloat(13, _tintColor.b)
        ..setFloat(14, _tintColor.a);
      _cachedFilter = ui.ImageFilter.compose(
        inner: ui.ImageFilter.blur(
          sigmaX: _blurSigma,
          sigmaY: _blurSigma,
          tileMode: ui.TileMode.clamp,
        ),
        outer: ui.ImageFilter.shader(_shader),
      );
      _lastGlobalRect = globalRect;
      _filterDirty = false;
    }

    assert(needsCompositing);
    layer ??= BackdropFilterLayer();
    layer!
      ..filter = _cachedFilter
      ..blendMode = BlendMode.srcOver
      ..backdropKey = _backdropKey;
    context.pushLayer(layer!, super.paint, offset);
  }
}

class _LiquidGlassRimPainter extends CustomPainter {
  const _LiquidGlassRimPainter({
    required this.borderRadius,
    required this.isLight,
    required this.shaderActive,
    required this.clear,
  });

  final double borderRadius;
  final bool isLight;
  final bool shaderActive;
  final bool clear;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final radius = math.min(borderRadius, size.shortestSide / 2);

    if (!shaderActive && !clear) {
      // Soft curved top highlight simulating overhead liquid glass reflection.
      final sheenRect = Rect.fromLTWH(0, 0, size.width, size.height * 0.55);
      final sheenPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: isLight ? 0.36 : 0.14),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(sheenRect);
      canvas.drawRect(sheenRect, sheenPaint);
    }

    if (!shaderActive) {
      // Subtle inner specular bezel ring on Skia/fallback backends.
      final innerRRect = RRect.fromRectAndRadius(
        rect.deflate(1.25),
        Radius.circular(math.max(0.0, radius - 1.25)),
      );
      final innerPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const [0.0, 0.28, 0.55, 0.82, 1.0],
          colors: clear
              ? [
                  Colors.white.withValues(alpha: isLight ? 0.60 : 0.34),
                  Colors.white.withValues(alpha: 0.16),
                  Colors.white.withValues(alpha: 0.04),
                  Colors.white.withValues(alpha: 0.12),
                  Colors.white.withValues(alpha: isLight ? 0.42 : 0.24),
                ]
              : isLight
                  ? [
                      Colors.white.withValues(alpha: 0.88),
                      const Color(0xFFD6F0FF).withValues(alpha: 0.30),
                      Colors.white.withValues(alpha: 0.06),
                      const Color(0xFFFFDCE8).withValues(alpha: 0.22),
                      Colors.white.withValues(alpha: 0.56),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.42),
                      const Color(0xFF9BE7FF).withValues(alpha: 0.16),
                      Colors.white.withValues(alpha: 0.04),
                      const Color(0xFFFF9EC2).withValues(alpha: 0.12),
                      Colors.white.withValues(alpha: 0.24),
                    ],
        ).createShader(rect);
      canvas.drawRRect(innerRRect, innerPaint);
    }

    // Crisp vector hairline outline to sharpen the rounded silhouette.
    final strokeWidth = shaderActive ? 0.8 : 0.9;
    final outerRRect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth / 2),
      Radius.circular(math.max(0.0, radius - strokeWidth / 2)),
    );
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isLight
            ? [
                Colors.white.withValues(alpha: shaderActive ? 0.55 : 0.92),
                (clear ? Colors.white : const Color(0xFF211A25))
                    .withValues(alpha: shaderActive ? 0.10 : 0.12),
                Colors.white.withValues(alpha: shaderActive ? 0.32 : 0.65),
              ]
            : [
                Colors.white.withValues(alpha: shaderActive ? 0.30 : 0.46),
                Colors.white.withValues(alpha: shaderActive ? 0.08 : 0.10),
                Colors.white.withValues(alpha: shaderActive ? 0.20 : 0.28),
              ],
      ).createShader(rect);
    canvas.drawRRect(outerRRect, rimPaint);
  }

  @override
  bool shouldRepaint(_LiquidGlassRimPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.isLight != isLight ||
      oldDelegate.shaderActive != shaderActive ||
      oldDelegate.clear != clear;
}
