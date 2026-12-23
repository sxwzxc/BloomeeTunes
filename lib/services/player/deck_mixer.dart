import 'dart:async';
import 'dart:developer';

import 'package:media_kit/media_kit.dart';

/// Only this module writes deck volumes. The envelope is relative: a change
/// to master volume or audio focus can never be undone by the next tick.
final class DeckMixer {
  DeckMixer(this.first, this.second);

  final Player first;
  final Player second;
  final _clock = Stopwatch();
  Timer? _timer;
  Player? _incoming;
  Duration _duration = Duration.zero;
  void Function()? _onFinish;
  void Function()? _onEnd;
  double _master = 1;
  double _focus = 1;
  double _fraction = 0;
  double unmutedVolume = 1;

  double get volume => _master;
  double get level => _master * _focus;
  bool get ducked => _focus < 1;
  bool get fading => _incoming != null;

  Future<void> setVolume(double value) {
    if (!value.isFinite) return Future.value();
    _master = value.clamp(0.0, 1.0);
    if (_master > 0) unmutedVolume = _master;
    return _apply();
  }

  Future<void> duck(bool active) {
    _focus = active ? .35 : 1;
    return _apply();
  }

  Future<void> prepare(Player incoming) {
    cancel();
    _incoming = incoming;
    _fraction = 0;
    return _apply();
  }

  void start(Duration duration, void Function() onFinish,
      {required bool play, void Function()? onEnd}) {
    _duration = duration;
    _onFinish = onFinish;
    _onEnd = onEnd;
    if (play) resume();
  }

  void pause() {
    _clock.stop();
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    if (_onFinish == null || _timer != null) return;
    _clock.start();
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) => _tick());
    _tick();
  }

  void _tick() {
    _fraction = _duration <= Duration.zero
        ? 1.0
        : (_clock.elapsedMicroseconds / _duration.inMicroseconds).clamp(0.0, 1.0);
    unawaited(_apply().catchError((Object error) {
      log('Could not apply transition volume', name: 'DeckMixer', error: error);
    }));
    if (_fraction < 1) return;
    pause();
    final finish = _onFinish;
    _onFinish = null;
    notifyEnd();
    finish?.call();
  }

  void notifyEnd() {
    final end = _onEnd;
    _onEnd = null;
    end?.call();
  }

  void cancel() {
    pause();
    notifyEnd();
    _clock.reset();
    _onFinish = null;
    _incoming = null;
  }

  Future<void> restore(Player deck) => deck.setVolume(100 * level);
  Future<void> silence(Player deck) => deck.setVolume(0);

  Future<void> _apply() async {
    final incoming = _incoming;
    double gain(Player deck) => incoming == null
        ? 1
        : identical(incoming, deck) ? _fraction : 1 - _fraction;
    await Future.wait([
      first.setVolume(100 * level * gain(first)),
      second.setVolume(100 * level * gain(second)),
    ]);
  }
}
