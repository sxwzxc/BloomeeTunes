import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/stems/stem_exporter.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'snackbar.dart';

Future<void> reportStemExport(
    BuildContext context, Future<StemExportResult> export) async {
  final l10n = AppLocalizations.of(context)!;
  try {
    final result = await export;
    if (!context.mounted) return;
    switch (result) {
      case StemExportResult.saved:
        SnackbarService.showMessage(l10n.stemExportSaved);
      case StemExportResult.unavailable:
        SnackbarService.showMessage(l10n.stemCacheError);
      case StemExportResult.cancelled:
        break;
    }
  } catch (_) {
    if (context.mounted) SnackbarService.showMessage(l10n.stemExportError);
  }
}

Future<void> confirmStemCacheClear(
    BuildContext context, BloomeeMusicPlayer player,
    {String? trackId, bool cancelJobs = true}) async {
  final l10n = AppLocalizations.of(context)!;
  final (title, message) = switch ((trackId, cancelJobs)) {
    (String(), _) => (l10n.stemClearTrack, l10n.stemClearTrackConfirm),
    (null, true) => (l10n.stemClearAll, l10n.stemClearAllConfirm),
    (null, false) => (l10n.stemQueueDeleteAll, l10n.stemQueueDeleteAllConfirm),
  };
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final colors = AppTheme.colorsOf(context);
      return AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.buttonCancel)),
          FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l10n.buttonDelete)),
        ],
      );
    },
  );
  if (confirmed != true || !context.mounted) return;
  try {
    final deferred =
        await player.clearStemCache(trackId: trackId, cancelJobs: cancelJobs);
    if (context.mounted) {
      SnackbarService.showMessage(
          deferred > 0 ? l10n.stemCacheDeferred : l10n.stemCacheCleared);
    }
  } catch (_) {
    if (context.mounted) SnackbarService.showMessage(l10n.stemCacheError);
  }
}

String formatStemBytes(int bytes, String locale) {
  const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${NumberFormat(unit == 0 ? '#,##0' : '#,##0.#', locale).format(value)} ${units[unit]}';
}
