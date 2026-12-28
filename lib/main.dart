import 'package:Bloomee/services/backup/incoming_backup_service.dart';
import 'package:Bloomee/screens/widgets/startup_failure_app.dart';
import 'dart:async';
import 'dart:io' as io;
import 'package:Bloomee/blocs/downloader/cubit/downloader_cubit.dart';
import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/history/cubit/history_cubit.dart';
import 'package:Bloomee/blocs/player_overlay/player_overlay_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/repository/library/library_repository.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/lyrics_dao.dart';
import 'package:Bloomee/services/db/dao/library_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/local_lyrics_service.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/blocs/timer/timer_bloc.dart';
import 'package:Bloomee/screens/widgets/shortcut_indicator_overlay.dart';
import 'package:Bloomee/screens/widgets/snackbar.dart';
import 'package:Bloomee/services/bootstrap.dart';
import 'package:Bloomee/services/audio_service_initializer.dart';
import 'package:Bloomee/services/keyboard_shortcuts_service.dart';
import 'package:Bloomee/services/player/player_error_handler.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/services/shortcut_indicator_service.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/constants/app_brand.dart';
import 'package:Bloomee/screens/widgets/backup_import_flow.dart';
import 'package:Bloomee/screens/widgets/desktop_files.dart';
import 'package:Bloomee/screens/widgets/desktop_surface_host.dart';
import 'package:Bloomee/screens/widgets/player_view_activity.dart';
import 'package:Bloomee/blocs/backup/backup_cubit.dart';
import 'package:Bloomee/utils/ticker.dart';
import 'package:Bloomee/utils/performance_probe.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/language_options.dart';
import 'package:Bloomee/blocs/add_to_playlist/cubit/add_to_playlist_cubit.dart';
import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/routes/app_router.dart';
import 'package:Bloomee/blocs/current_playlist/cubit/current_playlist_cubit.dart';
import 'package:media_kit/media_kit.dart';
import 'package:responsive_framework/responsive_framework.dart';
import 'blocs/media_player/bloomee_player_cubit.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/screens/widgets/window_frame.dart';

Future<void> setHighRefreshRate() async {
  if (io.Platform.isAndroid) {
    try {
      await FlutterDisplayMode.setHighRefreshRate();
    } catch (error) {
      debugPrint('High refresh rate unavailable: $error');
    }
  }
}

late BloomeePlayerCubit bloomeePlayerCubit;
Future<void> setupPlayerCubit() async {
  await setupAudioSession();
  final player = await PlayerInitializer().getBloomeeMusicPlayer();
  bloomeePlayerCubit = BloomeePlayerCubit(player,
      engines: player.engines, unmutedVolume: () => player.engine.unmutedVolume);
}

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  PerformanceProbe.register();
  GestureBinding.instance.resamplingEnabled = true;
  await DesktopWindow.initialize();
  try {
    MediaKit.ensureInitialized();
    await bootstrapApp();
    unawaited(setHighRefreshRate());
    await setupPlayerCubit();
    DesktopWindow.beforeQuit = () => bloomeePlayerCubit.bloomeePlayer
        .flushSession(forceQueue: !io.Platform.isWindows);
    unawaited(DesktopWindow.attach(startInTray: arguments.contains('--start-in-tray')));
    runApp(WindowFrame(child: MyApp(initialFiles: arguments)));
  } catch (error, stack) {
    debugPrint('Application startup failed: $error\n$stack');
    runApp(WindowFrame(child: StartupFailureApp(details: '$error')));
  }
}

class MyApp extends StatefulWidget {
  final List<String> initialFiles;
  const MyApp({super.key, this.initialFiles = const []});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  // Initialize the player
  // This widget is the root of your application.
  IncomingBackupService? _incomingFiles;
  final _importReady = Completer<void>();
  final _disposed = Completer<void>();
  StreamSubscription<PlaybackNotice>? _playbackNotices;

  // ------------------

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    bloomeePlayerCubit.setProgressWindowVisible(PlayerViewActivity.windowVisible);
    _playbackNotices = bloomeePlayerCubit.bloomeePlayer.notices.listen((notice) async {
      await Future.any([_importReady.future, _disposed.future]);
      if (!mounted) return;
      final l10n = DesktopWindow.labels();
      SnackbarService.showMessage(switch (notice.kind) {
        PlaybackNoticeKind.retry => l10n.playbackRetry(notice.attempt, notice.limit),
        PlaybackNoticeKind.skip => l10n.playbackSkipped(notice.title),
        PlaybackNoticeKind.stopped => l10n.playbackStopped,
        PlaybackNoticeKind.focusDenied => l10n.playbackFocusDenied,
        PlaybackNoticeKind.emptyQueue => l10n.emptyNoTracks,
        PlaybackNoticeKind.sessionWrite => l10n.playbackSessionWriteFailed,
      });
    });

    //--------------------------------------------------------------------

    if (io.Platform.isAndroid) {
      initPlatformState();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    bloomeePlayerCubit.setProgressWindowVisible(PlayerViewActivity.windowVisible);
    if (state == AppLifecycleState.resumed) {
      unawaited(_ensurePlayerHealthyOnResume());
    }
  }

  Future<void> _ensurePlayerHealthyOnResume() async {
    try {
      final player = await PlayerInitializer().getBloomeeMusicPlayer();
      if (!player.isPlayerHealthy) {
        await player.revive();
      }
      player.syncPublicState();
    } catch (error, stackTrace) {
      debugPrint('Player health check on resume failed: $error\n$stackTrace');
    }
  }

  // Platform messages are asynchronous, so we initialize in an async method.
  Future<void> _openIncomingFile(String path) async {
    await Future.any([_importReady.future, _disposed.future]);
    if (!mounted)
      throw StateError(
          'Application closed before the document could be opened.');
    final context = GlobalRoutes.globalRouterKey.currentContext;
    if (context == null || !context.mounted)
      throw StateError('Import screen is unavailable.');
    await BackupImportFlow.show(context, path);
  }

  Future<void> initPlatformState() async {
    _incomingFiles = IncomingBackupService(
      onFile: _openIncomingFile,
      onError: (message) => unawaited(_showIncomingError(message)),
    );
    await _incomingFiles!.start();
  }

  Future<void> _showIncomingError(String message) async {
    await Future.any([_importReady.future, _disposed.future]);
    if (mounted) SnackbarService.showMessage(message);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _incomingFiles?.dispose();
    _playbackNotices?.cancel();
    if (!_disposed.isCompleted) _disposed.complete();
    bloomeePlayerCubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trackDao = TrackDAO(DBProvider.db);
    final playlistDao = PlaylistDAO(DBProvider.db, trackDao);
    final downloadDao = DownloadDAO(DBProvider.db, trackDao, playlistDao);
    final historyDao = HistoryDAO(DBProvider.db, trackDao);

    return MultiBlocProvider(
      providers: [
        BlocProvider.value(value: bloomeePlayerCubit),
        BlocProvider(
            create: (context) =>
                MiniPlayerCubit(playerCubit: bloomeePlayerCubit),
            lazy: true),
        BlocProvider(
          create: (_) => VisualizerCubit(
            SettingsRepository(SettingsDAO(DBProvider.db)),
          ),
        ),
        BlocProvider(
          create: (context) => SettingsCubit(
            SettingsRepository(SettingsDAO(DBProvider.db)),
            backupRepository: ServiceLocator.backupRepository,
            applyHaptics: bloomeePlayerCubit.bloomeePlayer.setMusicHapticsConfig,
            applyEqualizer: bloomeePlayerCubit.bloomeePlayer.applyEqualizerSettings,
          ),
          lazy: false,
        ),
        BlocProvider(create: (context) {
          final settings = context.read<SettingsCubit>();
          final visualizer = context.read<VisualizerCubit>();
          final player = bloomeePlayerCubit.bloomeePlayer;
          return BackupCubit(ServiceLocator.backupRepository, ServiceLocator.backupFiles,
              flushPreferences: () => Future.wait<void>([
                    settings.flush(), visualizer.flush(), player.flushSession(),
                  ]).then((_) {}),
              refreshPreferences: () async {
                await Future.wait<void>([settings.reload(), visualizer.reload(),
                  player.reloadPreferences(),
                  if (ServiceLocator.stemService case final stems?) stems.reloadPreferences(),
                ]);
              });
        }),
        BlocProvider(
            create: (context) => TimerBloc(
                ticker: const Ticker(), bloomeePlayer: bloomeePlayerCubit)),
        BlocProvider(
          create: (context) => CurrentPlaylistCubit(playlistDao: playlistDao),
          lazy: false,
        ),
        BlocProvider(
          create: (context) => HistoryCubit(historyDao: historyDao),
        ),
        BlocProvider(
          create: (context) => LibraryItemsCubit(
            playlistDao: playlistDao,
            libraryDao: LibraryDAO(DBProvider.db),
            repository: LibraryRepository(DBProvider.db),
          ),
          // Preload so the first Library tab open renders instantly.
          lazy: false,
        ),
        BlocProvider(
          create: (context) => AddToPlaylistCubit(),
          lazy: false,
        ),
        BlocProvider(
          create: (context) => LyricsCubit(
            bloomeePlayerCubit,
            lyricsDao: LyricsDAO(DBProvider.db),
            loadLocalLyrics: LocalLyricsService(downloadDao).load,
          ),
        ),
        BlocProvider(
          create: (context) => DownloaderCubit(downloadDao: downloadDao),
        ),
        BlocProvider(
          create: (context) => PlayerOverlayCubit(),
          lazy: false,
        ),
        BlocProvider(
          create: (context) => ShortcutIndicatorCubit(),
          lazy: false,
        ),
        BlocProvider(
          create: (context) => LocalMusicCubit()..load(atStartup: true),
          lazy: false,
        ),
      ],
      child: BlocBuilder<BloomeePlayerCubit, BloomeePlayerState>(
        builder: (context, state) {
          if (state is BloomeePlayerInitial) {
            return const Center(
              child: SizedBox(
                width: 50,
                height: 50,
                child: CircularProgressIndicator(
                  color: Default_Theme.accentColor2,
                ),
              ),
            );
          } else {
            return BlocBuilder<SettingsCubit, SettingsState>(
              // Only locale and appearance are read here; rebuilding on
              // every settings write (e.g. picking a search plugin) stutters.
              buildWhen: (prev, curr) => prev.languageCode != curr.languageCode ||
                  prev.themeMode != curr.themeMode,
              builder: (context, settingsState) {
                final locale =
                    localeForLanguageCode(settingsState.languageCode);
                DesktopWindow.locale = locale;

                return MaterialApp.router(
                  title: AppBrand.name,
                    localizationsDelegates:
                        AppLocalizations.localizationsDelegates,
                    supportedLocales: AppLocalizations.supportedLocales,
                    locale: locale,
                    builder: (context, child) {
                      final brightness = Theme.of(context).brightness;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) DesktopWindow.applyAppearance(brightness);
                        if (mounted &&
                            !_importReady.isCompleted &&
                            GlobalRoutes.globalRouterKey.currentContext !=
                                null) {
                          _importReady.complete();
                        }
                      });
                      return ResponsiveBreakpoints.builder(
                        breakpoints: [
                          const Breakpoint(start: 0, end: 450, name: MOBILE),
                          const Breakpoint(start: 451, end: 800, name: TABLET),
                          const Breakpoint(
                              start: 801, end: 1920, name: DESKTOP),
                          const Breakpoint(
                              start: 1921, end: double.infinity, name: '4K'),
                        ],
                        child: KeyboardShortcutsHandler(
                          child: DesktopFilesHost(
                            initialFiles: widget.initialFiles,
                            child: DesktopSurfaceHost(child: ShortcutIndicatorOverlay(child: child!)),
                          ),
                        ),
                      );
                    },
                    scaffoldMessengerKey: SnackbarService.messengerKey,
                    routerConfig: GlobalRoutes.globalRouter,
                    theme: AppTheme().lightThemeData,
                    darkTheme: AppTheme().defaultThemeData,
                    themeMode: settingsState.themeMode,
                    themeAnimationDuration: Duration.zero,
                    scrollBehavior: CustomScrollBehavior(),
                    debugShowCheckedModeBanner: false,
                );
              },
            );
          }
        },
      ),
    );
  }
}

class CustomScrollBehavior extends MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      };
}
