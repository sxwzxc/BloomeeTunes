import 'package:flutter/material.dart';
import 'package:Bloomee/core/constants/app_brand.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:icons_plus/icons_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:math';

import 'setting_shared_widgets.dart';

class About extends StatefulWidget {
  const About({super.key});

  @override
  State<About> createState() => _AboutState();
}

class _AboutState extends State<About> {
  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final paneBar = SettingsPane.appBar(context, l10n.settingsAbout);
    if (paneBar != null) {
      return Scaffold(
        backgroundColor: AppTheme.colorsOf(context).surface,
        appBar: paneBar,
        body: ListView(
          padding: settingsPagePadding(context),
          children: [
            _buildInfoCard(context, l10n),
            const SizedBox(height: 24),
            _buildSupportSection(l10n),
            const SizedBox(height: 24),
            _buildFooter(l10n),
          ],
        ),
      );
    }
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Stack(
        alignment: Alignment.center,
        children: [
          const Positioned.fill(
              child: RepaintBoundary(child: ParticleBackground())),
          const Positioned.fill(
              child: RepaintBoundary(child: AnimatedWaveform())),
          Center(
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(maxWidth: 480), // Responsive constraint
              child: SafeArea(
                child: CustomScrollView(
                  slivers: [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Spacer(),
                            RepaintBoundary(
                                child: _buildInfoCard(context, l10n)),
                            const SizedBox(height: 50),
                            RepaintBoundary(child: _buildSupportSection(l10n)),
                            const Spacer(),
                            // Footer moved to bottom of screen
                            const SizedBox(height: 12),
                            RepaintBoundary(child: _buildFooter(l10n)),
                            const SizedBox(height: 12),
                          ],
                        ),
                      ),
                    )
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCard(BuildContext context, AppLocalizations l10n) {
    final colors = AppTheme.colorsOf(context);
    final theme = AsterTuneTheme.of(context);
    final titleGradient = theme.isDark
        ? theme.accent
        : LinearGradient(colors: [colors.primary, colors.secondary]);
    return AsterTuneGlassPanel(
      glass: theme.card,
      radius: AsterTuneTheme.cardRadius,
      shadow: theme.cardShadow,
      blur: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(AppBrand.icon, width: 64, height: 64),
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: ShaderMask(
                blendMode: BlendMode.srcIn,
                shaderCallback: (bounds) => titleGradient.createShader(
                  Rect.fromLTWH(0, 0, bounds.width, bounds.height),
                ),
                child: const Text(
                  AppBrand.name,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'Gilroy',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              l10n.aboutCraftingSubtitle,
              style: TextStyle(
                  fontSize: 16,
                  color: colors.onSurfaceVariant,
                  fontFamily: 'Gilroy'),
            ),
            const SizedBox(height: 35),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(30),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: titleGradient,
                      boxShadow: [
                        BoxShadow(
                          color: theme.accentGlow.color,
                          blurRadius: 10,
                        ),
                      ],
                    ),
                    child: const CircleAvatar(
                        backgroundColor: Colors.transparent, radius: 10),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      '@iamhemant.in',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w500,
                        fontSize: 16,
                        fontFamily: 'Gilroy',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 35),
            // Use Wrap to prevent overflow on small screens; center wrapped items
            Wrap(
              alignment: WrapAlignment.center,
              runAlignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 12.0, // Spacing when items wrap to the next line
              spacing: 12.0, // Horizontal spacing
              children: [
                // Parent site for all Bloomeex apps
                _InfoPill(
                    icon: Icons.language,
                    text: 'Bloomeex',
                    tooltip: 'bloomeex.org',
                    onTap: () {
                      launchUrl(Uri.parse('https://bloomeex.org'),
                          mode: LaunchMode.externalApplication);
                    }),
                // Maintainer opens GitHub account
                _InfoPill(
                    icon: Icons.shield_outlined,
                    text: 'Maintainer',
                    tooltip: l10n.aboutFollowGitHub,
                    onTap: () {
                      launchUrl(Uri.parse('https://github.com/HemantKArya'),
                          mode: LaunchMode.externalApplication);
                    }),
                // Short label 'Email' opens mail composer
                _InfoPill(
                    icon: FontAwesome.x_twitter_brand,
                    text: 'Contact',
                    tooltip: l10n.aboutSendInquiry,
                    onTap: () {
                      launchUrl(
                        Uri.parse('https://x.com/iamhemantindia'),
                        mode: LaunchMode.externalApplication,
                      );
                    }),
                // Short label 'Linkedin' opens Linkedin profile
                _InfoPill(
                    icon: FontAwesome.linkedin_brand,
                    text: 'Linkedin',
                    tooltip: l10n.aboutCreativeHighlights,
                    onTap: () {
                      launchUrl(
                          Uri.parse('https://linkedin.com/in/iamhemantindia'),
                          mode: LaunchMode.externalApplication);
                    }),
              ],
            )
          ],
        ),
      ),
    );
  }

  Widget _buildSupportSection(AppLocalizations l10n) {
    final colors = AppTheme.colorsOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12.0),
          child: Text(
            l10n.aboutTipQuote,
            textAlign: TextAlign.center,
            style: TextStyle(
                color: colors.onSurfaceVariant,
                fontSize: 14,
                fontFamily: 'Gilroy'),
          ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: colors.primary,
            // slightly larger radius for a more prominent pill
            borderRadius: BorderRadius.circular(34.0),
            boxShadow: [
              BoxShadow(
                color: colors.primary.withValues(alpha: 0.25),
                blurRadius: 25,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              // increase the ink response radius to match the larger pill
              borderRadius: BorderRadius.circular(32.0),
              onTap: () {
                launchUrl(
                  Uri.parse("https://hemantkarya.github.io/BloomeeTunes/"),
                  mode: LaunchMode.externalApplication,
                );
              },
              child: Container(
                // increased padding for a larger touch target
                padding:
                    const EdgeInsets.symmetric(horizontal: 44, vertical: 16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(32.0),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(Icons.favorite, color: colors.onPrimary, size: 20),
                    const SizedBox(width: 10),
                    Flexible(
                        child: Text(
                      l10n.aboutTipButton,
                      style: TextStyle(
                        color: colors.onPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'Gilroy',
                      ),
                    )),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          l10n.aboutTipDesc,
          textAlign: TextAlign.center,
          style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 14,
              fontFamily: 'Gilroy'),
        ),
      ],
    );
  }

  Widget _buildFooter(AppLocalizations l10n) {
    final secondary = AppTheme.colorsOf(context).onSurfaceVariant;
    final embedded = SettingsPane.maybeOf(context) != null;
    final github = Text(l10n.aboutGitHub,
        style: TextStyle(color: secondary, fontSize: 12, fontFamily: 'Gilroy'));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12.0),
      child: Center(
        child: Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 18,
          runSpacing: 8,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                launchUrl(
                    Uri.parse("https://hemantkarya.github.io/BloomeeTunes/"),
                    mode: LaunchMode.externalApplication);
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(MingCute.github_fill, color: secondary, size: 16),
                  const SizedBox(width: 8),
                  if (embedded) Flexible(child: github) else github,
                ],
              ),
            ),
            FutureBuilder<PackageInfo>(
              future: _packageInfo,
              builder: (context, snapshot) {
                final ver = snapshot.hasData
                    ? 'v${snapshot.data!.version}+${snapshot.data!.buildNumber}'
                    : AppLocalizations.of(context)!.aboutVersionUnavailable;
                return Text(ver,
                    style: TextStyle(
                        color: secondary, fontSize: 12, fontFamily: 'Gilroy'));
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final IconData icon;
  final String text;
  final String? tooltip;
  final VoidCallback? onTap;
  const _InfoPill(
      {required this.icon, required this.text, this.onTap, this.tooltip});
  @override
  Widget build(BuildContext context) {
    final secondary = AppTheme.colorsOf(context).onSurfaceVariant;
    final label = Text(text,
        style: TextStyle(color: secondary, fontSize: 13, fontFamily: 'Gilroy'));
    final child = Row(
      mainAxisSize: MainAxisSize.min, // Important for Wrap widget
      children: [
        Icon(icon, color: secondary, size: 18),
        const SizedBox(width: 8),
        if (SettingsPane.maybeOf(context) != null)
          Flexible(child: label)
        else
          label,
      ],
    );

    Widget result = InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 4.0),
        child: child,
      ),
    );

    if (tooltip != null && tooltip!.isNotEmpty) {
      result = Tooltip(message: tooltip!, child: result);
    }

    if (onTap == null) return child;

    return result;
  }
}

class AnimatedWaveform extends StatefulWidget {
  const AnimatedWaveform({super.key});
  @override
  State<AnimatedWaveform> createState() => _AnimatedWaveformState();
}

class _AnimatedWaveformState extends State<AnimatedWaveform>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(vsync: this, duration: const Duration(seconds: 4))
          ..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    return CustomPaint(
      size: Size.infinite,
      painter: WaveformPainter(_controller, theme.accent),
    );
  }
}

class WaveformPainter extends CustomPainter {
  final Animation<double> animation;
  final LinearGradient accent;
  WaveformPainter(this.animation, this.accent) : super(repaint: animation);
  @override
  void paint(Canvas canvas, Size size) {
    final time = animation.value;
    final paint = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final animatedGradient = LinearGradient(colors: [
      for (final color in accent.colors) color.withValues(alpha: .38)
    ], transform: GradientRotation(2 * pi * time));
    paint.shader = animatedGradient
        .createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    final path = Path();
    for (double x = -5; x <= size.width + 5; x += 3) {
      final amp = size.height * 0.1;
      final y = size.height / 2 +
          (amp) * sin(x * 0.015 + time * 2 * pi) +
          (amp * 0.5) * sin(x * 0.025 + time * 4 * pi);
      if (x == -5) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    paint.maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant WaveformPainter oldDelegate) =>
      animation != oldDelegate.animation || accent != oldDelegate.accent;
}

class ParticleBackground extends StatefulWidget {
  const ParticleBackground({super.key});
  @override
  State<ParticleBackground> createState() => _ParticleBackgroundState();
}

class _ParticleBackgroundState extends State<ParticleBackground>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late List<Particle> _particles;
  final int _numberOfParticles = 40; // Reduced for a more subtle effect
  final Random _random = Random();
  // track time between frames for smooth motion (seconds)
  late double _lastTickSeconds;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(vsync: this, duration: const Duration(seconds: 1))
          ..repeat();
    _lastTickSeconds = DateTime.now().millisecondsSinceEpoch / 1000.0;
    _particles =
        List.generate(_numberOfParticles, (index) => _createParticle());
    _controller.addListener(_tick);
  }

  Particle _createParticle() {
    return Particle(
      position: Offset(_random.nextDouble(), _random.nextDouble()),
      radius: _random.nextDouble() * 1.5 + 0.5,
      // velocities are in normalized units per second (x: left/right, y: up/down)
      // give a gentle upward bias so particles slowly drift up the screen
      velocity: Offset((_random.nextDouble() - 0.5) * 0.01,
          -(_random.nextDouble() * 0.02 + 0.002)),
      lifespan: _random.nextDouble() * 8 + 4, // 4..12s
      isSharp: _random.nextDouble() > 0.4,
      maxLifespan: 0.0,
    )..maxLifespan = _random.nextDouble() * 8 + 4;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _tick() {
    // compute actual delta time (seconds) since last frame for smooth
    final now = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final dt = (now - _lastTickSeconds).clamp(0.0, 0.05);
    _lastTickSeconds = now;

    for (var p in _particles) {
      // decrease lifespan by real time
      p.lifespan -= dt;
      // move according to velocity (velocity is per-second)
      p.position = Offset(p.position.dx + p.velocity.dx * dt,
          p.position.dy + p.velocity.dy * dt);

      // when particle dies, respawn at bottom with new random life/velocity
      if (p.lifespan <= 0) {
        p.position =
            Offset(_random.nextDouble(), 1.02 + _random.nextDouble() * 0.06);
        p.lifespan = _random.nextDouble() * 8 + 4;
        p.maxLifespan = p.lifespan;
        // slight variation so new particle isn't identical
        p.velocity = Offset((_random.nextDouble() - 0.5) * 0.01,
            -(_random.nextDouble() * 0.02 + 0.002));
      }

      // wrap horizontally
      if (p.position.dx < -0.1) p.position = Offset(1.1, p.position.dy);
      if (p.position.dx > 1.1) p.position = Offset(-0.1, p.position.dy);
      // if particle floats too far above, move it back to bottom to keep counts stable
      if (p.position.dy < -0.2) {
        p.position = Offset(p.position.dx, 1.02 + _random.nextDouble() * 0.06);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AsterTuneBackdrop(
      child: RepaintBoundary(
          child: CustomPaint(
        size: Size.infinite,
        painter: ParticlePainter(_particles, repaint: _controller),
      )),
    );
  }
}

class ParticlePainter extends CustomPainter {
  final List<Particle> particles;
  ParticlePainter(this.particles, {Listenable? repaint})
      : super(repaint: repaint);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var p in particles) {
      final progress = 1.0 - (p.lifespan / p.maxLifespan);
      final opacity = max(0.0, -4 * (progress - 0.5) * (progress - 0.5) + 1);

      // Lower particle brightness so they don't wash out the dark background
      paint.color = Colors.white.withValues(alpha: opacity * 0.35);
      paint.maskFilter =
          p.isSharp ? null : MaskFilter.blur(BlurStyle.normal, p.radius * 2);

      canvas.drawCircle(
          Offset(p.position.dx * size.width, p.position.dy * size.height),
          p.radius,
          paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class Particle {
  Offset position;
  final double radius;
  Offset velocity;
  double lifespan;
  double maxLifespan;
  final bool isSharp;

  Particle(
      {required this.position,
      required this.radius,
      required this.velocity,
      required this.lifespan,
      required this.maxLifespan,
      required this.isSharp});
}
