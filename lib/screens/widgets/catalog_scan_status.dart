import 'package:Bloomee/blocs/local_music/cubit/local_music_cubit.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class CatalogScanStatus extends StatefulWidget {
  const CatalogScanStatus({super.key});

  @override
  State<CatalogScanStatus> createState() => _CatalogScanStatusState();
}

class _CatalogScanStatusState extends State<CatalogScanStatus> {
  bool _cancelling = false;

  @override
  Widget build(BuildContext context) {
    final library = context.read<LocalMusicCubit>();
    final progress = library.desktopScanProgress;
    if (progress == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;
    return ValueListenableBuilder<int>(valueListenable: progress,
      builder: (context, count, _) => Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(l10n.desktopScanCount(count)),
          TextButton.icon(icon: const Icon(Icons.cancel_outlined),
            label: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            onPressed: _cancelling ? null : () {
              setState(() => _cancelling = true);
              library.cancelDesktopScan();
            }),
        ]));
  }
}
