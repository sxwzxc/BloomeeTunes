part of 'visualizer_stage.dart';

/// Fullscreen belongs to the window, not the route. Queue the initial probe,
/// toggles and restoration together, including when the stage is reopened
/// before a previous native transition has finished. Null means windowed only.
class _StageWindow extends ValueNotifier<bool?> with WindowListener {
  _StageWindow({bool? android})
      : _android = android ?? Platform.isAndroid,
        super(null) {
    if (_desktop) {
      windowManager.addListener(this);
      _enqueue(() async {
        final initial = await windowManager.isFullScreen();
        _initial = initial;
        _observe(initial);
      });
    } else if (_android || Platform.isIOS) {
      _initial = false;
      _observe(false);
      if (_android) _lifecycle = AppLifecycleListener(onResume: _resume);
    }
  }

  final bool _android;
  AppLifecycleListener? _lifecycle;
  bool get _desktop => !_android && DesktopWindow.isSupported;
  static Future<void>? _operations;
  bool? _initial;
  bool? _actual;
  bool? _target;
  Completer<void>? _settled;
  bool _released = false;

  bool get enteredHere => _initial == false && (_target ?? value) == true;

  void _enqueue(Future<void> Function() action) {
    final task = (_operations ?? Future<void>.value()).then((_) async {
      try {
        await action();
      } catch (error) {
        // An unavailable plugin or rejected request must not block navigation.
        debugPrint('Visualizer fullscreen unavailable: $error');
        if (!_released) value = null;
      }
    });
    _operations = task;
    unawaited(task.whenComplete(() {
      if (identical(_operations, task)) _operations = null;
    }));
  }

  void toggle() {
    _enqueue(() async {
      final current = value;
      if (_released || current == null) return;
      await _set(!current);
    });
  }

  void exitFullscreen() {
    // Repeated Escape while native entry is pending must not enqueue toggles.
    _enqueue(() async {
      if (!_released && value == true) await _set(false);
    });
  }

  void _resume() {
    // Android can recreate the Activity and its insets controller while the
    // Flutter engine and this route survive. Recheck ownership after queued
    // transitions: an exit or pop may already have superseded this resume.
    if (!enteredHere) return;
    _enqueue(() async {
      if (!_released && value == true) await _set(true);
    });
  }

  @override
  void onWindowEnterFullScreen() => _observe(true);

  @override
  void onWindowLeaveFullScreen() => _observe(false);

  void _observe(bool fullscreen) {
    _actual = fullscreen;
    if (!_released) value = fullscreen;
    if (_target == fullscreen && _settled?.isCompleted == false) {
      _settled!.complete();
    }
  }

  Future<void> _set(bool fullscreen) async {
    _target = fullscreen;
    if (!_released) notifyListeners();
    try {
      if (_desktop) {
        final settled = _settled = Completer<void>();
        await WindowFrame.setFullScreen(fullscreen);
        // Cocoa may update the mask before the transition finishes; GTK may
        // return while the old size is still in effect. Win32 is synchronous
        // and does not always send a fullscreen notification.
        _actual = fullscreen;
        if (Platform.isMacOS ||
            (Platform.isLinux &&
                await windowManager.isFullScreen() != fullscreen)) {
          await settled.future
              .timeout(const Duration(milliseconds: 1200), onTimeout: () {});
        }
        _observe(await windowManager.isFullScreen());
      } else {
        if (_android) {
          await setAndroidStageFullscreen(fullscreen);
        } else {
          await SystemChrome.setEnabledSystemUIMode(fullscreen
              ? SystemUiMode.immersiveSticky
              : SystemUiMode.edgeToEdge);
        }
        _observe(fullscreen);
      }
    } finally {
      _target = null;
      _settled = null;
      if (!_released) notifyListeners();
    }
  }

  void release() {
    if (_released) return;
    _released = true;
    _lifecycle?.dispose();
    _enqueue(() async {
      try {
        final initial = _initial;
        if (initial != null && _actual != initial) await _set(initial);
      } finally {
        if (_desktop) windowManager.removeListener(this);
      }
    });
  }

  @override
  void dispose() {
    release();
    super.dispose();
  }
}
