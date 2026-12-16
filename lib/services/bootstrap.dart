import 'dart:developer';
import 'dart:io' show Platform;

import 'package:Bloomee/core/di/service_locator.dart';
import 'package:Bloomee/services/rust_library.dart';
import 'package:Bloomee/src/rust/frb_generated.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:path_provider/path_provider.dart';

/// Application bootstrap — run once before [runApp].
///
/// Responsibilities:
/// - Initialize platform path constants.
/// - Open the Isar database via [DBProvider].
/// - Schedule periodic DB maintenance tasks.
/// - Wire the [ServiceLocator] for the local library and backups.
Future<void> bootstrapApp() async {
  // Initialize flutter_rust_bridge before any Rust API call.
  await RustLib.init(
    externalLibrary: rustLibraryOverride(isIOS: Platform.isIOS),
  );

  final String appDocPath = (await getApplicationDocumentsDirectory()).path;
  final String appSuppPath = (await getApplicationSupportDirectory()).path;

  // Open DB and schedule maintenance.
  await DBProvider.init(
      appSupportPath: appSuppPath, appDocumentsPath: appDocPath);

  // DI wiring (registers singletons).
  await ServiceLocator.setup();
  await DBProvider.scheduleMaintenance(
      runMaintenance: ServiceLocator.backupRepository.runMaintenance);
  try {
    await ServiceLocator.backupRepository.cleanInterruptedWork();
  } catch (error) {
    log('Backup staging cleanup skipped', error: error, name: 'Bootstrap');
  }
}
