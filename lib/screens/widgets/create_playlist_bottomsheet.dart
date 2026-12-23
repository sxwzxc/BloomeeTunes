import 'package:Bloomee/blocs/library/cubit/library_items_cubit.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

Future<void> createPlaylistDialog(BuildContext context) async {
  final library = context.read<LibraryItemsCubit>();
  final name = await showDialog<String>(
    context: context,
    barrierLabel:
        AppLocalizations.of(context)!.createPlaylistDialogBarrierLabel,
    builder: (_) => const _CreatePlaylistDialog(),
  );
  if (name != null && context.mounted) await library.createPlaylist(name);
}

class _CreatePlaylistDialog extends StatefulWidget {
  const _CreatePlaylistDialog();

  @override
  State<_CreatePlaylistDialog> createState() => _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends State<_CreatePlaylistDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.length > 2) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final labels = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    const minimum = Size(48, 48);
    return AlertDialog(
      scrollable: true,
      constraints: const BoxConstraints(maxWidth: 400),
      title: Text(labels.playlistCreateNew),
      content: TextField(
        autofocus: true,
        controller: _controller,
        textInputAction: TextInputAction.done,
        maxLength: 35,
        decoration: InputDecoration(
          labelText: labels.createPlaylistDialogNameHint,
          labelStyle: TextStyle(color: colors.onSurfaceVariant),
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: minimum),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(labels.buttonCancel),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, child) => FilledButton(
            style: FilledButton.styleFrom(minimumSize: minimum),
            onPressed: value.text.trim().length > 2 ? _submit : null,
            child: child,
          ),
          child: Text(labels.createPlaylistDialogCreate),
        ),
      ],
    );
  }
}
