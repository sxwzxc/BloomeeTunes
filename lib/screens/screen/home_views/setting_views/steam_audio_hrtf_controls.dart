import 'dart:developer';
import 'dart:io';

import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart';
import 'package:Bloomee/services/player/steam_audio_hrtf_library.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'setting_shared_widgets.dart';

class SteamAudioHrtfControls extends StatefulWidget {
  const SteamAudioHrtfControls({
    super.key,
    required this.library,
    required this.selected,
    required this.onChanged,
  });

  final SteamAudioHrtfLibrary? library;
  final String selected;
  final Future<bool> Function(String)? onChanged;

  @override
  State<SteamAudioHrtfControls> createState() => _SteamAudioHrtfControlsState();
}

class _SteamAudioHrtfControlsState extends State<SteamAudioHrtfControls>
    with AutomaticKeepAliveClientMixin<SteamAudioHrtfControls> {
  Future<List<SteamAudioHrtfProfile>>? _profiles;
  SteamAudioHrtfImportIssue? _issue;
  bool _busy = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _profiles = widget.library?.list();
  }

  @override
  void didUpdateWidget(SteamAudioHrtfControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library) _profiles = widget.library?.list();
  }

  void _refreshProfiles() {
    final profiles = widget.library?.list();
    setState(() {
      _profiles = profiles;
    });
  }

  Future<void> _run(Future<void> Function(SteamAudioHrtfLibrary) action) async {
    final library = widget.library;
    if (_busy || library == null || widget.onChanged == null) return;
    setState(() {
      _busy = true;
      _issue = null;
    });
    try {
      await action(library);
    } on SteamAudioHrtfImportException catch (error) {
      if (mounted) setState(() => _issue = error.issue);
    } catch (error, stack) {
      log('Could not manage a Steam Audio HRTF',
          name: 'SteamAudioHrtfControls', error: error, stackTrace: stack);
      if (mounted) setState(() => _issue = SteamAudioHrtfImportIssue.storage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() => _run((library) async {
        // Files on iOS may not declare a SOFA content type. Use the picker
        // stream and let the library validate the extension and data.
        final picked =
            await FilePicker.platform.pickFiles(withReadStream: true);
        if (!mounted || picked == null || picked.files.isEmpty) return;
        final item = picked.files.single;
        if (item.size > SteamAudioHrtfLibrary.maxBytes) {
          throw const SteamAudioHrtfImportException(
              SteamAudioHrtfImportIssue.tooLarge);
        }
        final chunks = item.readStream ??
            (item.path == null ? null : File(item.path!).openRead());
        if (chunks == null) {
          throw const SteamAudioHrtfImportException(
              SteamAudioHrtfImportIssue.storage);
        }
        final imported = await library.importSofa(item.name, chunks);
        if (!mounted) return;
        _refreshProfiles();
        await widget.onChanged?.call(imported.id);
      });

  void _confirmRemove(AppLocalizations strings, SteamAudioHrtfProfile profile) {
    showBloomeeDialog<void>(
      context: context,
      title: strings.audioSteamHrtfRemove,
      subtitle: profile.name,
      icon: Icons.delete_outline_rounded,
      actions: [
        BloomeeDialogAction.text(strings.buttonCancel),
        BloomeeDialogAction.filled(strings.buttonDelete, isDestructive: true,
            onPressed: () {
          if (!mounted) return;
          _run((library) async {
            if (widget.selected == profile.id &&
                await widget.onChanged?.call('') != true) {
              return;
            }
            await library.remove(profile.id);
            if (mounted) _refreshProfiles();
          });
        }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final strings = AppLocalizations.of(context)!;
    final editable = widget.onChanged != null && !_busy;
    String bundledLabel(SteamAudioBundledHrtf profile) => switch (profile) {
          SteamAudioBundledHrtf.kemarNormal =>
            strings.audioSteamHrtfKemarNormal,
          SteamAudioBundledHrtf.kemarLarge => strings.audioSteamHrtfKemarLarge,
          SteamAudioBundledHrtf.sadieKu100 => profile.nameLabel,
        };
    return FutureBuilder<List<SteamAudioHrtfProfile>>(
      future: _profiles,
      builder: (context, snapshot) {
        final profiles = snapshot.data ?? const <SteamAudioHrtfProfile>[];
        final active =
            profiles.where((entry) => entry.id == widget.selected).firstOrNull;
        final bundled = SteamAudioBundledHrtf.find(widget.selected);
        final missing = snapshot.hasData &&
            widget.selected.isNotEmpty &&
            active == null &&
            bundled == null;
        final issue = _issue ??
            (snapshot.hasError ? SteamAudioHrtfImportIssue.storage : null);
        return SettingCard(children: [
          SettingDropdownTile<String>(
            key: const Key('steam-audio-hrtf'),
            icon: Icons.headphones_outlined,
            title: strings.audioSteamHrtfProfile,
            value: missing ? widget.selected : bundled?.id ?? active?.id ?? '',
            items: [
              SettingDropdownItem(
                  value: '', label: strings.audioSteamHrtfDefault),
              for (final profile in SteamAudioBundledHrtf.values)
                SettingDropdownItem(
                    value: profile.id, label: bundledLabel(profile)),
              for (final profile in profiles)
                SettingDropdownItem(value: profile.id, label: profile.name),
              if (missing)
                SettingDropdownItem(
                    value: widget.selected,
                    label: strings.audioSteamHrtfMissing),
            ],
            onChanged:
                editable && snapshot.connectionState != ConnectionState.waiting
                    ? (id) {
                        if (id == null) return;
                        setState(() => _issue = null);
                        widget.onChanged?.call(id);
                      }
                    : null,
          ),
          const SettingDivider(),
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: const Key('steam-audio-hrtf-import'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              leading: const SettingIconBox(icon: Icons.file_open_outlined),
              title: Text(strings.audioSteamHrtfImport),
              enabled: editable,
              onTap: editable ? _import : null,
              trailing: _busy
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : active != null
                      ? IconButton(
                          tooltip: strings.audioSteamHrtfRemove,
                          style: IconButton.styleFrom(
                              minimumSize: const Size.square(48)),
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: editable
                              ? () => _confirmRemove(strings, active)
                              : null,
                        )
                      : null,
            ),
          ),
          if (issue != null)
            Semantics(
                liveRegion: true,
                child: SettingInfoText(
                  text: switch (issue) {
                    SteamAudioHrtfImportIssue.invalid =>
                      strings.audioSteamHrtfInvalid,
                    SteamAudioHrtfImportIssue.tooLarge =>
                      strings.audioSteamHrtfTooLarge,
                    SteamAudioHrtfImportIssue.storage =>
                      strings.audioSteamHrtfStorageError,
                  },
                  color: Theme.of(context).colorScheme.error,
                )),
        ]);
      },
    );
  }
}
