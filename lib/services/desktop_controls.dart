import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/core/utils/app_distribution.dart';
import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum DesktopStartup { off, window, tray }

abstract final class DesktopControls {
  static const _channel = MethodChannel('ls.bloomee/desktop_controls');
  static const _hotkeySetting = 'windowsGlobalHotkeys';
  static const _boundsSetting = 'windowsNormalBounds';
  static const actions = ['playPause', 'next', 'previous', 'stop', 'volumeUp',
    'volumeDown', 'mute', 'like', 'lyrics', 'mini', 'stage', 'show'];
  static final _commands = StreamController<String>.broadcast();
  static final _serial = SerialExecutor();
  static Stream<String> get commands => _commands.stream;
  static final keys = ValueNotifier<Map<String, int>>(const {});
  static final startup = ValueNotifier(DesktopStartup.off);
  static final available = ValueNotifier(false);
  static final hotkeyConflict = ValueNotifier(false);
  static SettingsDAO? _settings;
  static Timer? _saveBounds;
  static bool get canSetStartup => available.value && !AppDistribution.isPackaged;

  static Future<void> attach(SettingsDAO settings) async {
    if (!Platform.isWindows || _settings != null) return;
    _settings = settings;
    _channel.setMethodCallHandler((call) async {
      final command = call.arguments;
      if (call.method == 'command' && command is String && actions.contains(command)) {
        _commands.add(command);
      }
    });
    try {
      final status = await _channel.invokeMethod<int>('startupStatus') ?? 0;
      if (status >= 0 && status < DesktopStartup.values.length) {
        startup.value = DesktopStartup.values[status];
      }
      available.value = true;
    } on MissingPluginException {
      return;
    } on PlatformException catch (error) {
      debugPrint('Windows controls unavailable: $error');
      return;
    }
    try {
      final raw = await settings.getSettingStr(_boundsSetting);
      if (raw != null) {
        final bounds = jsonDecode(raw);
        if (bounds is List) await _channel.invokeMethod<void>('restoreBounds', bounds);
      }
    } catch (error) {
      debugPrint('Could not restore window bounds: $error');
    }
    try {
      final raw = await settings.getSettingStr(_hotkeySetting);
      final saved = raw == null ? null : jsonDecode(raw);
      if (saved is Map) {
        final restored = <String, int>{};
        for (final command in actions) {
          if (saved[command] case final int key when _validKey(key)) restored[command] = key;
        }
        keys.value = Map.unmodifiable(restored);
        await _register(restored);
      }
    } on PlatformException {
      hotkeyConflict.value = true;
    } on FormatException catch (error) {
      debugPrint('Invalid stored hotkeys: $error');
    }
  }

  static bool _validKey(int key) => key == 0 ||
      (key >= 65 && key <= 90) || (key >= 48 && key <= 57);

  static Future<void> _register(Map<String, int> map) =>
      _channel.invokeMethod<void>('hotkeys', [for (final name in actions) map[name] ?? 0]);

  static Future<void> bind(String action, int key) => _serial.run(() async {
        if (!available.value || !actions.contains(action) || !_validKey(key)) return;
        final updated = {...keys.value};
        if (key == 0) {
          updated.remove(action);
        } else {
          updated[action] = key;
        }
        await _register(updated);
        keys.value = Map.unmodifiable(updated);
        hotkeyConflict.value = false;
        await _settings?.putSettingStr(_hotkeySetting, jsonEncode(updated));
      });

  static Future<void> setStartup(DesktopStartup mode) => _serial.run(() async {
        if (!canSetStartup) return;
        final changed = await _channel.invokeMethod<bool>('startup', mode.index);
        if (changed != true) throw StateError('Cannot change Windows startup registration');
        startup.value = mode;
      });

  static Future<void> transport(bool playing, bool hasTrack) async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('transport', [playing, hasTrack]);
    } on MissingPluginException {
      // Local development can use an older runner.
    } on PlatformException catch (error) {
      debugPrint('Could not update taskbar controls: $error');
    }
  }

  static void windowMoved() {
    if (!available.value) return;
    _saveBounds?.cancel();
    _saveBounds = Timer(const Duration(milliseconds: 350), () => unawaited(flushBounds()));
  }

  static Future<void> flushBounds() async {
    if (!available.value) return;
    _saveBounds?.cancel();
    _saveBounds = null;
    try {
      final bounds = await _channel.invokeListMethod<int>('bounds');
      if (bounds?.length == 4) await _settings?.putSettingStr(_boundsSetting, jsonEncode(bounds));
    } catch (error) {
      debugPrint('Could not save window bounds: $error');
    }
  }
}
