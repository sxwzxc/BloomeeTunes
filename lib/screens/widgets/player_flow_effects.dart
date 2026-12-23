part of 'player_flow.dart';

class PlayerCoverShadow extends StatelessWidget {
  const PlayerCoverShadow({
    super.key,
    required this.child,
    this.radius = 20,
    this.feathered = false,
    this.disc = false,
  });

  final Widget child;
  final double radius;
  final bool feathered, disc;

  @override
  Widget build(BuildContext context) {
    final mode = PlayerLighting.modeOf(context);
    if (mode == PlayerFlowMode.obsidian ||
        (mode == PlayerFlowMode.bloom && feathered)) {
      return child;
    }
    final light = PlayerColors.of(context).light;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: disc ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: disc ? null : BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: light ? .23 : .43),
            blurRadius: feathered ? 26 : 24,
            offset: const Offset(0, 12),
            spreadRadius: feathered ? -10 : -3,
          ),
        ],
      ),
      child: child,
    );
  }
}

FlowColors _flowPalette(PlayerTheme theme, PlayerColors tone, FlowColors? art) {
  final mode = theme.activeMode;
  final light = tone.light;
  final custom = theme.source == PlayerBackgroundSource.custom;
  Color swatch(int i) => Color(0xff000000 | theme.colors[i]);
  final source = custom
      ? (
          swatch(0),
          swatch(1),
          swatch(2),
          Color.lerp(swatch(0), tone.base, .67)!
        )
      : art;
  if (mode == PlayerFlowMode.classic) {
    final (a, b, c, d) = source ??
        (theme.source == PlayerBackgroundSource.artwork
            ? tone.artworkFallback
            : tone.defaults);
    final fit = art != null ? tone.fitArtwork : tone.fit;
    return (fit(a), fit(b), fit(c), fit(d));
  }

  final preset = switch (mode) {
    PlayerFlowMode.aurora => light
        ? const (
            Color(0xff82baff),
            Color(0xffc39bff),
            Color(0xffff90ba),
            Color(0xfffff4fb)
          )
        : const (
            Color(0xff1a2b6d),
            Color(0xff5b2c82),
            Color(0xffc84b89),
            Color(0xff0e1329)
          ),
    PlayerFlowMode.obsidian => light
        ? const (
            Color(0xffff89bb),
            Color(0xffb198ef),
            Color(0xffdec6f4),
            Color(0xfff7f6ff)
          )
        : const (
            Color(0xffe85d9e),
            Color(0xff3b1d5e),
            Color(0xff271443),
            Color(0xff070812)
          ),
    PlayerFlowMode.bloom => light
        ? const (
            Color(0xff71bfff),
            Color(0xffbb96ff),
            Color(0xffff86bf),
            Color(0xfffaf5ff)
          )
        : const (
            Color(0xff2368ff),
            Color(0xff8844ff),
            Color(0xffff4d97),
            Color(0xff120b24)
          ),
    PlayerFlowMode.classic => tone.defaults,
  };
  if (source == null) return preset;

  Color pigment(Color color) {
    if (custom) return tone.fitArtwork(color);
    final hsl = HSLColor.fromColor(color);
    return tone.fitArtwork(hsl
        .withSaturation(hsl.saturation.clamp(.7, .9))
        .withLightness(hsl.lightness.clamp(.24, .35))
        .toColor());
  }

  return (
    pigment(source.$1),
    pigment(source.$2),
    pigment(source.$3),
    preset.$4
  );
}

class _AuroraPainter extends CustomPainter {
  _AuroraPainter(this.frame, this.light) : super(repaint: frame);
  final ValueNotifier<PlayerLightFrame> frame;
  final bool light;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = frame.value.time * 2 * math.pi / 18;
    final (top, mid, bottom, base) = frame.value.palette;
    final bounds = Offset.zero & size;
    canvas.drawRect(bounds, Paint()..color = base);
    // A smooth radial falloff includes the diffusion and scrim in each stop.
    // The ellipses stay separated vertically even on a wide desktop.
    canvas.save();
    final aspect = (size.height / size.width).clamp(1.35, 2.6);
    canvas.scale(size.width, size.height / aspect);
    final rect = Rect.fromLTWH(0, 0, 1, aspect);
    final paint = Paint();
    void blob(Color source, double x, double y, double radius, double opacity) {
      final color =
          Color.lerp(source, light ? Colors.white : Colors.black, .22)!;
      paint.shader = ui.Gradient.radial(Offset(x, aspect * y), radius, [
        for (final a in const [1.0, .93, .69, .36, .10, .0])
          color.withValues(alpha: a * opacity),
      ], const [
        0,
        .17,
        .38,
        .60,
        .81,
        1
      ]);
      canvas.drawRect(rect, paint);
    }

    final sin = math.sin(t), cos = math.cos(t);
    blob(top, .5 + .2 * sin, .15, .95, .90);
    blob(mid, .5 - .25 * cos, .52, .85, .85);
    blob(bottom, .6 + .15 * sin, .88 + .05 * cos, .90, .85);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AuroraPainter old) =>
      frame != old.frame || light != old.light;
}

class _HorizonPainter extends CustomPainter {
  _HorizonPainter(this.frame, this.light, this.sideBySide)
      : super(repaint: frame);
  final ValueNotifier<PlayerLightFrame> frame;
  final bool light, sideBySide;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final (core, rim, haze, base) = frame.value.palette;
    final energy = frame.value.bass;
    final breath = math.sin(frame.value.time * .8);
    final scale = 1 + .12 * energy + .045 * breath;
    final opacity = (.55 + .25 * energy + .045 * breath).clamp(0.0, .85);
    final bounds = Offset.zero & size;
    canvas.drawRect(bounds, Paint()..color = base);
    // Bound the brightest point beneath the translucent white card at full bass.
    final center = light
        ? core
        : Color.lerp(core, base, math.max(0.0, 1 - .62 / opacity))!;
    // In a two-column player the controls sit well above the bottom edge.
    final wide = sideBySide && size.aspectRatio > 1.15;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.translate(
        size.width * (wide ? .61 : .5), size.height * (wide ? .76 : 1.03));
    canvas.scale(
        size.width * (wide ? .54 : .95) * scale, size.height * .45 * scale);
    canvas.drawRect(
        const Rect.fromLTRB(-1, -1, 1, 1),
        Paint()
          ..shader = ui.Gradient.radial(Offset.zero, 1, [
            center.withValues(alpha: opacity),
            rim.withValues(alpha: opacity * .92),
            haze.withValues(alpha: opacity * .4),
            haze.withValues(alpha: 0),
          ], const [
            0,
            .45,
            .72,
            1
          ]));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HorizonPainter old) =>
      frame != old.frame || light != old.light || sideBySide != old.sideBySide;
}
