import 'dart:typed_data';

enum SignalState { idle, quiet, acquiring, live, unavailable }

/// One audible instant. Levels run from bass to treble, waveform is signed.
class VisualizerFrame {
  static const bands = 48;
  static const samples = 128;
  static const byteCount = bands + samples;

  final SignalState state;
  final List<double> levels;
  final List<double> wave;

  const VisualizerFrame(this.state)
      : levels = const [],
        wave = const [];

  const VisualizerFrame.live(Float32List this.levels, Float32List this.wave)
      : assert(levels.length == bands && wave.length == samples),
        state = SignalState.live;
}
