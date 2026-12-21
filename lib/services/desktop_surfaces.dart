import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/services/backup/serial_executor.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef DesktopSurfaceOptions = ({bool locked, bool clickThrough, String display, bool fullscreen});

abstract final class DesktopSurfaces {
  static const _channel = MethodChannel('ls.bloomee/desktop_surfaces');
  static const _key = 'windowsDesktopSurfaces';
  static const kinds = ['lyrics', 'mini', 'stage'];
  static final visible = ValueNotifier<Set<String>>(const {});
  static final displays = ValueNotifier<List<String>>(const []);
  static final available = ValueNotifier(false);
  static final options = ValueNotifier<DesktopSurfaceOptions>(
      (locked: false, clickThrough: false, display: '', fullscreen: false));
  static final _commands = StreamController<String>.broadcast();
  static final _writes = SerialExecutor();
  static Stream<String> get commands => _commands.stream;
  static SettingsDAO? _settings;

  static Future<void> attach(SettingsDAO settings) async {
    if (!Platform.isWindows || _settings != null) return;
    _settings = settings;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'visible' && call.arguments is List) {
        _setVisible(call.arguments as List);
      } else if (call.method == 'command' && call.arguments is String) {
        _commands.add(call.arguments as String);
      } else if (call.method == 'displays') {
        unawaited(_refreshDisplays());
      }
    });
    try {
      final windows = await _channel.invokeListMethod<String>('visible');
      _setVisible(windows ?? const []);
      available.value = true;
      await _refreshDisplays();
      final raw = await settings.getSettingStr(_key);
      final stored = raw == null ? null : jsonDecode(raw);
      if (stored is Map) {
        final restored = (locked: stored['locked'] == true,
            clickThrough: stored['clickThrough'] == true,
            display: stored['display'] is String ? stored['display'] as String : '',
            fullscreen: stored['fullscreen'] == true);
        await _sendOptions(restored);
        options.value = restored;
      }
    } on MissingPluginException {
      // A runner without the auxiliary-window channel can still play audio.
    } catch (error) {
      debugPrint('Could not load desktop surfaces: $error');
    }
  }

  static void _setVisible(List windows) {
    final updated = windows.whereType<String>().where(kinds.contains).toSet();
    if (!setEquals(visible.value, updated)) visible.value = Set.unmodifiable(updated);
  }

  static Future<void> _refreshDisplays() async {
    try {
      displays.value = await _channel.invokeListMethod<String>('monitors') ?? const [];
    } catch (error) {
      debugPrint('Could not list displays: $error');
    }
  }

  static Future<void> toggle(String kind) async {
    if (!available.value || !kinds.contains(kind)) return;
    await _channel.invokeMethod<void>('toggle', [kind, DesktopWindow.labels().desktopAction(kind)]);
  }

  static Future<void> _sendOptions(DesktopSurfaceOptions value) =>
      _channel.invokeMethod<void>('options', [value.locked, value.clickThrough,
        value.display, value.fullscreen]);

  static Future<void> configure({bool? locked, bool? clickThrough, String? display, bool? fullscreen}) =>
      _writes.run(() async {
        if (!available.value) return;
        final old = options.value;
        final updated = (locked: locked ?? old.locked, clickThrough: clickThrough ?? old.clickThrough,
            display: display ?? old.display, fullscreen: fullscreen ?? old.fullscreen);
        await _sendOptions(updated);
        options.value = updated;
        await _settings?.putSettingStr(_key, jsonEncode({
          'locked': updated.locked, 'clickThrough': updated.clickThrough,
          'display': updated.display, 'fullscreen': updated.fullscreen,
        }));
      });

  static Future<void> content(List<Object> fields) => _channel.invokeMethod<void>('content', fields);
  static Future<void> spectrum(List<double> levels, int color) =>
      _channel.invokeMethod<void>('spectrum', [color, ...levels]);
}
