import 'dart:io' as io;
import 'dart:async';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/screens/screen/home_views/timer_view.dart';
import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/desktop_controls.dart';
import 'package:Bloomee/services/desktop_surfaces.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/services/shortcut_indicator_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:Bloomee/routes/app_router.dart';
import 'package:Bloomee/l10n/app_localizations.dart';

/// A playback surface outside the player overlay. Only its background opts in:
/// focused descendants (buttons, lyrics, scrubbers) own their keyboard input.
class PlaybackShortcutFocusNode extends FocusNode {
  PlaybackShortcutFocusNode() : super(skipTraversal: true);
}

class KeyboardShortcutsHandler extends StatefulWidget {
  final Widget child;

  const KeyboardShortcutsHandler({
    super.key,
    required this.child,
  });

  @override
  State<KeyboardShortcutsHandler> createState() =>
      _KeyboardShortcutsHandlerState();
}

class _KeyboardShortcutsHandlerState extends State<KeyboardShortcutsHandler> {
  Timer? _volumeAdjustTimer;
  LogicalKeyboardKey? _volumeAdjustKey;
  final _desktop = <StreamSubscription<dynamic>>[];
  static const Duration _volumeRepeatInterval = Duration(milliseconds: 80);

  @override
  void initState() {
    super.initState();
    // Handled playback keys must not also trigger Flutter's default actions
    // (e.g. directional focus traversal on the next/previous track keys).
    FocusManager.instance.addEarlyKeyEventHandler(_onGlobalKeyEvent);
    if (io.Platform.isWindows) {
      _desktop.addAll([
        DesktopControls.commands
            .listen((command) => unawaited(_desktopCommand(command))),
        DesktopSurfaces.commands
            .listen((command) => unawaited(_desktopCommand(command))),
      ]);
      DesktopControls.available.addListener(_attachTransport);
      _attachTransport();
    }
  }

  void _attachTransport() {
    if (!DesktopControls.available.value || !mounted) return;
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    void sendTransport() => unawaited(DesktopControls.transport(
        player.playbackState.value.playing,
        player.mediaItem.valueOrNull != null));
    _desktop.addAll([
      player.playbackState
          .map((state) => state.playing)
          .distinct()
          .listen((_) => sendTransport()),
      player.mediaItem
          .map((item) => item != null)
          .distinct()
          .listen((_) => sendTransport()),
    ]);
  }

  Future<void> _desktopCommand(String command) async {
    if (!mounted) return;
    final cubit = context.read<BloomeePlayerCubit>();
    final player = cubit.bloomeePlayer;
    try {
      switch (command) {
        case 'playPause':
          await (cubit.playing ? player.pause() : player.play());
        case 'next':
          await player.skipToNext();
        case 'previous':
          await player.skipToPrevious();
        case 'stop':
          await player.stop();
        case 'volumeUp':
          _changeVolume(0.05);
        case 'volumeDown':
          _changeVolume(-0.05);
        case 'mute':
          await _toggleMute();
        case 'like':
          await _toggleLike(player);
        case 'lyrics' || 'mini' || 'stage':
          await DesktopSurfaces.toggle(command);
        case 'show':
          await DesktopWindow.show();
      }
    } catch (error) {
      debugPrint('Desktop command failed: $error');
    }
  }

  KeyEventResult _onGlobalKeyEvent(KeyEvent event) {
    if (!mounted ||
        (!io.Platform.isWindows &&
            !io.Platform.isLinux &&
            !io.Platform.isMacOS &&
            !io.Platform.isAndroid)) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    if (event is KeyUpEvent) _stopVolumeAdjustForKey(key);
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_handleMediaKey(key)) return KeyEventResult.handled;

    final focus = FocusManager.instance.primaryFocus;
    final onStage = focus is PlaybackShortcutFocusNode;
    if (_focusOwnsShortcuts(focus, key) ||
        (!onStage && !context.read<PlayerOverlayCubit>().state)) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isShiftPressed ||
        keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final handled = keyboard.isAltPressed
        ? _handleAltShortcut(key)
        : _handleSimpleShortcut(key, onStage: onStage);
    return handled ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  bool _focusOwnsShortcuts(FocusNode? focus, LogicalKeyboardKey key) {
    final focused = focus?.context;
    if (focus == null || focused == null) return false;
    if (focus.ancestors.any((node) => node is PlaybackShortcutFocusNode)) {
      return true;
    }
    final route = ModalRoute.of(focused);
    return route is PopupRoute ||
        route?.isCurrent == false ||
        focused.widget is EditableText ||
        focused.findAncestorWidgetOfExactType<EditableText>() != null ||
        focused.findAncestorWidgetOfExactType<Slider>() != null ||
        (key == LogicalKeyboardKey.space &&
            Actions.maybeFind<Intent>(focused,
                    intent: const ActivateIntent()) !=
                null);
  }

  bool _handleMediaKey(LogicalKeyboardKey key) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;

    if (key == LogicalKeyboardKey.mediaPlayPause) {
      _togglePlayPause(player);
      return true;
    } else if (key == LogicalKeyboardKey.mediaTrackNext) {
      player.skipToNext();
      return true;
    } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      player.skipToPrevious();
      return true;
    } else if (key == LogicalKeyboardKey.mediaStop) {
      player.stop();
      return true;
    }

    return false;
  }

  bool _handleAltShortcut(LogicalKeyboardKey key) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;

    if (key == LogicalKeyboardKey.arrowRight) {
      player.seekNSecForward(const Duration(seconds: 5));
      return true;
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      player.seekNSecBackward(const Duration(seconds: 5));
      return true;
    }

    return false;
  }

  bool _handleSimpleShortcut(LogicalKeyboardKey key, {required bool onStage}) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;

    if (key == LogicalKeyboardKey.space) {
      _togglePlayPause(player);
      return true;
    }

    if (key == LogicalKeyboardKey.arrowRight) {
      player.skipToNext();
      return true;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      player.skipToPrevious();
      return true;
    }

    if (player.engine.supportsAppVolume) {
      if (key == LogicalKeyboardKey.arrowUp) {
        _startVolumeAdjust(key, 0.05);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _startVolumeAdjust(key, -0.05);
        return true;
      }
      if (key == LogicalKeyboardKey.keyM) {
        unawaited(_toggleMute());
        return true;
      }
    }

    if (key == LogicalKeyboardKey.keyR) {
      final newMode = _cycleLoopMode(player);
      context.read<ShortcutIndicatorCubit>().showLoopMode(newMode);
      return true;
    }

    if (key == LogicalKeyboardKey.keyS) {
      final newShuffleState = !player.shuffleMode.value;
      player.shuffle(newShuffleState);
      context.read<ShortcutIndicatorCubit>().showShuffle(newShuffleState);
      return true;
    }

    if (key == LogicalKeyboardKey.keyL) {
      _toggleLike(player);
      return true;
    }

    // Route-level shortcuts and dismissal stay with the active surface, not
    // with the player that may have opened it.
    if (onStage) return false;

    if (key == LogicalKeyboardKey.keyT) {
      final playerOverlayCubit = context.read<PlayerOverlayCubit>();
      if (playerOverlayCubit.state) {
        GlobalRoutes.globalRouterKey.currentState?.push(
          DirectBackRoute(builder: (_) => const TimerView()),
        );
        return true;
      }
    }

    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.backspace) {
      // Routes above the player own Escape (including lyrics focus mode).
      if (GlobalRoutes.globalRouterKey.currentState?.canPop() ?? false) {
        return false;
      }
      final playerOverlayCubit = context.read<PlayerOverlayCubit>();
      if ((playerOverlayCubit.cancelPlayerPreview?.call() ?? false) ||
          (playerOverlayCubit.cancelPlayerContentPreview?.call() ?? false)) {
        return true;
      }
      if (playerOverlayCubit.state) {
        if (playerOverlayCubit.collapseUpNextPanel()) {
          return true;
        }
        playerOverlayCubit.hidePlayer();
        return true;
      }
    }

    return false;
  }

  void _startVolumeAdjust(LogicalKeyboardKey key, double delta) {
    if (_volumeAdjustKey == key && _volumeAdjustTimer != null) return;

    _stopVolumeAdjustForKey(_volumeAdjustKey);

    final newVolume = _changeVolume(delta);
    if (mounted) context.read<ShortcutIndicatorCubit>().showVolume(newVolume);

    final owner = FocusManager.instance.primaryFocus;
    _volumeAdjustKey = key;
    _volumeAdjustTimer = Timer.periodic(_volumeRepeatInterval, (_) {
      if (owner?.hasPrimaryFocus != true ||
          (owner is! PlaybackShortcutFocusNode &&
              !context.read<PlayerOverlayCubit>().state)) {
        _stopVolumeAdjustForKey(key);
        return;
      }
      final nv = _changeVolume(delta);
      if (mounted) context.read<ShortcutIndicatorCubit>().showVolume(nv);
    });
  }

  void _stopVolumeAdjustForKey(LogicalKeyboardKey? key) {
    if (_volumeAdjustKey == key) {
      _volumeAdjustTimer?.cancel();
      _volumeAdjustTimer = null;
      _volumeAdjustKey = null;
    }
  }

  void _togglePlayPause(BloomeeMusicPlayer player) {
    if (context.read<BloomeePlayerCubit>().playing) {
      player.pause();
    } else {
      player.play();
    }
  }

  double _changeVolume(double delta) {
    final cubit = context.read<BloomeePlayerCubit>();
    final currentVolume = cubit.volume;
    final newVolume = (currentVolume + delta).clamp(0.0, 1.0);
    unawaited(cubit.setVolume(newVolume));
    return newVolume;
  }

  Future<void> _toggleMute() async {
    final cubit = context.read<BloomeePlayerCubit>();
    try {
      await cubit.toggleMute();
      if (mounted)
        context
            .read<ShortcutIndicatorCubit>()
            .showMute(cubit.volume == 0, cubit.volume);
    } catch (error) {
      debugPrint('Could not change mute state: $error');
    }
  }

  LoopMode _cycleLoopMode(BloomeeMusicPlayer player) {
    final nextMode = player.loopMode.value.next;
    player.setLoopMode(nextMode);
    return nextMode;
  }

  Future<void> _toggleLike(BloomeeMusicPlayer player) async {
    final currentMedia = player.currentMedia;
    if (isTrackNull(currentMedia)) return;

    try {
      final newLikeState = await context
          .read<LibraryItemsCubit>()
          .toggleTrackLiked(currentMedia);
      if (!mounted) return;
      context.read<ShortcutIndicatorCubit>().showLike(newLikeState);
      final l = AppLocalizations.of(context) ?? DesktopWindow.labels();
      SnackbarService.showMessage(newLikeState
          ? l.playerLiked(currentMedia.title)
          : l.playerUnliked(currentMedia.title));
    } catch (error) {
      debugPrint('Could not update like: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onGlobalKeyEvent);
    _volumeAdjustTimer?.cancel();
    if (io.Platform.isWindows)
      DesktopControls.available.removeListener(_attachTransport);
    for (final subscription in _desktop) unawaited(subscription.cancel());
    super.dispose();
  }
}
