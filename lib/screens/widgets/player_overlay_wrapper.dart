import 'dart:async';

import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/utils/artwork_glow_color.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/screens/widgets/window_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'interaction_motion.dart';
import 'player_lift_presentation.dart';

class PlayerLift extends InheritedWidget {
  const PlayerLift({
    super.key,
    required this.start,
    required this.openingPreview,
    this.sourceVisible = true,
    required super.child,
  });
  final MotionDrag? Function(bool opening) start;
  final bool openingPreview;
  final bool sourceVisible;

  static PlayerLift? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerLift>();

  @override
  bool updateShouldNotify(PlayerLift oldWidget) =>
      openingPreview != oldWidget.openingPreview ||
      sourceVisible != oldWidget.sourceVisible;
}

/// Owns player preparation and transitions independently of navigation rebuilds.
/// The screen stays mounted after preparation; only its composited layer moves.
class PlayerOverlayWrapper extends StatefulWidget {
  final Widget child;
  const PlayerOverlayWrapper({super.key, required this.child});

  @override
  State<PlayerOverlayWrapper> createState() => _PlayerOverlayWrapperState();
}

class _PlayerOverlayWrapperState extends State<PlayerOverlayWrapper>
    with SingleTickerProviderStateMixin {
  late final MotionPosition _position;
  late final PlayerOverlayCubit _overlay;
  late final AppLifecycleListener _lifecycle;
  late final MiniPlayerCubit _mini;
  final _scene = PlayerLiftScene();
  PlayerLiftFlight? _flight;
  PlayerLiftArtwork? _flightArtwork;
  double _height = 0;
  double _width = 0;
  bool _preview = false;
  bool _reduced = false;
  final _playerFocus = FocusScopeNode(debugLabel: 'Player');
  FocusNode? _sourceFocus;
  FocusNode? _previewFocus;
  final SnapshotController _transitionSnapshot = SnapshotController();
  StreamSubscription<MiniPlayerState>? _miniSubscription;
  bool _prepared = false;
  bool _rendered = false;
  bool _requested = false;
  bool _preparationScheduled = false;
  bool _visualsEnabled = true;
  String? _warmedArtworkUrl;

  bool get _freezeDecorativeVisuals =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// The player draws behind the desktop title bar only while it fully
  /// covers the window. Switching relays out the app beneath, which must not
  /// happen while that app is still visible.
  bool _immersive = false;
  Timer? _preparationTimer;

  @override
  void initState() {
    super.initState();
    _overlay = context.read<PlayerOverlayCubit>();
    _requested = _overlay.state;
    _prepared = _rendered = _immersive = _requested;
    _position = MotionPosition(this)..addListener(_updateFlight);
    _overlay.cancelPlayerPreview = _cancelPreview;
    _lifecycle = AppLifecycleListener(onInactive: _cancelPreview);
    _mini = context.read<MiniPlayerCubit>();
    if (_mini.state.isVisible) _prepareAfterPlaybackSettles();
    _miniSubscription = _mini.stream.listen((state) {
      if (state.isVisible) _prepareAfterPlaybackSettles();
      if (_flight != null &&
          (!state.isVisible || state.track?.id != _flight!.track.id)) {
        setState(_clearFlight);
      }
    });
  }

  void _captureFlight() {
    final media = MediaQuery.of(context);
    if (!mobileMotionPlatform ||
        _reduced ||
        media.highContrast ||
        media.orientation != Orientation.portrait ||
        media.size.width > 800 ||
        media.textScaler.scale(14) > 21 ||
        media.size.height < 620) return;
    final track = _mini.state.track;
    if (track == null ||
        !_mini.state.isVisible ||
        (track.thumbnail.url.isEmpty &&
            (track.thumbnail.urlLow?.isEmpty ?? true))) return;
    final surface = _scene.rect(PlayerLiftPart.miniSurface);
    final start = _scene.rect(PlayerLiftPart.miniCover);
    final displacement = Offset(0, _position.value);
    final end = _scene.rect(PlayerLiftPart.fullCover)?.shift(-displacement);
    final pureVisual = _prepared &&
        context
                .read<VisualizerCubit?>()
                ?.state[VisualSurface.player]
                .playerMode ==
            PlayerVisualMode.visualizer;
    if (start == null ||
        (end == null && !pureVisual) ||
        surface == null ||
        surface.top < _height / 2 ||
        surface.top >= _height ||
        !surface.contains(start.center) ||
        (end != null && !end.overlaps(Offset.zero & media.size))) return;
    _scene.sharedCover = end != null;
    final flight = _flight = PlayerLiftFlight(
        track: track,
        miniSurface: surface,
        miniCover: start,
        fullCover: end,
        miniTime: _scene.rect(PlayerLiftPart.miniTime),
        fullTime: _scene.rect(PlayerLiftPart.fullTime)?.shift(-displacement));
    _flightArtwork =
        PlayerLiftArtwork(flight: flight, progress: _scene.progress);
    _updateFlight();
  }

  void _updateFlight() {
    final flight = _flight;
    if (flight == null || flight.extent <= 0) return;
    final travel = _closedPosition;
    final p = (1 - _position.value / travel).clamp(0.0, 1.0);
    _scene.progress.value = p > 0 && p < 1 ? p : null;
  }

  double get _closedPosition => _flight?.extent ?? _height;

  void _clearFlight() {
    _flight = null;
    _flightArtwork = null;
    _scene.sharedCover = false;
    _scene.progress.value = null;
  }

  void _prepareAfterPlaybackSettles() {
    if (_prepared || _preparationScheduled) return;
    _preparationScheduled = true;
    // Do not use scheduleTask(Priority.idle): a continuously animated mini
    // player can starve idle tasks. This is one cancellable, bounded warm-up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _prepared) return;
      _preparationTimer = Timer(const Duration(milliseconds: 120), () {
        if (!mounted || _prepared) return;
        setState(() => _prepared = true);
      });
    });
  }

  Future<void> _warmPlayerArtwork() async {
    final thumbnail = context
        .read<BloomeePlayerCubit>()
        .bloomeePlayer
        .currentTrackInfo
        .thumbnail;
    final imageUrl = thumbnail.urlHigh ?? thumbnail.url;
    final fallbackUrl = thumbnail.urlLow ?? thumbnail.url;
    if (imageUrl.isEmpty || imageUrl == _warmedArtworkUrl) return;

    final providers = localArtworkProviders(imageUrl, fallbackUrl);
    if (providers.isEmpty) return;
    _warmedArtworkUrl = imageUrl;
    final provider = ResizeImage.resizeIfNeeded(500, null, providers.first);
    _warmedArtworkUrl = imageUrl;
    try {
      await Future.wait<void>([
        ArtworkGlowColor.colors(imageUrl).then<void>((_) {}),
        precacheImage(provider, context),
      ]);
    } catch (_) {
      // Artwork is optional; a failed warm-up must not affect opening playback.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    final size = MediaQuery.sizeOf(context);
    if (_height != size.height || _width != size.width) {
      _height = size.height;
      _width = size.width;
      _transitionSnapshot.allowSnapshotting = false;
      if (_preview) _restorePreviewFocus();
      _preview = false;
      _clearFlight();
      _rendered = _immersive = _requested;
      _position.reset(_requested ? 0 : _height);
    }
    if (ModalRoute.isCurrentOf(context) == false && _preview) _cancelPreview();
  }

  bool _cancelPreview() {
    if (!_preview) return false;
    setState(() {
      _preview = false;
      _rendered = _immersive = _requested;
      if (_freezeDecorativeVisuals) _visualsEnabled = true;
      _clearFlight();
    });
    _position.reset(_requested ? 0 : _height);
    _restorePreviewFocus();
    return true;
  }

  void _restorePreviewFocus() {
    final focus = _previewFocus;
    final shown = _requested;
    _previewFocus = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_preview &&
          _requested == shown &&
          focus?.context != null &&
          ModalRoute.isCurrentOf(context) != false) focus?.requestFocus();
    });
  }

  bool _canLift(bool opening) =>
      mounted &&
      _overlay.state != opening &&
      ModalRoute.isCurrentOf(context) != false &&
      (!opening || context.read<MiniPlayerCubit>().state.isVisible);

  MotionDrag? _startLift(bool opening) {
    if (_requested == opening || !_canLift(opening) || _height <= 0) {
      return null;
    }
    _transitionSnapshot.allowSnapshotting = false;
    if (!_preview) {
      _previewFocus = FocusManager.instance.primaryFocus;
      _preparationTimer?.cancel();
      if (!_position.settling) {
        _captureFlight();
        if (opening && _flight != null) _position.reset(_closedPosition);
      }
      setState(() => _prepared = _rendered = _preview = true);
    }
    final closed = _closedPosition;
    final drag = _position.drag(
      source: opening ? closed : 0,
      target: opening ? 0 : closed,
      direction: opening ? -1 : 1,
      rule: MotionRule.panel,
      reduced: _reduced,
      valid: () => _canLift(opening),
      commit: opening ? _overlay.showPlayer : _overlay.hidePlayer,
      restored: () {
        if (!mounted) return;
        setState(() {
          _preview = false;
          _rendered = _requested;
          _clearFlight();
        });
        if (!_requested) _position.reset(_height);
        _restorePreviewFocus();
      },
    );
    return drag;
  }

  void _onVisibility(bool visible) {
    _preparationTimer?.cancel();
    if (_freezeDecorativeVisuals) _visualsEnabled = false;
    if (visible) {
      _sourceFocus =
          _preview ? _previewFocus : FocusManager.instance.primaryFocus;
      _sourceFocus?.unfocus();
    }
    if (!_preview &&
        !_position.settling &&
        _position.value != (visible ? 0 : _closedPosition)) {
      _captureFlight();
      if (visible && _flight != null) _position.reset(_closedPosition);
    }
    final target = visible ? 0.0 : _closedPosition;
    _previewFocus = null;
    final snapshot = !_preview &&
        _flight == null &&
        !kIsWeb &&
        !_reduced &&
        _position.value != target;
    setState(() {
      _requested = visible;
      _preview = false;
      if (visible) _prepared = _rendered = true;
      if (!visible) _immersive = false;
    });
    _transitionSnapshot.allowSnapshotting = snapshot;
    _position.settle(target, reduced: _reduced, onDone: () {
      _transitionSnapshot.allowSnapshotting = false;
      setState(() {
        _rendered = _immersive = visible;
        if (_freezeDecorativeVisuals) _visualsEnabled = true;
        _clearFlight();
      });
      if (!visible) _position.reset(_height);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _requested != visible || _preview) return;
        if (visible) {
          _playerFocus.requestFocus();
          // Artwork decoding and palette extraction are optional warm-up work.
          // Start them after the first visible player frame has been presented
          // so opening the player does not compete with its critical path.
          if (_freezeDecorativeVisuals) unawaited(_warmPlayerArtwork());
        } else if (_sourceFocus?.context != null) {
          _sourceFocus?.requestFocus();
        }
      });
    });
  }

  @override
  void dispose() {
    _preparationTimer?.cancel();
    _miniSubscription?.cancel();
    _overlay.cancelPlayerPreview = null;
    _lifecycle.dispose();
    _position.dispose();
    _scene.dispose();
    _playerFocus.dispose();
    _transitionSnapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Windows playback is a settled desktop surface. Keep it out of the
    // lift/snapshot/translate presentation once it is visible. Those layers
    // are useful for the mobile mini-player handoff, but a continuously
    // repainted desktop surface can make the compositor re-raster the whole
    // page and show one-pixel transport jitter.
    final stableWindowsPlayer = _freezeDecorativeVisuals &&
        _requested &&
        _rendered &&
        !_preview &&
        !_position.settling &&
        _flight == null;
    return BlocListener<PlayerOverlayCubit, bool>(
      listener: (context, visible) => _onVisibility(visible),
      child: PlayerLiftPresentation(
          scene: _scene,
          child: PlayerLift(
              start: _startLift,
              openingPreview: _preview && !_requested,
              sourceVisible: !_immersive,
              child: Stack(
                key: _scene.root,
                fit: StackFit.expand,
                children: [
                  // A covered library/mini player must not keep ticking behind the
                  // moving screen. Its state and navigation remain intact.
                  IgnorePointer(
                    ignoring: _rendered,
                    child: ExcludeFocus(
                      excluding: _rendered,
                      child: ExcludeSemantics(
                        excluding: _rendered,
                        child: TickerMode(
                          enabled: !_rendered,
                          child: PlayerViewActivity(
                            active: !_rendered,
                            child: RepaintBoundary(child: widget.child),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_prepared)
                    Offstage(
                      offstage: !_rendered,
                      child: IgnorePointer(
                        ignoring: !_requested || _preview,
                        child: ExcludeFocus(
                          excluding: !_requested || _preview,
                          child: ExcludeSemantics(
                              excluding: !_requested || _preview,
                              child: FocusScope(
                                  node: _playerFocus,
                                  child: TickerMode(
                                    enabled: _rendered,
                                    child: PlayerViewActivity(
                                      active: _rendered,
                                      visualsEnabled: _visualsEnabled,
                                      child: ImmersiveCaption(
                                        enabled: _immersive,
                                        child: ListenableBuilder(
                                          listenable: _position,
                                          builder: (context, child) {
                                            final t = _scene.progress.value;
                                            final flight = _flight;
                                            final presenting =
                                                flight != null && t != null;
                                            final atMiniEndpoint =
                                                flight != null &&
                                                    t == null &&
                                                    _position.value >=
                                                        flight.extent;
                                            final tone = !presenting
                                                ? null
                                                : PlayerColors.resolve(
                                                    context,
                                                    context
                                                        .read<SettingsCubit>()
                                                        .state
                                                        .playerTheme
                                                        .tone);
                                            return ClipRRect(
                                              clipBehavior: presenting
                                                  ? Clip.antiAlias
                                                  : Clip.none,
                                              clipper: presenting
                                                  ? PlayerLiftClip(flight, t)
                                                  : null,
                                              child: Stack(
                                                  fit: StackFit.expand,
                                                  children: [
                                                    if (presenting)
                                                      Positioned.fill(
                                                          child: ColoredBox(
                                                              color: Color.lerp(
                                                                  AsterTuneTheme.of(
                                                                          context)
                                                                      .colors
                                                                      .surfaceContainerLow,
                                                                  tone!.base,
                                                                  motionInterval(
                                                                      t,
                                                                      .12,
                                                                      .52))!)),
                                                    Transform.translate(
                                                        key: const ValueKey(
                                                            'player-lift-layer'),
                                                        offset: Offset(
                                                            0, _position.value),
                                                        child: Opacity(
                                                            opacity:
                                                                atMiniEndpoint
                                                                    ? 0
                                                                    : 1,
                                                            child: child)),
                                                    if (presenting)
                                                      Positioned.fill(
                                                          child: PlayerColorScope(
                                                              colors: tone!,
                                                              child:
                                                                  _flightArtwork!)),
                                                  ]),
                                            );
                                          },
                                          // No full-screen opacity layer. The opaque player
                                          // can be retained and composited as one translated
                                          // layer.
                                          child: stableWindowsPlayer
                                              ? RepaintBoundary(
                                                  child: Theme(
                                                    data: AppTheme
                                                        .playbackThemeOf(
                                                            context),
                                                    child:
                                                        const AudioPlayerView(),
                                                  ),
                                                )
                                              : SnapshotWidget(
                                                  controller:
                                                      _transitionSnapshot,
                                                  mode: SnapshotMode.permissive,
                                                  autoresize: true,
                                                  child: RepaintBoundary(
                                                    child: Theme(
                                                      data: AppTheme
                                                          .playbackThemeOf(
                                                              context),
                                                      child:
                                                          const AudioPlayerView(),
                                                    ),
                                                  ),
                                                ),
                                        ),
                                      ),
                                    ),
                                  ))),
                        ),
                      ),
                    ),
                  if (_preview)
                    Positioned.fill(
                        child: MotionRegion(
                      vertical: true,
                      axisOnHold: Axis.vertical,
                      hold: () =>
                          _position.settling ? _startLift(!_requested) : null,
                      start: (_, __) => null,
                      behavior: HitTestBehavior.opaque,
                      child: const SizedBox.expand(),
                    )),
                ],
              ))),
    );
  }
}
