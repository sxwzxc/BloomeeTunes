import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/core/models/audio_output_profile.dart';
import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:media_kit/media_kit.dart';

/// Keeps both decks on the same output. The standby cannot open an
/// exclusive endpoint, even if it would be silent or paused.
final class AudioOutput {
  AudioOutput(this._first, this._second, {
    required Player Function() active,
    SettingsRepository? settings,
    bool Function()? canChangeMode,
  })  : _active = active,
        _settings = settings,
        _canChangeMode = canChangeMode;

  static const _deviceKey = 'windowsAudioDevice';
  static const _exclusiveKey = 'windowsAudioExclusive';
  static const _profilesKey = 'windowsAudioProfiles';
  static const _profileOptions = ['audio-samplerate', 'audio-format', 'audio-buffer', 'replaygain'];
  final Player _first;
  final Player _second;
  final Player Function() _active;
  final SettingsRepository? _settings;
  final bool Function()? _canChangeMode;
  final _serial = SerialExecutor();
  StreamSubscription<List<AudioDevice>>? _devicesSub;
  bool _disposed = false;
  bool _changing = false;
  bool _exclusive = false;
  bool exclusiveSupported = false;
  String _device = 'auto';
  final _profiles = <String, AudioOutputProfile>{};
  final _defaults = <String, String>{};

  Future<void> Function()? onBeforeChange;
  Future<void> Function()? onAfterChange;

  bool get available => Platform.isWindows &&
      _first.platform is NativePlayer && _second.platform is NativePlayer;
  bool get allowsOverlap => !_exclusive && !_changing;
  bool get bypassProcessing => profile.bypass;
  bool get exclusive => _exclusive;
  String get device => _device;
  List<AudioDevice> get devices => _first.state.audioDevices;
  Stream<List<AudioDevice>> get deviceChanges => _first.stream.audioDevices;
  AudioOutputProfile get profile => _profiles[_device] ?? const AudioOutputProfile();
  bool supports(String option) => _defaults.containsKey(option);

  Future<void> initialize() async {
    if (!available || _disposed) return;
    try {
      final native = _first.platform as NativePlayer;
      exclusiveSupported = (await native.getProperty('options/audio-exclusive')).isNotEmpty;
      for (final name in _profileOptions) {
        final value = await native.getProperty('options/$name');
        if (value.isNotEmpty) _defaults[name] = value;
      }
      try {
        final raw = await _settings?.getSettingStr(_profilesKey);
        final saved = raw == null ? null : jsonDecode(raw);
        if (saved is Map) {
          for (final item in saved.entries) {
            if (item.key is String && item.value is Map) {
              _profiles[item.key as String] = AudioOutputProfile.fromJson(item.value as Map);
            }
          }
        }
      } on FormatException { /* Ignore obsolete output profiles. */ }
      final saved = await _settings?.getSettingStr(_deviceKey) ?? 'auto';
      final exclusive = exclusiveSupported && (await _settings?.getSettingBool(_exclusiveKey) ?? false);
      final device = devices.any((item) => item.name == saved) ? saved : 'auto';
      await _apply(device, exclusive, _profiles[device] ?? const AudioOutputProfile());
      _device = device;
      _exclusive = exclusive;
    } catch (error, stack) {
      log('Could not restore Windows audio output', name: 'AudioOutput',
          error: error, stackTrace: stack);
      try {
        await _apply('auto', false, const AudioOutputProfile());
        _profiles.remove('auto');
      } catch (rollback) {
        log('Could not reset Windows audio output', name: 'AudioOutput',
            error: rollback);
      }
    }
    _devicesSub = deviceChanges.listen((devices) async {
      final selected = _device;
      if (devices.isEmpty || selected == 'auto' ||
          devices.any((item) => item.name == selected)) return;
      try {
        await _change(device: 'auto', disconnected: selected);
      } catch (error) {
        log('Could not fall back to the default audio device',
            name: 'AudioOutput', error: error);
      }
    });
  }

  Future<void> selectDevice(String name) => _change(device: name);
  Future<void> setExclusive(bool value) => _change(exclusive: value);
  Future<void> setProfile(AudioOutputProfile value) => _change(profile: value);

  Future<String> linkDescription() async {
    final native = _active().platform;
    if (!available || _disposed || native is! NativePlayer) return '';
    final values = await Future.wait([for (final property in [
      'current-ao', 'audio-out-params/samplerate', 'audio-out-params/format',
      'audio-out-params/channels',
    ]) native.getProperty(property)]);
    if (values[1].isNotEmpty) values[1] = '${values[1]} Hz';
    return values.where((part) => part.isNotEmpty).join(' / ');
  }

  Future<void> _change({String? device, bool? exclusive, String? disconnected,
      AudioOutputProfile? profile}) =>
      _serial.run(() async {
        if (_disposed || !available) return;
        if (disconnected != null && _device != disconnected) return;
        final nextDevice = device ?? _device;
        final nextExclusive = exclusive ?? _exclusive;
        if (nextExclusive && !exclusiveSupported) {
          throw StateError('Exclusive output is unavailable');
        }
        if (nextDevice == _device && nextExclusive == _exclusive && profile == null) return;
        if (nextDevice != 'auto' &&
            !devices.any((item) => item.name == nextDevice)) {
          throw StateError('Audio device is no longer available');
        }
        if ((exclusive != null || profile != null) && _canChangeMode?.call() == false) {
          throw StateError('Stop playback before changing the audio format');
        }
        final oldDevice = _device;
        final oldExclusive = _exclusive;
        final oldProfile = this.profile;
        final nextProfile = profile ?? _profiles[nextDevice] ?? const AudioOutputProfile();
        var entered = false;
        _changing = true;
        try {
          await onBeforeChange?.call();
          entered = true;
          try {
            await _apply(nextDevice, nextExclusive, nextProfile);
            _device = nextDevice;
            _exclusive = nextExclusive;
            if (profile != null) _profiles[nextDevice] = profile;
          } catch (_) {
            await _apply(oldDevice, oldExclusive, oldProfile);
            rethrow;
          }
          if (disconnected == null) {
            if (device != null) await _settings?.putSettingStr(_deviceKey, device);
            if (exclusive != null) {
              await _settings?.putSettingBool(_exclusiveKey, exclusive);
            }
            if (profile != null) await _settings?.putSettingStr(_profilesKey,
                jsonEncode(_profiles.map((key, value) => MapEntry(key, value.toJson()))));
          }
        } finally {
          _changing = false;
          if (entered) await onAfterChange?.call();
        }
      });

  Future<void> _apply(String device, bool exclusive, AudioOutputProfile profile) async {
    for (final deck in [_first, _second]) {
      final native = deck.platform as NativePlayer;
      Future<void> set(String name, String value) async {
        if (await native.getProperty(name) == value) return;
        await native.setProperty(name, value);
        final actual = await native.getProperty(name);
        final requestedNumber = num.tryParse(value);
        if (actual != value && (requestedNumber == null || num.tryParse(actual) != requestedNumber)) {
          throw StateError('The audio runtime rejected $name');
        }
      }

      if (exclusiveSupported) await set('options/audio-exclusive', exclusive ? 'yes' : 'no');
      final requested = {
        'audio-samplerate': profile.rate == 0 ? null : '${profile.rate}',
        'audio-format': profile.format.isEmpty ? null : profile.format,
        'audio-buffer': profile.bufferMs == 0 ? null : '${profile.bufferMs / 1000}',
        'replaygain': profile.bypass ? 'no' : profile.replayGain.isEmpty ? null : profile.replayGain,
      };
      for (final key in _profileOptions) {
        final value = requested[key] ?? _defaults[key];
        if (value != null && supports(key)) await set('options/$key', value);
      }
      await set('audio-device', device);
    }
  }

  Future<void> beforeOpen(Player deck) async {
    if (!available) return;
    await _serial.run(() async {
      if (_disposed || ((_exclusive || bypassProcessing) && !identical(deck, _active()))) {
        throw StateError('Audio deck is unavailable');
      }
    });
  }

  Future<void> dispose() async {
    _disposed = true;
    await _devicesSub?.cancel();
    await _serial.run(() async {});
  }
}
