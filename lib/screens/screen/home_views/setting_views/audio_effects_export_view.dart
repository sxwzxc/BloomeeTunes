import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/core/constants/sentinel_values.dart';
import 'package:Bloomee/core/models/exported.dart' show Track;
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/player_views/stem_track_tile.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/local_music_service.dart';
import 'package:Bloomee/services/player/effect_audio_export.dart';
import 'package:Bloomee/services/player/mpv_effect_audio_renderer.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'audio_effects_scaffold.dart';
import 'setting_shared_widgets.dart';

class AudioEffectsExportView extends StatefulWidget {
  final BloomeeMusicPlayer player;
  final Future<List<Track>> Function()? loadTracks;
  final EffectAudioExporter? exporter;

  const AudioEffectsExportView(
      {super.key, required this.player, this.loadTracks, this.exporter});

  @override
  State<AudioEffectsExportView> createState() => _AudioEffectsExportViewState();
}

enum _Notice {
  saved,
  cancelled,
  background,
  source,
  download,
  runtime,
  render,
  save
}

class _AudioEffectsExportViewState extends State<AudioEffectsExportView>
    with WidgetsBindingObserver {
  late final _exporter = widget.exporter ?? EffectAudioExporter();
  late Future<List<Track>> _library = _load();
  final _query = TextEditingController();
  Track? _chosen;
  EffectAudioExportCancellation? _rendering;
  double? _progress;
  RenderedEffectAudio? _staged;
  bool _saving = false;
  _Notice? _notice;

  Future<List<Track>> _load() async =>
      (widget.loadTracks ?? LocalMusicService.create().getLocalTracks)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _query.dispose();
    _rendering?.cancel();
    final audio = _staged;
    if (!_saving && audio != null) unawaited(audio.delete());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _cancel(_Notice.background);
    }
  }

  void _cancel(_Notice reason) {
    final task = _rendering;
    if (task == null || task.isCancelled) return;
    task.cancel();
    setState(() => _notice = reason);
  }

  Future<void> _choose(Track track) async {
    if (_chosen != null) return;
    FocusScope.of(context).unfocus();
    final task = EffectAudioExportCancellation();
    final suffix = AppLocalizations.of(context)!.audioEffectsExportSuffix;
    setState(() {
      _chosen = track;
      _rendering = task;
      _progress = null;
      _notice = null;
    });
    try {
      await widget.player.sessionReady;
      task.check();
      final profile = await widget.player.engine.captureAudioEffects();
      if (profile == null) {
        throw const EffectAudioExportException(
            EffectAudioExportIssue.unsupportedRuntime);
      }
      final audio = await _exporter.render(track, profile, task,
          nameSuffix: suffix, onProgress: (progress) {
        if (mounted && !task.isCancelled && _progress != progress) {
          setState(() => _progress = progress);
        }
      });
      if (!mounted || task.isCancelled) {
        await audio.delete();
        task.check();
        return;
      }
      setState(() {
        _rendering = null;
        _staged = audio;
      });
      await _save();
    } catch (error, stack) {
      if (!task.isCancelled) {
        log('Could not render audio export',
            name: 'AudioEffectsExport', error: error, stackTrace: stack);
      }
      if (!mounted) return;
      setState(() {
        _rendering = null;
        _chosen = null;
        if (!task.isCancelled) {
          _notice = switch (error) {
            EffectAudioExportException(issue: EffectAudioExportIssue.source) =>
              _Notice.source,
            EffectAudioExportException(
              issue: EffectAudioExportIssue.notDownloaded
            ) =>
              _Notice.download,
            EffectAudioExportException(
              issue: EffectAudioExportIssue.unsupportedRuntime
            ) =>
              _Notice.runtime,
            _ => _Notice.render,
          };
        }
      });
    }
  }

  Future<void> _save() async {
    final audio = _staged;
    if (_saving || audio == null) return;
    setState(() {
      _saving = true;
      _notice = null;
    });
    var saved = false;
    try {
      saved = await _exporter.save(audio);
    } catch (error, stack) {
      log('Could not save audio export',
          name: 'AudioEffectsExport', error: error, stackTrace: stack);
      if (mounted) setState(() => _notice = _Notice.save);
    } finally {
      if (saved || !mounted) await audio.delete();
      if (mounted) {
        setState(() {
          _saving = false;
          if (saved) {
            _chosen = null;
            _staged = null;
            _notice = _Notice.saved;
          }
        });
      }
    }
  }

  Future<void> _chooseAnother() async {
    final audio = _staged;
    setState(() {
      _staged = null;
      _chosen = null;
      _notice = null;
    });
    await audio?.delete();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final chosen = _chosen;
    return PopScope(
      canPop: !_saving,
      child: AudioEffectsScaffold(
        title: l10n.audioEffectsExportTitle,
        body: chosen == null
            ? _pickSong(l10n)
            : Builder(builder: (context) => _job(context, chosen, l10n)),
      ),
    );
  }

  Widget _pickSong(AppLocalizations l10n) => StreamBuilder(
        stream: widget.player.mediaItem,
        builder: (context, _) => FutureBuilder<List<Track>>(
          future: _library,
          builder: (context, library) {
            final current = widget.player.currentTrackInfo;
            final hasCurrent = !isTrackNull(current);
            final needle = _query.text.trim().toLowerCase();
            final visible = <Track>[];
            final seen = {if (hasCurrent) current.id};
            for (final track in library.data ?? const <Track>[]) {
              if (EffectAudioExporter.supports(track) &&
                  seen.add(track.id) &&
                  _matches(track, needle)) {
                visible.add(track);
              }
            }
            final padding = settingsPagePadding(context);
            return CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: padding.copyWith(bottom: 0),
                  sliver: SliverToBoxAdapter(
                      child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _searchField(l10n),
                      if (_notice != null) _message(l10n),
                      if (hasCurrent) ...[
                        const SizedBox(height: 16),
                        SettingSectionHeader(
                            label: l10n.audioEffectsExportCurrent),
                        SettingCard(children: [
                          Material(
                            type: MaterialType.transparency,
                            child: _trackTile(current, l10n, pinned: true),
                          ),
                        ]),
                      ],
                      const SizedBox(height: 16),
                      if (visible.isNotEmpty)
                        SettingSectionHeader(
                            label: l10n.audioEffectsExportLibrary)
                      else if (library.hasError)
                        TextButton.icon(
                          onPressed: () => setState(() => _library = _load()),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(l10n.audioEffectsExportLoadFailed),
                        )
                      else if (!library.hasData)
                        LinearProgressIndicator(
                            semanticsLabel: l10n.audioEffectsExportLibrary)
                      else if (needle.isNotEmpty ||
                          !hasCurrent ||
                          !EffectAudioExporter.supports(current))
                        SettingInfoText(
                            text: needle.isEmpty
                                ? l10n.audioEffectsExportEmpty
                                : l10n.emptyNoResults),
                    ],
                  )),
                ),
                SliverPadding(
                  padding: padding.copyWith(top: 0),
                  sliver: SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) =>
                        _trackTile(visible[index], l10n),
                  ),
                ),
              ],
            );
          },
        ),
      );

  Widget _searchField(AppLocalizations l10n) => TextField(
        key: const ValueKey('audio-export-song-search'),
        controller: _query,
        textInputAction: TextInputAction.search,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: l10n.searchHintLibrary,
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _query.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip:
                      MaterialLocalizations.of(context).deleteButtonTooltip,
                  onPressed: () => setState(_query.clear),
                ),
          filled: true,
          fillColor: AppTheme.colorsOf(context)
              .onSurfaceVariant
              .withValues(alpha: .06),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );

  Widget _trackTile(Track track, AppLocalizations l10n, {bool pinned = false}) {
    final supported = EffectAudioExporter.supports(track);
    return StemTrackTile(
      key: ValueKey('audio-export-${track.id}'),
      title: track.title,
      subtitle: supported ? _artists(track) : l10n.audioEffectsExportSource,
      artwork: track.thumbnail,
      selected: pinned,
      trailing:
          Icon(supported ? Icons.chevron_right_rounded : Icons.block_rounded),
      onTap: supported ? () => _choose(track) : null,
    );
  }

  Widget _job(BuildContext context, Track track, AppLocalizations l10n) {
    final rendering = _rendering;
    final progress = _progress;
    final status = _saving
        ? l10n.audioEffectsExportSaving
        : rendering != null
            ? l10n.audioEffectsExportWorking
            : l10n.audioEffectsExportReady;
    final percent = progress == null
        ? null
        : NumberFormat.percentPattern(l10n.localeName).format(progress);
    return ListView(padding: settingsPagePadding(context), children: [
      SettingCard(children: [
        Material(
          type: MaterialType.transparency,
          child: StemTrackTile(
              title: track.title,
              subtitle: _artists(track),
              artwork: track.thumbnail),
        ),
        const SettingDivider(),
        SettingInfoText(text: status),
        if (rendering != null || _saving)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: LinearProgressIndicator(
                value: _saving ? null : progress,
                color: AppTheme.colorsOf(context).primary,
                semanticsLabel: status,
                semanticsValue: _saving ? null : percent),
          ),
      ]),
      if (_notice != null) _message(l10n),
      if (rendering != null && !rendering.isCancelled)
        Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: () => _cancel(_Notice.cancelled),
              child: Text(l10n.buttonCancel),
            )),
      if (_staged != null && !_saving)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                    onPressed: _chooseAnother,
                    child: Text(l10n.audioEffectsExportAnother)),
                FilledButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.file_download_outlined),
                  label: Text(l10n.audioEffectsExportSave),
                ),
              ]),
        ),
    ]);
  }

  Widget _message(AppLocalizations l10n) => Semantics(
        liveRegion: true,
        child: SettingInfoText(
            text: switch (_notice!) {
          _Notice.saved => l10n.stemExportSaved,
          _Notice.cancelled => l10n.audioEffectsExportCancelled,
          _Notice.background => l10n.audioEffectsExportBackground,
          _Notice.source => l10n.audioEffectsExportSource,
          _Notice.download => l10n.audioEffectsExportDownloadFirst,
          _Notice.runtime => l10n.audioEffectsExportRuntime,
          _Notice.render => l10n.audioEffectsExportFailed,
          _Notice.save => l10n.audioEffectsExportSaveFailed,
        }),
      );

  static String _artists(Track track) =>
      track.artists.map((artist) => artist.name).join(', ');

  static bool _matches(Track track, String needle) {
    if (needle.isEmpty) return true;
    final haystack =
        '${track.title} ${_artists(track)} ${track.album?.title ?? ''}'
            .toLowerCase();
    return needle.split(RegExp(r'\s+')).every(haystack.contains);
  }
}
