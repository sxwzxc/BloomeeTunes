import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'package:Bloomee/src/rust/api/visualizer.dart' as native;
import 'package:media_kit/media_kit.dart';
import 'package:rxdart/rxdart.dart';

import 'ios_playback.dart';

const _bands = VisualizerFrame.bands;
const _samples = VisualizerFrame.samples;
const _bytes = VisualizerFrame.byteCount;

typedef DeckSignal = ({Uint8List bytes, double gain});

/// All visible surfaces share a single demand-driven feed. Neither a hidden
/// player overlay nor a paused song should keep a periodic FFT alive.
class VisualizerFeed {
  VisualizerFeed(this._playback, this._read);
  final Stream<SignalState> Function() _playback;
  final Future<VisualizerFrame> Function() _read;
  // The sheet can subscribe before the covered route disconnects. Pause and
  // idle have no periodic frames to deliver to a newly mounted canvas.
  late final _output = BehaviorSubject<VisualizerFrame?>(
    onListen: _start,
    onCancel: _stop,
  );
  late final Stream<VisualizerFrame> frames = _output.stream.whereNotNull();
  bool get hasListener => _output.hasListener;
  StreamSubscription<SignalState>? _subscription;
  Timer? _timer;
  int _epoch = 0;
  bool _reading = false;
  SignalState _state = SignalState.idle;

  void _start() {
    _subscription = _playback().listen((state) {
      _timer?.cancel();
      _epoch++;
      _state = state;
      if (state == SignalState.live) {
        _poll();
      } else {
        _output.add(VisualizerFrame(state));
      }
    });
  }

  Future<void> _poll() async {
    if (_reading) return;
    _reading = true;
    final epoch = _epoch;
    VisualizerFrame frame;
    try {
      PerformanceProbe.count(PerfEvent.spectrumRead);
      frame = await _read();
    } catch (_) {
      frame = const VisualizerFrame(SignalState.unavailable);
    } finally {
      _reading = false;
    }
    if (!_output.hasListener ||
        _state != SignalState.live ||
        _output.isClosed) {
      return;
    }
    if (epoch != _epoch) {
      _poll();
      return;
    }
    _output.add(frame);
    _timer = Timer(
        Duration(
            milliseconds: frame.state == SignalState.unavailable ? 500 : 25),
        _poll);
  }

  Future<void> _stop() async {
    _epoch++;
    _state = SignalState.idle;
    _timer?.cancel();
    if (!_output.isClosed) _output.add(null);
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
  }

  Future<void> close() async {
    await _stop();
    await _output.close();
  }
}

class DeckSpectrum {
  DeckSpectrum.mpv(NativePlayer player)
      : _player = player,
        _windows = null;

  DeckSpectrum.file(Uri source)
      : _player = null,
        _windows = source.isScheme('file')
            ? SpectrumWindows((startMs) => native.visualizerWindow(
                path: source.toFilePath(), startMs: startMs))
            : null;

  DeckSpectrum.ios(IosPlayback session)
      : _player = null,
        _windows = SpectrumWindows(session.spectrum);

  static const property = 'bloomee-spectrum';
  final NativePlayer? _player;
  final SpectrumWindows? _windows;
  final _clock = Stopwatch();
  int? _lastPosition;
  bool unavailable = false;

  Future<DeckSignal?> read(Duration position, double rate, double gain) async {
    Uint8List? bytes;
    if (_player case final player?) {
      bytes = decodeSpectrumProperty(await player.getProperty(property));
    } else if (_windows case final windows?) {
      // AVPlayer publishes every 80 ms. Interpolate between reports without
      // letting a stalled player continue to advance indefinitely.
      if (_lastPosition != position.inMilliseconds) {
        _lastPosition = position.inMilliseconds;
        _clock
          ..reset()
          ..start();
      }
      final ms = _lastPosition! +
          (_clock.elapsedMilliseconds.clamp(0, 120) * rate).round();
      unavailable = windows.unavailableAt(ms);
      if (_clock.elapsedMilliseconds < 450) bytes = windows.at(ms);
    } else {
      unavailable = true;
    }
    if (bytes == null) return null;
    return (bytes: bytes, gain: gain);
  }
}

// The native wire format carries dBFS power from -84 to 0 and signed PCM
// biased by 128. Zero energy is exact, not a noise floor for the idle grid.
final _power = Float64List.fromList(List.generate(
    256, (i) => i == 0 ? 0.0 : math.pow(10.0, (i / 255 - 1) * 8.4).toDouble()));

VisualizerFrame mixDeckSignals(Iterable<DeckSignal> decks) {
  final levels = Float32List(_bands);
  final wave = Float32List(_samples);
  for (final deck in decks) {
    if (deck.bytes.length != _bytes || deck.gain <= 0) continue;
    for (int i = 0; i < _bands; i++) {
      levels[i] += _power[deck.bytes[i]] * deck.gain * deck.gain;
    }
    for (int i = 0; i < _samples; i++) {
      wave[i] += (deck.bytes[_bands + i] - 128) * deck.gain / 127;
    }
  }
  var active = false;
  for (int i = 0; i < _bands; i++) {
    if (levels[i] == 0) continue;
    final db = 10 * math.log(levels[i]) / math.ln10;
    // Compensate for the natural high-frequency roll-off in music without
    // auto-normalizing quiet passages to the same height as a chorus.
    levels[i] = ((db + 68 + 8 * i / _bands) / 63).clamp(0.0, 1.0);
    active |= levels[i] > 0;
  }
  if (!active) return const VisualizerFrame(SignalState.quiet);
  return VisualizerFrame.live(levels, wave);
}

Uint8List? decodeSpectrumProperty(String value) {
  if (value.length != 3 + _bytes * 2 || !value.startsWith('v1:')) return null;
  int digit(int code) => switch (code) {
        >= 48 && <= 57 => code - 48,
        >= 97 && <= 102 => code - 87,
        _ => -1,
      };
  final bytes = Uint8List(_bytes);
  for (int i = 0, at = 3; i < _bytes; i++, at += 2) {
    final high = digit(value.codeUnitAt(at));
    final low = digit(value.codeUnitAt(at + 1));
    if (high < 0 || low < 0) return null;
    bytes[i] = high * 16 + low;
  }
  return bytes;
}

/// The stock desktop runtime and iPhone Music do not expose mpv output PCM.
/// Keep two short windows per open source, never a timeline for the whole song.
class SpectrumWindows {
  SpectrumWindows(this._read);
  final Future<Uint8List?> Function(int startMs) _read;
  static const _step = 25;
  static const _frames = 80;
  final _windows = <int, Uint8List>{};
  bool _loading = false;
  int? _failedStart;

  bool unavailableAt(int position) {
    final start = _start(math.max(0, position));
    return _failedStart == start;
  }

  int _start(int position) => position ~/ (_step * _frames) * (_step * _frames);

  Uint8List? at(int positionMs) {
    final position = math.max(0, positionMs);
    final start = _start(position);
    final bytes = _windows[start];
    if (bytes == null) {
      _request(start);
      return null;
    }
    final offset = (position - start) ~/ _step * _bytes;
    if (offset + _bytes > bytes.length) return null;
    if (position - start >= 1400 && bytes.length == _frames * _bytes) {
      _request(start + _step * _frames);
    }
    return Uint8List.sublistView(bytes, offset, offset + _bytes);
  }

  Future<void> _request(int start) async {
    if (_loading || _windows.containsKey(start) || _failedStart == start) {
      return;
    }
    _loading = true;
    try {
      final bytes = await _read(start);
      // A session can cancel a seek-era read without rejecting the file.
      if (bytes == null) return;
      if (bytes.isEmpty ||
          bytes.length % _bytes != 0 ||
          bytes.length > _frames * _bytes) {
        _failedStart = start;
        return;
      }
      if (_windows.length >= 2) _windows.remove(_windows.keys.first);
      _windows[start] = bytes;
    } catch (_) {
      // Analysis failure must not fail the audio session.
      _failedStart = start;
    } finally {
      _loading = false;
    }
  }
}
