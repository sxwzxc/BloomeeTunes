final class AudioOutputProfile {
  const AudioOutputProfile({this.rate = 0, this.format = '', this.bufferMs = 0,
    this.replayGain = '', this.bypass = false});

  static const rates = [0, 44100, 48000, 88200, 96000, 192000];
  static const formats = ['', 's16', 's32', 'float'];
  static const buffers = [0, 100, 200, 400, 800];
  static const gains = ['', 'track', 'album'];
  final int rate;
  final String format;
  final int bufferMs;
  final String replayGain;
  final bool bypass;

  AudioOutputProfile copyWith({int? rate, String? format, int? bufferMs,
      String? replayGain, bool? bypass}) => AudioOutputProfile(
        rate: rate ?? this.rate, format: format ?? this.format,
        bufferMs: bufferMs ?? this.bufferMs, replayGain: replayGain ?? this.replayGain,
        bypass: bypass ?? this.bypass);

  factory AudioOutputProfile.fromJson(Map raw) => AudioOutputProfile(
    rate: raw['rate'] is int && rates.contains(raw['rate']) ? raw['rate'] as int : 0,
    format: formats.contains(raw['format']) ? raw['format'] as String : '',
    bufferMs: raw['bufferMs'] is int && buffers.contains(raw['bufferMs']) ? raw['bufferMs'] as int : 0,
    replayGain: gains.contains(raw['replayGain']) ? raw['replayGain'] as String : '',
    bypass: raw['bypass'] == true,
  );

  Map<String, Object> toJson() => {'rate': rate, 'format': format,
    'bufferMs': bufferMs, 'replayGain': replayGain, 'bypass': bypass};
}
