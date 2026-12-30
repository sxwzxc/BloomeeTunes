/// Dependency injection container.
///
/// Owns singleton instances of all plugin-system services.
/// No external DI framework (get_it) — simple static singletons.
///
/// Call [ServiceLocator.setup] from [bootstrapApp] (in [services/bootstrap.dart])
/// before [runApp] so that registered services are available at widget-tree build time.
library service_locator;

import 'dart:io';

import 'package:Bloomee/repository/backup/backup_repository.dart';
import 'package:Bloomee/services/backup/backup_files.dart';
import 'package:Bloomee/services/db/dao/backup_dao.dart';
import 'package:Bloomee/services/cache/plugin_cache_repository.dart';
import 'package:Bloomee/services/cache/plugin_cache_store.dart';
import 'package:Bloomee/services/cache/plugin_cache_writer.dart';
import 'package:Bloomee/services/db/dao/cache_dao.dart';
import 'package:Bloomee/services/db/dao/plugin_storage_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/plugin/plugin_event_bus.dart';
import 'package:Bloomee/services/plugin/plugin_service.dart';
import 'package:Bloomee/services/plugin/plugin_storage_service.dart';
import 'package:Bloomee/plugins/services/plugin_repository_service.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/dao/download_dao.dart';
import 'package:Bloomee/services/db/dao/playlist_dao.dart';
import 'package:Bloomee/services/db/dao/track_dao.dart';
import 'package:Bloomee/services/db/dao/history_dao.dart';
import 'package:Bloomee/services/db/dao/library_dao.dart';
import 'package:Bloomee/services/db/dao/lyrics_dao.dart';
import 'package:Bloomee/services/db/dao/playback_stats_dao.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:Bloomee/repository/library/library_repository.dart';
import 'package:Bloomee/services/stems/frb_stem_runner.dart';
import 'package:Bloomee/services/stems/local_stem_source.dart';
import 'package:Bloomee/services/stems/stem_model.dart';
import 'package:Bloomee/services/stems/stem_platform_policy.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:Bloomee/services/stems/stem_store.dart';

/// Service locator — static singleton registry.
///
/// Usage:
/// ```dart
/// final pluginService = ServiceLocator.pluginService;
/// final eventBus = ServiceLocator.pluginEventBus;
/// ```
class ServiceLocator {
  ServiceLocator._();

  static bool _initialized = false;
  static bool _pluginsWired = false;
  static late final BackupRepository backupRepository;
  static final BackupFiles backupFiles = BackupFiles();
  static StemService? stemService;

  // ── Plugin System Singletons ─────────────────────────────────────────────

  static late final PluginService pluginService;
  static late final PluginEventBus pluginEventBus;
  static late final PluginStorageService pluginStorageService;
  static late final PluginStorageDao pluginStorageDao;
  static late final CacheDAO cacheDAO;
  static late final PluginCacheRepository pluginCache;
  static late final PluginRepositoryService pluginRepositoryService;

  // Application data dependencies. They are created once after the database
  // opens and reused for the lifetime of the process.
  static late final SettingsDAO settingsDAO;
  static late final SettingsRepository settingsRepository;
  static late final TrackDAO trackDAO;
  static late final PlaylistDAO playlistDAO;
  static late final DownloadDAO downloadDAO;
  static late final HistoryDAO historyDAO;
  static late final LibraryDAO libraryDAO;
  static late final LyricsDAO lyricsDAO;
  static late final PlaybackStatsDAO playbackStatsDAO;
  static late final LibraryRepository libraryRepository;

  /// Wire up all application dependencies.
  ///
  /// Safe to call multiple times; subsequent calls are no-ops.
  static Future<void> setup() async {
    if (_initialized) return;
    _initialized = true;
    settingsDAO = SettingsDAO(DBProvider.db);
    settingsRepository = SettingsRepository(settingsDAO);
    trackDAO = TrackDAO(DBProvider.db);
    playlistDAO = PlaylistDAO(DBProvider.db, trackDAO);
    downloadDAO = DownloadDAO(DBProvider.db, trackDAO, playlistDAO);
    historyDAO = HistoryDAO(DBProvider.db, trackDAO);
    libraryDAO = LibraryDAO(DBProvider.db);
    lyricsDAO = LyricsDAO(DBProvider.db);
    playbackStatsDAO = PlaybackStatsDAO(DBProvider.db);
    libraryRepository = LibraryRepository(DBProvider.db);
    _wirePluginDependencies();
    backupRepository = BackupRepository(
        dao: BackupDAO(DBProvider.db),
        database: DBProvider.db,
        supportPath: DBProvider.appSuppDir,
        documentsPath: DBProvider.appDocDir);
    if (Platform.isAndroid || Platform.isIOS || Platform.isWindows) {
      final downloads = downloadDAO;
      final store = StemStore(DBProvider.appSuppDir);
      stemService = StemService(
          sources: Platform.isIOS
              ? LocalStemSource.ios()
              : Platform.isWindows
                  ? LocalStemSource.desktop(downloads)
                  : LocalStemSource.android(downloads),
          runner: FrbStemRunner(),
          model: EmbeddedStemModel(store.root),
          store: store,
          settings: SettingsDAO(DBProvider.db),
          windows: Platform.isWindows,
          policy: Platform.isWindows ? null : StemPlatformPolicy());
      stemService!.observe();
    }
  }

  static void _wirePluginDependencies() {
    if (_pluginsWired) return;
    _pluginsWired = true;
    // ── Plugin system ──────────────────────────────────────────────────────

    // 1. DAO for plugin storage persistence.
    pluginStorageDao = PluginStorageDao(DBProvider.db);

    // 1b. Cache DAO for API response / pre-fetch caching.
    cacheDAO = CacheDAO(DBProvider.db);

    // 1c. Plugin response cache (L1 LRU + L2 Isar, lifecycle-aware).
    pluginCache = PluginCacheRepository(
      store: PluginCacheStore(),
      cacheDao: cacheDAO,
      writer: PluginCacheWriter(cacheDAO),
    );

    pluginRepositoryService =
        PluginRepositoryService(settingsDao: SettingsDAO(DBProvider.db));

    // 2. Event bus (singleton — connect later during plugin init).
    pluginEventBus = PluginEventBus.instance;

    // 3. Storage service (needs DAO + event bus).
    pluginStorageService = PluginStorageService(
      dao: pluginStorageDao,
      eventBus: pluginEventBus,
    );

    // 4. Plugin service (main interface — initialize later with pluginsDir).
    pluginService = PluginService();
  }

  /// Initialize the plugin system.
  ///
  /// Call this AFTER [setup()] and AFTER the database is open.
  /// This creates the Rust PluginManager, connects the event bus,
  /// preloads storage from Isar, and starts listening for storage events.
  static Future<void> initializePluginSystem() async {
    _wirePluginDependencies();
    // 1. Initialize PluginService (creates Rust PluginManager).
    await pluginService.initialize();

    // 2. Connect event bus to Rust event stream.
    pluginEventBus.connect(pluginService.manager);

    // 3. Preload all Isar storage entries into Rust in-memory storage.
    await pluginStorageService.preloadAll(pluginService.manager);

    // 4. Start listening for storage mutation events (persist to Isar).
    pluginStorageService.startListening();
  }

  /// Shutdown plugin system gracefully.
  static Future<void> disposePluginSystem() async {
    if (!_pluginsWired) return;
    pluginStorageService.dispose();
    pluginEventBus.dispose();
    await pluginService.dispose();
  }
}
