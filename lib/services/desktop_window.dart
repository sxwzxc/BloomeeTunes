import 'dart:async';
import 'dart:io';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/desktop_tray.dart';
import 'package:Bloomee/services/desktop_controls.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

/// What the window's close button (and Alt+F4 / Cmd+W) does.
enum DesktopCloseAction {
  /// Hide the window; playback continues and the tray icon reopens it.
  tray,

  /// Minimise to the taskbar / Dock; playback continues.
  minimize,

  /// Quit the app.
  quit;

  /// Linux defaults to minimising: GNOME shows tray icons only with an
  /// extension, and a hidden window there could look like a lost app.
  static DesktopCloseAction get platformDefault =>
      Platform.isLinux ? minimize : tray;

  static DesktopCloseAction parse(String? value) =>
      values.where((v) => v.name == value).firstOrNull ?? platformDefault;
}

/// The native window behind the custom title bar.
///
/// The system title bar is hidden but the native frame stays, so snapping,
/// taskbar minimise/restore, window animations, rounded corners and the
/// system menu keep working. The caption itself is drawn by `WindowFrame`.
abstract final class DesktopWindow {
  static bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  static const minimumSize = Size(380, 560);

  static bool _frameReady = false;

  /// True once the system title bar is hidden and the app draws its own.
  static bool get isCustomFrame => _frameReady;

  static final closeAction =
      ValueNotifier<DesktopCloseAction>(DesktopCloseAction.platformDefault);
  static final alwaysOnTop = ValueNotifier(false);
  static final minimizeToTray = ValueNotifier(false);
  static final appearance = ValueNotifier(Brightness.dark);
  static const _alwaysOnTopKey = 'windowsAlwaysOnTop';
  static const _minimizeToTrayKey = 'windowsMinimizeToTray';

  /// The app's chosen language. Window and tray labels live outside the
  /// app's Localizations, so the app reports it here.
  static Locale? locale;

  static SettingsDAO? _dao;
  static final _listener = _CloseListener();
  static bool _quitting = false;
  static Future<void> Function()? beforeQuit;

  /// Hides the system title bar. Runs before the first frame: the Windows
  /// and Linux runners show the window on that frame, and macOS hides its
  /// title bar natively (MainFlutterWindow.swift).
  static Future<void> initialize() async {
    if (!isSupported || _frameReady) return;
    try {
      await windowManager.ensureInitialized();
      if (!Platform.isMacOS) {
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: false,
        );
      }
      await windowManager.setMinimumSize(minimumSize);
      if (Platform.isWindows) {
        // Startup uses the bootstrap palette until the app theme resolves.
        await windowManager.setBrightness(Brightness.dark);
      }
      _frameReady = true;
    } catch (e) {
      // Fall back to the system title bar rather than a window without one.
      debugPrint('Custom window frame unavailable: $e');
      try {
        await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      } catch (_) {}
    }
  }

  static void applyAppearance(Brightness brightness) {
    if (!_frameReady || appearance.value == brightness) return;
    appearance.value = brightness;
    if (Platform.isWindows) {
      unawaited(windowManager.setBrightness(brightness).catchError((Object e) {
        debugPrint('Could not update native window appearance: $e');
      }));
    }
  }

  /// Takes over the close button and starts the tray. Runs once the
  /// database and player are ready; until then closing simply quits.
  static Future<void> attach({bool startInTray = false}) async {
    if (!_frameReady || _dao != null) return;
    _dao = SettingsDAO(DBProvider.db);
    try {
      closeAction.value = DesktopCloseAction.parse(
          await _dao!.getSettingStr(SettingKeys.desktopCloseAction));
    } catch (_) {}
    await DesktopTray.start();
    if (Platform.isWindows) {
      try {
        await DesktopControls.attach(_dao!);
        minimizeToTray.value =
            await _dao!.getSettingBool(_minimizeToTrayKey) ?? false;
        final top = await _dao!.getSettingBool(_alwaysOnTopKey) ?? false;
        await windowManager.setAlwaysOnTop(top);
        alwaysOnTop.value = top;
      } catch (error) {
        debugPrint('Could not restore desktop preferences: $error');
      }
    }
    windowManager.addListener(_listener);
    await windowManager.setPreventClose(true);
    if (startInTray && DesktopTray.isAvailable) await hide();
  }

  static Future<void> setAlwaysOnTop(bool value) async {
    await windowManager.setAlwaysOnTop(value);
    alwaysOnTop.value = value;
    await _dao?.putSettingBool(_alwaysOnTopKey, value);
  }

  static Future<void> setMinimizeToTray(bool value) async {
    if (value && !DesktopTray.isAvailable) return;
    minimizeToTray.value = value;
    await _dao?.putSettingBool(_minimizeToTrayKey, value);
  }

  static Future<void> setCloseAction(DesktopCloseAction action) async {
    if (closeAction.value == action) return;
    closeAction.value = action;
    try {
      await _dao?.putSettingStr(SettingKeys.desktopCloseAction, action.name);
    } catch (e) {
      debugPrint('Saving close action failed: $e');
    }
  }

  /// The action actually taken: hiding needs a tray icon to come back from.
  static DesktopCloseAction get effectiveCloseAction =>
      closeAction.value == DesktopCloseAction.tray && !DesktopTray.isAvailable
          ? DesktopCloseAction.minimize
          : closeAction.value;

  static Future<void> _onCloseRequested() async {
    if (_quitting) return;
    switch (effectiveCloseAction) {
      case DesktopCloseAction.tray:
        await hide();
      case DesktopCloseAction.minimize:
        await windowManager.minimize();
      case DesktopCloseAction.quit:
        await quit();
    }
  }

  /// Hides the window. Nothing is drawn while hidden, and decoded images
  /// are released so the app idles on as little memory as possible.
  static Future<void> hide() async {
    await windowManager.hide();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    await DesktopTray.refresh();
  }

  static Future<void> show() async {
    if (_quitting && Platform.isWindows) return;
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
    await DesktopTray.refresh();
  }

  static Future<bool> isShown() async =>
      await windowManager.isVisible() && !await windowManager.isMinimized();

  static Future<void> toggle() async => await isShown() ? hide() : show();

  static const _windowsQuitCleanupBudget = Duration(milliseconds: 350);

  static Future<void> _finishWindowsQuitCleanup() async {
    try {
      await Future.wait<void>([
        DesktopControls.flushBounds(),
        if (beforeQuit case final save?) Future<void>.sync(save),
        DesktopTray.stop(),
      ]).timeout(_windowsQuitCleanupBudget);
    } catch (error) {
      debugPrint('Windows shutdown cleanup did not finish: $error');
    }
  }

  /// Quits after a Windows tray-menu selection.
  ///
  /// The tray package dispatches the selection while its native
  /// `TrackPopupMenu` call is still running on the Windows UI thread. Any
  /// platform-channel call made here can wait for that same thread and leave
  /// the desktop message loop stuck. Keep this path Dart/DB-only and terminate
  /// the process once the bounded checkpoint has had a chance to finish.
  static Future<void> _quitFromWindowsTrayMenu() async {
    if (_quitting) return;
    _quitting = true;
    windowManager.removeListener(_listener);
    try {
      await beforeQuit?.call().timeout(const Duration(milliseconds: 350));
    } catch (error) {
      debugPrint('Windows tray quit checkpoint did not finish: $error');
    } finally {
      exit(0);
    }
  }

  static Future<void> quit({bool fromTrayMenu = false}) async {
    if (fromTrayMenu && Platform.isWindows) {
      await _quitFromWindowsTrayMenu();
      return;
    }
    if (_quitting) return;
    _quitting = true;
    if (Platform.isWindows) {
      windowManager.removeListener(_listener);
      // Hide first so the user is no longer looking at a live player. Give
      // already-ready persistence a short chance to finish, but never let
      // storage or tray cleanup hold the Windows message loop for long.
      try {
        await windowManager.hide();
        await _finishWindowsQuitCleanup();
      } catch (error) {
        debugPrint('Windows shutdown could not hide the window: $error');
      } finally {
        await windowManager.destroy();
      }
      return;
    }
    try {
      await DesktopControls.flushBounds();
      await beforeQuit?.call();
    } catch (error) {
      debugPrint('Could not save playback before closing: $error');
    }
    await DesktopTray.stop();
    windowManager.removeListener(_listener);
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  /// Labels for the caption and tray, in the app's language.
  static AppLocalizations labels() {
    final resolved = locale ??
        basicLocaleListResolution(
            WidgetsBinding.instance.platformDispatcher.locales,
            AppLocalizations.supportedLocales);
    try {
      return lookupAppLocalizations(resolved);
    } catch (_) {
      return lookupAppLocalizations(const Locale('en'));
    }
  }
}

class _CloseListener with WindowListener {
  @override
  void onWindowClose() => unawaited(DesktopWindow._onCloseRequested());

  @override
  void onWindowMinimize() {
    if (DesktopWindow.minimizeToTray.value && DesktopTray.isAvailable) {
      unawaited(DesktopWindow.hide());
    }
  }

  @override
  void onWindowMoved() => DesktopControls.windowMoved();

  @override
  void onWindowResized() => DesktopControls.windowMoved();

  @override
  void onWindowEvent(String eventName) {
    // Keeps the tray's Show/Hide entry right when the system changes it.
    const visibility = {'show', 'hide', 'minimize', 'restore'};
    if (visibility.contains(eventName)) unawaited(DesktopTray.refresh());
  }
}
