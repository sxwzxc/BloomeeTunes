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
  double treble = 0;
  double beat = 0;
  double _lowEnvelope = 0;
  double _inputBass = 0;
  double _refractory = 0;
  double phase = 0;
  double get light => (energy * 1.65 + bass * .35 + beat * .22).clamp(0.0, 1.0);
  int intensity = 100;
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
    final clock = phase;
    final onset = (beat, _refractory, _lowEnvelope);
    clear();
    if (current != null) {
      accept(current, profile, reduced: reduced);
      _sinceInput = age;
      if (!reduced) {
        phase = clock;
        beat = onset.$1;
        _refractory = onset.$2;
        _lowEnvelope = onset.$3;
      }
    }
  }

  void clear() {
    final repaint = moving;
    for (final list in [bars, peaks, _target, _age, wave]) {
      list.fillRange(0, list.length, 0);
    }
    history.clear();
    _historyTime = _sinceInput = phase = energy = bass = treble = 0;
    beat = _refractory = _lowEnvelope = _inputBass = 0;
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
      final gain = p.sensitivity * intensity / 10000;
      if (profile.style.isCosmic && !reduced) {
        // Measure attacks before the display's peak hold and gain clipping.
        double low = 0;
        for (var i = 0; i < VisualizerFrame.bands ~/ 5; i++) {
          low = math.max(low, frame.levels[i]);
        }
        _inputBass = low;
        final rise = low - _lowEnvelope;
        if (_refractory <= 0 && low > .24 && rise > .085) {
          beat = ((rise - .055) * 4 * gain).clamp(0.0, 1.0);
          _refractory = .18;
        }
        _lowEnvelope = math.max(_lowEnvelope, low);
      }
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
    if (profile.style.isCosmic) {
      beat = math.max(0.0, beat - 2.4 * seconds * fall);
      _refractory -= seconds;
      _lowEnvelope += ((_live ? _inputBass : 0) - _lowEnvelope) *
          (1 - math.exp(-seconds * 12));
      moving |= beat > 0;
      final drive = switch (profile.style) {
        VisualStyle.tunnel ||
        VisualStyle.warp =>
          .9 * bass + 1.2 * energy + 3 * beat,
        VisualStyle.blackHole => 2.6 * treble + .4 * energy,
        VisualStyle.plasma => 2 * energy + .5 * beat,
        _ => energy + .7 * treble,
      };
      phase += elapsed * (.35 * light + drive);
    } else {
      phase += elapsed * (0.36 * light + bass * 1.25 + energy * 0.7);
    }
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
    if (!moving) {
      final stoppedAt = phase;
      clear();
      if (profile.style.isCosmic) phase = stoppedAt;
    }
    notifyListeners();
  }

  void _measure(int count) {
    double total = 0, low = 0, upper = 0;
    for (int i = 0; i < count; i++) {
      total += bars[i];
      if (i < count ~/ 5) {
        low = math.max(low, bars[i]);
      } else {
        upper += bars[i];
      }
    }
    treble = upper / (count - count ~/ 5);
    energy = total / count;
    bass = low;
  }
}
