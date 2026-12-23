import 'dart:async';

import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/screen/player_screen.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/screens/widgets/window_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'interaction_motion.dart';

class PlayerLift extends InheritedWidget {
  const PlayerLift({super.key, required this.start, required super.child});
  final MotionDrag? Function(bool opening) start;

  static PlayerLift? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerLift>();

  @override
  bool updateShouldNotify(PlayerLift oldWidget) => false;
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
    _position = MotionPosition(this);
    _overlay.cancelPlayerPreview = _cancelPreview;
    _lifecycle = AppLifecycleListener(onInactive: _cancelPreview);
    final mini = context.read<MiniPlayerCubit>();
    if (mini.state.isVisible) {
      _prepareAfterPlaybackSettles();
    } else {
      _miniSubscription = mini.stream.listen((state) {
        if (state.isVisible) {
          _prepareAfterPlaybackSettles();
          _miniSubscription?.cancel();
          _miniSubscription = null;
        }
      });
    }
  }

  void _prepareAfterPlaybackSettles() {
    if (_prepared || _preparationScheduled) return;
    _preparationScheduled = true;
    // Do not use scheduleTask(Priority.idle): a continuously animated mini
    // player can starve idle tasks. This is one cancellable, bounded warm-up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _prepared) return;
      _preparationTimer = Timer(const Duration(milliseconds: 120), () {
        if (mounted && !_prepared) setState(() => _prepared = true);
      });
    });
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
      setState(() => _prepared = _rendered = _preview = true);
    }
    final drag = _position.drag(
      source: opening ? _height : 0,
      target: opening ? 0 : _height,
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
        });
        _restorePreviewFocus();
      },
    );
    return drag;
  }

  void _onVisibility(bool visible) {
    _preparationTimer?.cancel();
    if (visible) {
      _sourceFocus =
          _preview ? _previewFocus : FocusManager.instance.primaryFocus;
      _sourceFocus?.unfocus();
    }
    final target = visible ? 0.0 : _height;
    _previewFocus = null;
    final snapshot =
        !_preview && !kIsWeb && !_reduced && _position.value != target;
    setState(() {
      _requested = visible;
      _preview = false;
      if (visible) _prepared = _rendered = true;
      if (!visible) _immersive = false;
    });
    _transitionSnapshot.allowSnapshotting = snapshot;
    _position.settle(target, reduced: _reduced, onDone: () {
      _transitionSnapshot.allowSnapshotting = false;
      setState(() => _rendered = _immersive = visible);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _requested != visible || _preview) return;
        if (visible) {
          _playerFocus.requestFocus();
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
    _playerFocus.dispose();
    _transitionSnapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<PlayerOverlayCubit, bool>(
      listener: (context, visible) => _onVisibility(visible),
      child: PlayerLift(
          start: _startLift,
          child: Stack(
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
                                  child: ImmersiveCaption(
                                    enabled: _immersive,
                                    child: ListenableBuilder(
                                      listenable: _position,
                                      builder: (context, child) =>
                                          Transform.translate(
                                              offset:
                                                  Offset(0, _position.value),
                                              child: child),
                                      // No full-screen opacity layer. The opaque player
                                      // can be retained and composited as one translated
                                      // layer.
                                      child: SnapshotWidget(
                                        controller: _transitionSnapshot,
                                        mode: SnapshotMode.permissive,
                                        autoresize: true,
                                        child: RepaintBoundary(
                                          child: Theme(
                                            data: AppTheme.playbackThemeOf(
                                                context),
                                            child: const AudioPlayerView(),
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
          )),
    );
  }
}
