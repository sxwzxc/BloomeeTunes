import 'dart:math' as math;

import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:flutter/foundation.dart';

/// Per-surface ballistics. The signal arrives at 40 Hz; falling edges and
/// afterimages follow elapsed display time, independent of refresh rate.
class VisualizerMotion extends ChangeNotifier {
  final bars = Float32List(VisualizerFrame.bands);
  final peaks = Float32List(VisualizerFrame.bands);
  final _target = Float32List(VisualizerFrame.bands);
  final _age = Float64List(VisualizerFrame.bands);
  final wave = Float32List(VisualizerFrame.samples);
  final history = <List<double>>[];
  double energy = 0;
  double bass = 0;
  double phase = 0;
  double _historyTime = 0;
  double _sinceInput = 0;
  VisualizerFrame? _current;
  bool get _live => _current != null;
  bool moving = false;

  // Re-bin the same transient immediately during a drag, without extending its
  // lifetime or letting peaks from the previous band layout carry across.
  void reconfigure(VisualizerProfile profile, {required bool reduced}) {
    final current = _current;
    final age = _sinceInput;
    clear();
    if (current != null) {
      accept(current, profile, reduced: reduced);
      _sinceInput = age;
    }
  }

  void clear() {
    final repaint = moving;
    for (final list in [bars, peaks, _target, _age, wave]) {
      list.fillRange(0, list.length, 0);
    }
    history.clear();
    _historyTime = _sinceInput = phase = energy = bass = 0;
    _current = null;
    moving = false;
    if (repaint) notifyListeners();
  }

  void accept(VisualizerFrame frame, VisualizerProfile profile,
      {bool reduced = false}) {
    final p = profile.params;
    _sinceInput = 0;
    _current = frame.state == SignalState.live ? frame : null;
    _target.fillRange(0, _target.length, 0);
    if (_live) {
      final gain = p.sensitivity / 100;
      for (var i = 0; i < frame.levels.length; i++) {
        final band = i * p.bands ~/ frame.levels.length;
        _target[band] =
            math.max(_target[band], (frame.levels[i] * gain).clamp(0, 1));
      }
      for (var i = 0; i < wave.length; i++) {
        wave[i] = (frame.wave[i] * gain * 1.45).clamp(-1.0, 1.0);
      }
      moving = true;
    }
    if (reduced) {
      if (!_live) clear();
      for (var i = 0; i < p.bands; i++) {
        peaks[i] = bars[i] = _target[i];
      }
      history.clear();
      _measure(p.bands);
      notifyListeners();
    } else if (moving) {
      // Do not lose a short transient if multiple reads land in one vsync.
      advance(0, profile);
    }
  }

  void advance(double seconds, VisualizerProfile profile) {
    final p = profile.params;
    _sinceInput += seconds;
    if (_live && _sinceInput > 0.18) {
      _current = null;
      _target.fillRange(0, _target.length, 0);
    }
    final fall = p.fall / 100;
    final hold = p.holdMs / 1000;
    moving = _live;
    for (var i = 0; i < p.bands; i++) {
      final level = _target[i];
      bars[i] = math.max(level, bars[i] - 2.05 * fall * seconds);
      if (level > 0 && level >= peaks[i]) {
        peaks[i] = level;
        _age[i] = 0;
      } else {
        final before = math.max(0.0, _age[i] - hold);
        _age[i] += seconds;
        final after = math.max(0.0, _age[i] - hold);
        final drop = 2.7 * fall * fall * (after * after - before * before);
        peaks[i] = math.max(bars[i], peaks[i] - drop);
      }
      moving |=
          bars[i] > 0 || (profile.style == VisualStyle.retro && peaks[i] > 0);
    }
    if (!_live) {
      final factor = math.max(0.0, 1 - 12 * seconds * fall);
      for (var i = 0; i < wave.length; i++) {
        wave[i] *= factor;
      }
    }
    _measure(p.bands);
    final elapsed = seconds * p.speed / 100;
    phase += elapsed * (0.36 + bass * 1.25 + energy * 0.7);
    final scope = profile.style == VisualStyle.scope;
    if (moving && (scope || profile.style == VisualStyle.ridges)) {
      _historyTime += elapsed;
      final step = scope ? 0.03 : 0.085;
      if (_historyTime >= step) {
        _historyTime %= step;
        history.insert(0, Float32List.fromList(scope ? wave : bars));
        if (history.length > p.trails) history.length = p.trails;
      }
    }
    if (!moving) clear();
    notifyListeners();
  }

  void _measure(int count) {
    double total = 0, low = 0;
    for (int i = 0; i < count; i++) {
      total += bars[i];
      if (i < count ~/ 5) low = math.max(low, bars[i]);
    }
    energy = total / count;
    bass = low;
  }
}
