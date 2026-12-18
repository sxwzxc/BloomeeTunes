import 'dart:convert';

import 'package:equatable/equatable.dart';

const maxViperProfileBytes = 16 * 1024;
const _maxSections = 32;

class ViperDdcProfile extends Equatable {
  const ViperDdcProfile._(this.name, this.coefficients);

  static const _scale = 100000000;
  final String name;
  final List<int> coefficients;

  static ViperDdcProfile parse(String name, String source) {
    if (source.length > maxViperProfileBytes) throw const FormatException();
    final text = source
        .replaceFirst('\uFEFF', '')
        .replaceAll(RegExp(r'#.*$', multiLine: true), '');
    final headers = RegExp(r'^\s*SR_(44100|48000)\s*:',
            multiLine: true, caseSensitive: false)
        .allMatches(text)
        .toList();
    if (headers.length != 2 || headers[0].group(1) == headers[1].group(1)) {
      throw const FormatException('Expected 44.1 and 48 kHz VDC banks.');
    }
    List<int> bank(int i) => text
            .substring(headers[i].end, i == 0 ? headers[1].start : text.length)
            .trim()
            .split(RegExp(r'\s*,\s*'))
            .map((token) {
          final value = double.tryParse(token);
          if (value == null || !value.isFinite || value.abs() > 20) {
            throw const FormatException('Invalid VDC coefficient.');
          }
          return (value * _scale).round();
        }).toList();
    final a = bank(0), b = bank(1);
    if (a.length != b.length) throw const FormatException('Unequal VDC banks.');
    return _validated(
        name, headers.first.group(1) == '44100' ? [...a, ...b] : [...b, ...a]);
  }

  static ViperDdcProfile _validated(String name, List<int> coefficients) {
    if (coefficients.isEmpty ||
        coefficients.length % 10 != 0 ||
        coefficients.length > _maxSections * 10 ||
        coefficients.any((x) => x.abs() > 20 * _scale)) {
      throw const FormatException('Invalid VDC bank size or coefficient.');
    }
    for (var i = 0; i < coefficients.length; i += 5) {
      final (a, b) = (coefficients[i + 3], coefficients[i + 4]);
      if (b.abs() >= _scale || _scale - a - b <= 0 || _scale + a - b <= 0) {
        throw const FormatException('Unstable VDC filter.');
      }
    }
    return ViperDdcProfile._(String.fromCharCodes(name.trim().runes.take(120)),
        List.unmodifiable(coefficients));
  }

  static ViperDdcProfile? fromJson(Object? json) {
    if (json case {'name': String name, 'coefficients': List values}) {
      if (values.length > _maxSections * 10 || values.any((x) => x is! int)) {
        return null;
      }
      try {
        return _validated(name, values.cast<int>());
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  String toNative() => [33, ...coefficients].join('/');
  Map<String, Object> toJson() => {'name': name, 'coefficients': coefficients};

  @override
  List<Object> get props => [name, coefficients];
}

enum ViperEqShape { peak, lowShelf, highShelf, lowPass, highPass }

enum ViperEqChannel { stereo, left, right }

class ViperEqBand extends Equatable {
  const ViperEqBand(
      {this.shape = ViperEqShape.peak,
      this.hz = 1000,
      this.gain = 0,
      this.q = 100,
      this.channel = ViperEqChannel.stereo});

  final ViperEqShape shape;
  final int hz;
  final int gain;
  final int q;
  final ViperEqChannel channel;

  bool get adjustableGain => shape.index < ViperEqShape.lowPass.index;

  ViperEqBand copyWith(
          {ViperEqShape? shape,
          int? hz,
          int? gain,
          int? q,
          ViperEqChannel? channel}) =>
      ViperEqBand(
          shape: shape ?? this.shape,
          hz: (hz ?? this.hz).clamp(10, 24000),
          gain: (gain ?? this.gain).clamp(-300, 300),
          q: (q ?? this.q).clamp(10, 3000),
          channel: channel ?? this.channel);

  List<int> get wire => [shape.index, hz, gain, q, channel.index];
  static ViperEqBand? _decode(Object? value) {
    if (value case [int shape, int hz, int gain, int q, int channel]
        when shape >= 0 &&
            shape < ViperEqShape.values.length &&
            channel >= 0 &&
            channel < ViperEqChannel.values.length &&
            hz >= 10 &&
            hz <= 24000 &&
            gain >= -300 &&
            gain <= 300 &&
            q >= 10 &&
            q <= 3000) {
      return ViperEqBand(
          shape: ViperEqShape.values[shape],
          hz: hz,
          gain: gain,
          q: q,
          channel: ViperEqChannel.values[channel]);
    }
    return null;
  }

  @override
  List<int> get props => wire;
}

class ViperParametricEq extends Equatable {
  const ViperParametricEq._(this.enabled, this.preamp, this.bands);

  static const defaults = ViperParametricEq._(false, 0, []);
  static const maxBands = _maxSections;
  final bool enabled;
  final int preamp;
  final List<ViperEqBand> bands;

  ViperParametricEq copyWith(
          {bool? enabled, int? preamp, List<ViperEqBand>? bands}) =>
      ViperParametricEq._(
          enabled ?? this.enabled,
          (preamp ?? this.preamp).clamp(-600, 240),
          List.unmodifiable((bands ?? this.bands).take(maxBands)));

  static ViperParametricEq fromJson(Object? json) {
    if (json
        case {
          'enabled': bool enabled,
          'preamp': int preamp,
          'bands': List bands
        }) {
      if (bands.length > maxBands) return defaults;
      final decoded = bands.map(ViperEqBand._decode).toList();
      if (decoded.any((b) => b == null)) return defaults;
      return defaults.copyWith(
          enabled: enabled, preamp: preamp, bands: decoded.cast());
    }
    return defaults;
  }

  static ViperParametricEq parse(String source) {
    if (source.length > maxViperProfileBytes) throw const FormatException();
    final text = source.replaceFirst('\uFEFF', '').trim();
    final bands = <ViperEqBand>[];
    var preamp = 0;
    var channel = ViperEqChannel.stereo;
    var found = false;

    int number(String value, int scale, int low, int high) {
      final v = double.tryParse(value);
      if (v == null || !v.isFinite || v * scale < low || v * scale > high) {
        throw const FormatException('Invalid EQ value.');
      }
      return (v * scale).round();
    }

    void add(int shape, String hz, String db, String q, int ear) {
      if (bands.length >= maxBands ||
          shape < 0 ||
          shape > 4 ||
          ear < 0 ||
          ear > 2) {
        throw const FormatException('Unsupported EQ filter.');
      }
      bands.add(ViperEqBand(
          shape: ViperEqShape.values[shape],
          hz: number(hz, 1, 10, 24000),
          gain: number(db, 10, -300, 300),
          q: number(q, 100, 10, 3000),
          channel: ViperEqChannel.values[ear]));
      found = true;
    }

    if (text.startsWith('PEQ:')) {
      for (final data in text.substring(4).split(';').map((s) => s.trim())) {
        if (data.isEmpty) continue;
        final fields = data.split(RegExp(r'\s+'));
        if (fields.length != 4 && fields.length != 5) {
          throw const FormatException();
        }
        add(int.parse(fields[3]), fields[0], fields[1], fields[2],
            fields.length == 5 ? int.parse(fields[4]) : 0);
      }
    } else {
      const shapes = {
        'PK': 0,
        'LS': 1,
        'LSC': 1,
        'HS': 2,
        'HSC': 2,
        'LP': 3,
        'LPQ': 3,
        'HP': 4,
        'HPQ': 4
      };
      final filter = RegExp(r'^FILTER\s*\d*:\s*ON\s+(\w+)\s+FC\s+(\S+)\s+HZ'
          r'(?:\s+GAIN\s+(\S+)\s+DB)?(?:\s+Q\s+(\S+))?$');
      final off = RegExp(r'^FILTER\s*\d*:\s*OFF\b');
      final pre = RegExp(r'^PREAMP:\s*(\S+)\s+DB$');
      for (final raw in const LineSplitter().convert(text)) {
        final line = raw.split('#').first.trim().toUpperCase();
        if (line.isEmpty || off.hasMatch(line)) continue;
        final amp = pre.firstMatch(line);
        if (amp != null) {
          preamp = number(amp[1]!, 10, -600, 240);
          found = true;
        } else if (line.startsWith('CHANNEL:')) {
          channel = switch (line.substring(8).trim()) {
            'L' || 'LEFT' => ViperEqChannel.left,
            'R' || 'RIGHT' => ViperEqChannel.right,
            'ALL' || 'L R' || 'R L' => ViperEqChannel.stereo,
            _ => throw const FormatException('Unsupported EQ channel.'),
          };
        } else {
          final row = filter.firstMatch(line);
          final kind = shapes[row?[1]];
          if (row == null || kind == null || (kind < 3 && row[3] == null)) {
            throw const FormatException('Unsupported EQ directive.');
          }
          add(kind, row[2]!, row[3] ?? '0', row[4] ?? '0.71', channel.index);
        }
      }
    }
    if (!found) throw const FormatException('No EQ filters.');
    return defaults.copyWith(enabled: true, preamp: preamp, bands: bands);
  }

  String? toNative() => !enabled || (bands.isEmpty && preamp == 0)
      ? null
      : [32, preamp, for (final b in bands) ...b.wire].join('/');

  Map<String, Object> toJson() => {
        'enabled': enabled,
        'preamp': preamp,
        'bands': [for (final band in bands) band.wire]
      };

  @override
  List<Object> get props => [enabled, preamp, bands];
}
