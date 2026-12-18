import 'package:Bloomee/services/player/music_haptics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MusicHapticsConfig', () {
    test('defaults to Rust Enhanced with haptics initially off', () {
      const config = MusicHapticsConfig.defaults;
      expect(config.enabled, isFalse);
      expect(config.strengthPercent, 100);
      expect(config.sensitivityPercent, 85);
      expect(config.lengthPercent, 100);
      expect(config.timingMs, 0);
      expect(config.outputMode, MusicHapticsOutputMode.mihapticWaveform);
      expect(config.feelMode, MusicHapticsFeelMode.beat);
      expect(config.responseCurve, MusicHapticsResponseCurve.logarithmic);
      expect(config.analysisBackend, MusicHapticsAnalysisBackend.rustEnhanced);
      expect(config.analysisMode, MusicHapticsAnalysisMode.auto);
      expect(config.customLowHz, 80);
      expect(config.customHighHz, 1000);
      expect(MusicHapticsConfig.fromJson(null), config);
    });

    test('round-trips through JSON and preserves all fields', () {
      const original = MusicHapticsConfig(
        enabled: true,
        strengthPercent: 165,
        sensitivityPercent: 60,
        lengthPercent: 135,
        timingMs: -45,
        outputMode: MusicHapticsOutputMode.continuousEnvelope,
        feelMode: MusicHapticsFeelMode.melody,
        responseCurve: MusicHapticsResponseCurve.linear,
        analysisBackend: MusicHapticsAnalysisBackend.rust,
        analysisMode: MusicHapticsAnalysisMode.custom,
        customLowHz: 120,
        customHighHz: 2400,
      );

      final restored = MusicHapticsConfig.fromJson(original.toJson());
      expect(restored, original);
    });

    test('switches analysis independently of other haptic settings', () {
      const old = MusicHapticsConfig(enabled: true, strengthPercent: 140);
      final rust =
          old.copyWith(analysisBackend: MusicHapticsAnalysisBackend.rust);
      expect(rust, isNot(old));
      expect(rust.toMap()['analysisBackend'], 'RUST');
      expect(rust.copyWith(analysisBackend: old.analysisBackend), old);
    });

    test(
        'migrates standalone Rust Reaccent to Enhanced without resetting settings',
        () {
      final migrated = MusicHapticsConfig.fromJson(
        '{"analysisBackend":"RUST_REACCENT","enabled":true,'
        '"analysisMode":"BASS","strengthPercent":145,"timingMs":-40}',
      );
      expect(
        migrated,
        const MusicHapticsConfig(
          analysisBackend: MusicHapticsAnalysisBackend.rustEnhanced,
          enabled: true,
          analysisMode: MusicHapticsAnalysisMode.bass,
          strengthPercent: 145,
          timingMs: -40,
        ),
      );
      expect(migrated.toMap()['analysisBackend'], 'RUST_ENHANCED');
      expect(MusicHapticsConfig.fromJson(migrated.toJson()), migrated);
    });

    test('migrates the former iOS Crisp Hits backend to shared Rust', () {
      final config = MusicHapticsConfig.fromJson(
        '{"enabled":true,"analysisBackend":"RUST_CRISP"}',
      );
      expect(config.enabled, isTrue);
      expect(config.analysisBackend, MusicHapticsAnalysisBackend.rust);
      expect(config.toMap()['analysisBackend'], 'RUST');
    });

    test('saves Rust Enhanced separately from standard Rust', () {
      const enhanced = MusicHapticsConfig(
        analysisBackend: MusicHapticsAnalysisBackend.rustEnhanced,
      );
      expect(enhanced.toMap()['analysisBackend'], 'RUST_ENHANCED');
      expect(MusicHapticsConfig.fromJson(enhanced.toJson()), enhanced);
      expect(
          enhanced,
          isNot(enhanced.copyWith(
            analysisBackend: MusicHapticsAnalysisBackend.rust,
          )));
    });

    test('defaults a saved profile without an engine to Rust Enhanced', () {
      final config = MusicHapticsConfig.fromJson(
        '{"enabled":true,"strengthPercent":145}',
      );
      expect(config.analysisBackend, MusicHapticsAnalysisBackend.rustEnhanced);
      expect(config.enabled, isTrue);
      expect(config.strengthPercent, 145);
    });

    test('keeps Kotlin for an explicit choice or unknown backend', () {
      for (final json in [
        '{"enabled":true,"strengthPercent":145,"analysisBackend":"KOTLIN"}',
        '{"enabled":true,"strengthPercent":145,"analysisBackend":"unknown"}',
        '{"enabled":true,"strengthPercent":145,"analysisBackend":123}',
      ]) {
        final config = MusicHapticsConfig.fromJson(json);
        expect(config.analysisBackend, MusicHapticsAnalysisBackend.kotlin);
        expect(config.enabled, isTrue);
        expect(config.strengthPercent, 145);
      }
    });

    test('clamps out-of-range values and enforces minimum custom band width',
        () {
      final normalized = const MusicHapticsConfig(
        enabled: true,
        strengthPercent: 999,
        sensitivityPercent: -15,
        lengthPercent: 10,
        timingMs: 2500,
        customLowHz: 7990,
        customHighHz: 7995,
      ).normalized();

      expect(normalized.strengthPercent, MusicHapticsConfig.maxStrengthPercent);
      expect(normalized.sensitivityPercent,
          MusicHapticsConfig.minSensitivityPercent);
      expect(normalized.lengthPercent, MusicHapticsConfig.minLengthPercent);
      expect(normalized.timingMs, MusicHapticsConfig.maxTimingMs);
      expect(normalized.customLowHz, 7960);
      expect(normalized.customHighHz, 8000);
    });

    test('retains a full one-second delay across the saved setting and bridge',
        () {
      const config = MusicHapticsConfig(timingMs: 1000);
      final restored = MusicHapticsConfig.fromJson(config.toJson());

      expect(restored.timingMs, 1000);
      expect(restored.toMap()['timingMs'], 1000);
      expect(MusicHapticsConfig.fromMap({'timingMs': 2000}).timingMs, 1000);
      expect(config.copyWith(timingMs: -250).normalized().timingMs, -200);
    });

    test('validates custom frequency range rules', () {
      expect(MusicHapticsConfig.isValidCustomBand(40, 80), isTrue);
      expect(MusicHapticsConfig.isValidCustomBand(40, 8000), isTrue);
      expect(MusicHapticsConfig.isValidCustomBand(39, 1000), isFalse);
      expect(MusicHapticsConfig.isValidCustomBand(100, 139), isFalse);
      expect(MusicHapticsConfig.isValidCustomBand(100, 8001), isFalse);
    });

    test('identifies local audio URIs vs online streams', () {
      expect(
          MusicHapticsConfig.isLocalUri(Uri.file('/storage/emulated/0/a.mp3')),
          isTrue);
      expect(
          MusicHapticsConfig.isLocalUri(
              Uri.parse('content://media/external/audio/media/42')),
          isTrue);
      expect(
          MusicHapticsConfig.isLocalUri(
              Uri.parse('https://example.com/song.mp3')),
          isFalse);
      expect(MusicHapticsConfig.isLocalUri(null), isFalse);
    });

    test('falls back safely when persisted JSON is corrupt', () {
      final restored = MusicHapticsConfig.fromJson(
        '{not-valid-json',
        fallbackEnabled: true,
      );
      expect(restored, MusicHapticsConfig.defaults.copyWith(enabled: true));
    });
  });

  test('native status distinguishes Kotlin fallback from a Rust result', () {
    final rust = MusicHapticsStatus.fromMap(const {'state': 'ready'});
    final fallback = MusicHapticsStatus.fromMap(const {
      'state': 'ready',
      'rustFallback': true,
    });
    expect(rust.rustFallback, isFalse);
    expect(fallback.rustFallback, isTrue);
    expect(fallback, isNot(rust));
  });
}
