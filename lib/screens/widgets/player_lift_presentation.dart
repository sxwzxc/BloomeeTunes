import 'dart:ui' show lerpDouble;

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'player_view_activity.dart';

enum PlayerLiftPart { miniSurface, miniCover, fullCover, miniTime, fullTime }

double motionInterval(double t, double begin, double end) =>
    ((t - begin) / (end - begin)).clamp(0.0, 1.0);

class PlayerLiftPresentation extends InheritedWidget {
  const PlayerLiftPresentation(
      {required this.scene, required super.child, super.key});

  final PlayerLiftScene scene;

  static PlayerLiftScene? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PlayerLiftPresentation>()
      ?.scene;

  @override
  bool updateShouldNotify(PlayerLiftPresentation oldWidget) =>
      scene != oldWidget.scene;
}

class PlayerLiftScene {
  final root = GlobalKey();
  final _anchors = {
    for (final part in PlayerLiftPart.values) part: GlobalKey()
  };
  final progress = ValueNotifier<double?>(null);
  bool sharedCover = false;

  GlobalKey anchor(PlayerLiftPart part) => _anchors[part]!;

  Rect? rect(PlayerLiftPart part) {
    final parent = root.currentContext?.findRenderObject();
    final target = anchor(part).currentContext?.findRenderObject();
    if (parent is! RenderBox ||
        target is! RenderBox ||
        !target.hasSize ||
        target.size.isEmpty ||
        !target.attached) return null;
    final result =
        target.localToGlobal(Offset.zero, ancestor: parent) & target.size;
    return result.isFinite ? result : null;
  }

  void dispose() => progress.dispose();
}

/// Keeps the real endpoint mounted and measured. The overlay owns any copy
/// in flight, and the copies never expose their own input or semantics.
class PlayerLiftPhase extends StatelessWidget {
  const PlayerLiftPhase(
      {super.key, this.anchor, required this.alpha, required this.child});

  final PlayerLiftPart? anchor;
  final double Function(double) alpha;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scene = PlayerLiftPresentation.of(context);
    if (scene == null) return child;
    return ValueListenableBuilder<double?>(
      key: anchor == null ? null : scene.anchor(anchor!),
      valueListenable: scene.progress,
      child: child,
      builder: (context, progress, child) => Opacity(
        opacity: progress == null ||
                (anchor == PlayerLiftPart.miniCover && !scene.sharedCover)
            ? 1
            : alpha(progress),
        child: child,
      ),
    );
  }
}

class PlayerLiftFlight {
  const PlayerLiftFlight(
      {required this.track,
      required this.miniSurface,
      required this.miniCover,
      required this.fullCover,
      this.miniTime,
      this.fullTime});
  final Track track;
  final Rect miniSurface, miniCover;
  final Rect? fullCover;
  final Rect? miniTime, fullTime;

  double get extent => miniSurface.top;

  RRect surface(double t, Size size) {
    final bounds = Rect.lerp(miniSurface, Offset.zero & size, t)!;
    final radius =
        lerpDouble(AsterTuneTheme.miniRadius, 0, motionInterval(t, .12, .85))!;
    return RRect.fromRectAndRadius(bounds, Radius.circular(radius));
  }
}

class PlayerLiftClip extends CustomClipper<RRect> {
  const PlayerLiftClip(this.flight, this.progress);
  final PlayerLiftFlight flight;
  final double progress;
  @override
  RRect getClip(Size size) => flight.surface(progress, size);
  @override
  bool shouldReclip(PlayerLiftClip old) =>
      old.progress != progress || old.flight != flight;
}

class PlayerLiftArtwork extends StatefulWidget {
  const PlayerLiftArtwork(
      {super.key, required this.flight, required this.progress});
  final PlayerLiftFlight flight;
  final ValueListenable<double?> progress;

  @override
  State<PlayerLiftArtwork> createState() => _PlayerLiftArtworkState();
}

class _PlayerLiftArtworkState extends State<PlayerLiftArtwork> {
  late Widget _cover = _image();

  Widget _image() {
    final thumbnail = widget.flight.track.thumbnail;
    return RepaintBoundary(
        child: LoadImageCached.deterministic(
      imageUrl: thumbnail.url.isEmpty ? thumbnail.urlLow ?? '' : thumbnail.url,
      fallbackUrl: thumbnail.urlLow,
      fit: BoxFit.cover,
    ));
  }

  @override
  void didUpdateWidget(covariant PlayerLiftArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flight.track.thumbnail != widget.flight.track.thumbnail)
      _cover = _image();
  }

  @override
  Widget build(BuildContext context) {
    final colors = PlayerColors.of(context);
    final player = context.read<BloomeePlayerCubit>();
    final flight = widget.flight;
    final timePaint = flight.miniTime == null || flight.fullTime == null
        ? null
        : RepaintBoundary(
            child: StreamBuilder<ProgressBarStreams>(
              stream: PlayerViewActivity.canUpdate(context)
                  ? player.progressStreams : null,
              initialData: player.progressSnapshot,
              builder: (context, snapshot) {
                final sample = snapshot.data!;
                final total = sample.duration.inMicroseconds;
                final ratio = total <= 0 ? 0.0 :
                    (sample.position.inMicroseconds / total).clamp(0.0, 1.0);
                return CustomPaint(
                  painter: _LiftTimePainter(ratio, colors.accent, colors.secondary),
                );
              },
            ),
          );
    return IgnorePointer(
        child: ExcludeSemantics(
            child: ValueListenableBuilder<double?>(
        valueListenable: widget.progress,
        child: flight.fullCover == null ? null : _cover,
        builder: (context, value, child) {
          if (value == null || value <= 0 || value >= 1) {
            return const SizedBox.shrink();
          }
          final coverRect = flight.fullCover == null
              ? null
              : Rect.lerp(flight.miniCover, flight.fullCover, value);
          final time = timePaint == null
              ? null
              : Rect.lerp(flight.miniTime, flight.fullTime,
                  motionInterval(value, .32, .84));
          return Stack(children: [
            if (coverRect != null)
              Positioned.fromRect(
                  rect: coverRect,
                  child: ClipRRect(
                    key: const ValueKey('player-lift-shared-artwork'),
                    borderRadius:
                        BorderRadius.circular(lerpDouble(10, 20, value)!),
                    child: child,
                  )),
            if (time != null)
              Positioned.fromRect(rect: time, child: timePaint!),
          ]);
        },
    )));
  }
}

class _LiftTimePainter extends CustomPainter {
  const _LiftTimePainter(this.ratio, this.active, this.rest);
  final double ratio;
  final Color active, rest;
  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final paint = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, y), Offset(size.width, y),
        paint..color = rest.withValues(alpha: .28));
    if (ratio > 0)
      canvas.drawLine(
          Offset(0, y), Offset(size.width * ratio, y), paint..color = active);
  }

  @override
  bool shouldRepaint(_LiftTimePainter old) =>
      ratio != old.ratio || active != old.active || rest != old.rest;
}
