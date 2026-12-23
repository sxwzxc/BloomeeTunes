import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/core/models/catalog_effect_settings.dart';
import 'package:Bloomee/core/models/effect_catalog.dart';
import 'package:Bloomee/core/models/playback_audio_settings.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/desktop_labels.dart';
import 'package:Bloomee/screens/screen/player_views/equalizer_view.dart';
import 'package:Bloomee/screens/screen/player_views/playback_audio_view.dart';
import 'package:Bloomee/screens/widgets/bloomee_ui_kit/bloomee_dialog.dart';
import 'package:Bloomee/services/bloomee_player.dart';
import 'package:Bloomee/services/player/player_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import 'audio_effects_export_view.dart';
import 'audio_presets_setting.dart';
import 'audio_effects_scaffold.dart';
import 'setting_shared_widgets.dart';
import 'setting_slider_tile.dart';
import 'steam_audio_view.dart';
import 'viper_audio_view.dart';

class AudioEffectsSettings extends StatefulWidget {
  final BloomeeMusicPlayer player;
  final EffectLibrary? library;

  const AudioEffectsSettings({super.key, required this.player, this.library});

  @override
  State<AudioEffectsSettings> createState() => _AudioEffectsSettingsState();
}

class _AudioEffectsSettingsState extends State<AudioEffectsSettings> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  late var _catalog = CatalogEffect.load();
  String? _category;
  bool _saving = false;
  bool _failed = false;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _apply(CatalogEffectRack rack) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final current = widget.player.engine.playbackAudioSettings;
      await widget.player
          .setPlaybackAudioSettings(current.copyWith(catalog: rack));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _confirmLibraryReset(EffectLibrary library) {
    final l10n = AppLocalizations.of(context)!;
    FocusScope.of(context).unfocus();
    showBloomeeDialog<void>(
      context: context,
      icon: Icons.restart_alt_rounded,
      title: l10n.audioEffectResetAll,
      subtitle: l10n.audioEffectResetLibraryConfirm(library.label),
      actions: [
        BloomeeDialogAction.text(l10n.buttonCancel),
        BloomeeDialogAction.filled(l10n.storageResetButton, isDestructive: true,
            onPressed: () {
          if (!mounted) return;
          final rack = widget.player.engine.playbackAudioSettings.catalog;
          final reset = rack.resetLibrary(library.name);
          if (reset != rack) _apply(reset);
        }),
      ],
    );
  }

  void _open(Widget page) => Navigator.of(context).push<void>(
        DirectBackRoute(builder: (_) => page),
      );

  void _edit(CatalogEffect effect) => _open(_EffectSettings(
        player: widget.player,
        effect: effect,
      ));

  void _refresh() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final engine = widget.player.engine;
    final library = widget.library;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final query = _search.text.trim();
    final browsing = library != null || query.isNotEmpty;
    return AudioEffectsScaffold(
      title: library == null
          ? l10n.audioSettingsTitle
          : _libraryTitle(l10n, library),
      body: StreamBuilder<PlaybackAudioSettings>(
        stream: engine.playbackAudioSettingsStream,
        initialData: engine.playbackAudioSettings,
        builder: (context, settings) => FutureBuilder<List<CatalogEffect>>(
          future: _catalog,
          builder: (context, snapshot) {
            final rack = settings.requireData.catalog;
            final canResetLibrary = library != null &&
                !_saving &&
                rack.resetLibrary(library.name) != rack;
            final effects = snapshot.data ?? const <CatalogEffect>[];
            final all = effects.where(
                (effect) => library == null || effect.library == library);
            final matches = browsing
                ? all
                    .where((effect) =>
                        (_category == null || effect.category == _category) &&
                        effect.matches(query))
                    .toList()
                : const <CatalogEffect>[];
            final categories = {
              for (final effect in all)
                effect.category: effect.categoryLabel(chinese)
            };
            final names = categories.keys.toList()
              ..sort((a, b) => categories[a]!.compareTo(categories[b]!));
            final general = l10n.audioGeneralSettings;
            final showGeneral = library == null &&
                _matchesEntry(query, [
                  general,
                  l10n.playerSettingEqualizer,
                  'EQ',
                  'JamesDSP',
                  'Crossfade',
                  l10n.playerSettingCrossfade,
                  l10n.audioReverb,
                  l10n.audioSpeed,
                  l10n.audioPreGain,
                  l10n.audioFloatProcessing,
                  l10n.audioOversampling,
                  l10n.audioSpatialGroup,
                  l10n.audioStereoWidth,
                  l10n.audioCrossfeed,
                  l10n.audioDynamicBass,
                  l10n.audioCompressor,
                ]);
            final showSteam = library == null &&
                _matchesEntry(query, [
                  l10n.audioSteamAudio,
                  'Steam 360',
                  l10n.audioSteamPositionPath,
                  l10n.audioSteamDistance,
                  l10n.audioSteamDistanceAttenuation,
                  l10n.audioSteamReferenceDistance,
                  l10n.audioSteamAirAbsorption,
                  l10n.audioSteamSpread,
                  l10n.audioSteamSpatialMix,
                  l10n.audioSteamWetGain,
                  l10n.audioSteamAmbisonicOrder,
                  l10n.audioSteamStereoSources,
                  l10n.audioSteamStereoAngle,
                  l10n.audioSteamHrtfProfile,
                  l10n.audioSteamHrtfImport,
                ]);
            final showViper = library == null &&
                _matchesEntry(query, [
                  l10n.viperGroup,
                  l10n.viperLimiter,
                  l10n.viperEcho,
                  l10n.viperDistortion,
                  l10n.viperImaging,
                  l10n.viperDynamicEq,
                ]);
            final entries = [
              if (showGeneral)
                SettingNavTile(
                  icon: Icons.tune_rounded,
                  title: general,
                  onTap: () =>
                      _open(_GeneralAudioSettings(player: widget.player)),
                ),
              if (showSteam)
                StreamBuilder<SteamAudioAvailability>(
                  stream: engine.steamAudioAvailabilityStream,
                  initialData: engine.steamAudioAvailability,
                  builder: (context, availability) => SettingNavTile(
                    icon: Icons.headphones_rounded,
                    title: l10n.audioSteamAudio,
                    subtitle: steamAudioUnavailableReason(
                        l10n, availability.requireData),
                    onTap: () => _open(SteamAudioView(player: widget.player)),
                  ),
                ),
              if (showViper)
                SettingNavTile(
                  icon: Icons.surround_sound_rounded,
                  title: l10n.viperGroup,
                  onTap: () => _open(ViperAudioView(player: widget.player)),
                ),
              if (!browsing)
                for (final pack in EffectLibrary.values)
                  SettingNavTile(
                    icon: pack == EffectLibrary.daisysp
                        ? Icons.multiline_chart_rounded
                        : Icons.graphic_eq_rounded,
                    title: _libraryTitle(l10n, pack),
                    subtitle:
                        '${effects.where((effect) => effect.library == pack).length}',
                    onTap: () => _open(AudioEffectsSettings(
                        player: widget.player, library: pack)),
                  ),
            ];
            final padding = settingsPagePadding(context);
            return CustomScrollView(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: padding.copyWith(bottom: 0),
                  sliver: SliverToBoxAdapter(
                      child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _searchField(l10n),
                      if (library == null) ...[
                        const SizedBox(height: 8),
                        SettingNavTile(
                            icon: Icons.bookmarks_outlined,
                            title: l10n.desktopAudioPresets,
                            onTap: () => _open(const AudioPresetsSetting())),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          key: const ValueKey('audio-effects-export'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            backgroundColor: AppTheme.colorsOf(context).primary,
                            foregroundColor:
                                AppTheme.colorsOf(context).onPrimary,
                          ),
                          icon: const Icon(Icons.file_download_outlined),
                          label: Text(l10n.audioEffectsExportTitle,
                              textAlign: TextAlign.center),
                          onPressed: () => _open(
                              AudioEffectsExportView(player: widget.player)),
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (library != null) ...[
                        SettingCard(children: [
                          if (names.isNotEmpty) ...[
                            SettingDropdownTile<String>(
                              icon: Icons.filter_list_rounded,
                              title: l10n.audioEffectCategory,
                              value: _category ?? '',
                              items: [
                                SettingDropdownItem(
                                    value: '',
                                    label: l10n.audioEffectAllCategories),
                                for (final name in names)
                                  SettingDropdownItem(
                                      value: name, label: categories[name]!),
                              ],
                              onChanged: (value) {
                                _category = value == '' ? null : value;
                                _refresh();
                              },
                            ),
                            const SettingDivider(),
                          ],
                          Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                              key: const ValueKey('audio-effect-reset-library'),
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              leading: SettingIconBox(
                                icon: Icons.restart_alt_rounded,
                                color: canResetLibrary
                                    ? null
                                    : Theme.of(context).disabledColor,
                              ),
                              title: Text(l10n.audioEffectResetAll),
                              enabled: canResetLibrary,
                              onTap: canResetLibrary
                                  ? () => _confirmLibraryReset(library)
                                  : null,
                            ),
                          ),
                        ]),
                        const SizedBox(height: 12),
                      ],
                      if (entries.isNotEmpty) ...[
                        SettingSectionHeader(label: l10n.audioEffectLibraries),
                        SettingCard(children: [
                          for (final (index, entry) in entries.indexed) ...[
                            if (index > 0) const SettingDivider(),
                            entry,
                          ],
                        ]),
                        const SizedBox(height: 16),
                      ],
                      if (_failed)
                        Semantics(
                          liveRegion: true,
                          child: SettingInfoText(
                            text: l10n.audioApplyFailed,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      if (!browsing && rack.active.isNotEmpty)
                        _activeEffects(l10n, rack, effects, chinese),
                      if (snapshot.hasError)
                        TextButton.icon(
                          onPressed: () =>
                              setState(() => _catalog = CatalogEffect.load()),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(l10n.audioEffectCatalogLoadFailed),
                        )
                      else if (!snapshot.hasData && browsing)
                        const LinearProgressIndicator()
                      else if (browsing && matches.isEmpty && entries.isEmpty)
                        SettingInfoText(text: l10n.audioEffectNoResults),
                    ],
                  )),
                ),
                SliverPadding(
                  padding: padding.copyWith(top: 0),
                  sliver: SliverList.builder(
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final effect = matches[index];
                      return ListTile(
                        key: ValueKey(effect.id),
                        leading: const SettingIconBox(
                            icon: Icons.graphic_eq_rounded),
                        title: Text(effect.displayName(chinese)),
                        subtitle: Text(library == null
                            ? '${effect.library.label} / ${effect.categoryLabel(chinese)}'
                            : effect.categoryLabel(chinese)),
                        trailing: rack[effect.id].enabled
                            ? Icon(Icons.check_circle_outline_rounded,
                                color: AppTheme.colorsOf(context).primary,
                                semanticLabel: l10n.audioEffectEnabled)
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: _saving ? null : () => _edit(effect),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _searchField(AppLocalizations l10n) => TextField(
        key: const ValueKey('audio-effect-search'),
        controller: _search,
        textInputAction: TextInputAction.search,
        onChanged: (_) => _refresh(),
        decoration: InputDecoration(
          labelText: l10n.audioEffectSearch,
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip:
                      MaterialLocalizations.of(context).deleteButtonTooltip,
                  onPressed: () {
                    _search.clear();
                    _refresh();
                  },
                ),
          filled: true,
          fillColor: AppTheme.colorsOf(context)
              .onSurfaceVariant
              .withValues(alpha: .06),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );

  Widget _activeEffects(AppLocalizations l10n, CatalogEffectRack rack,
      List<CatalogEffect> effects, bool chinese) {
    final slots = rack.active.toList();
    final byId = {for (final effect in effects) effect.id: effect};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingSectionHeader(label: l10n.audioEffectRack),
        for (var i = 0; i < slots.length; i++) ...[
          if (i != 0) const SettingDivider(),
          ListTile(
            key: ValueKey('active-${slots[i].id}'),
            leading: const SettingIconBox(icon: Icons.graphic_eq_rounded),
            title: Text(byId[slots[i].id]?.displayName(chinese) ?? slots[i].id),
            subtitle: Text(byId[slots[i].id]?.library.label ?? ''),
            onTap: byId[slots[i].id] == null
                ? null
                : () => _edit(byId[slots[i].id]!),
            trailing: PopupMenuButton<int>(
              enabled: !_saving,
              icon: const Icon(Icons.more_vert_rounded),
              itemBuilder: (context) => [
                if (i > 0)
                  PopupMenuItem(value: -1, child: Text(l10n.stemQueueMoveUp)),
                if (i < slots.length - 1)
                  PopupMenuItem(value: 1, child: Text(l10n.stemQueueMoveDown)),
                PopupMenuItem(value: 0, child: Text(l10n.audioOff)),
              ],
              onSelected: (action) {
                final id = slots[i].id;
                final current =
                    widget.player.engine.playbackAudioSettings.catalog;
                _apply(action == 0
                    ? current.update(id, enabled: false)
                    : current.move(id, action));
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _CrossfadeSlider extends StatelessWidget {
  final BloomeeMusicPlayer player;
  const _CrossfadeSlider({required this.player});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return BlocSelector<SettingsCubit, SettingsState, int>(
      selector: (state) => state.crossfadeDuration,
      builder: (context, seconds) => SettingSliderTile(
        icon: Icons.graphic_eq_rounded,
        title: l10n.playerSettingCrossfade,
        value: seconds.toDouble(),
        min: 0,
        max: 12,
        divisions: 6,
        ticks: const [0, 2, 4, 6, 8, 10, 12],
        subtitle: (value) => value == 0
            ? l10n.playerSettingCrossfadeInstant
            : l10n.playerSettingCrossfadeBlend(value.round()),
        format: (value) =>
            value == 0 ? l10n.playerSettingCrossfadeOff : '${value.round()}s',
        onChanged: (value) {
          final duration = value.round();
          context.read<SettingsCubit>().setCrossfadeDuration(duration);
          player.setCrossfadeDuration(Duration(seconds: duration));
        },
      ),
    );
  }
}

bool _matchesEntry(String query, List<String> labels) => labels.any((label) =>
    CatalogEffect.normalize(label).contains(CatalogEffect.normalize(query)));

String _libraryTitle(AppLocalizations l10n, EffectLibrary library) =>
    switch (library) {
      EffectLibrary.daisysp => l10n.audioDaisyEffects,
      EffectLibrary.airwindows => l10n.audioAirwindowsEffects,
    };

class _EffectSettings extends StatefulWidget {
  final BloomeeMusicPlayer player;
  final CatalogEffect effect;
  const _EffectSettings({required this.player, required this.effect});

  @override
  State<_EffectSettings> createState() => _EffectSettingsState();
}

class _EffectSettingsState extends State<_EffectSettings> {
  bool _saving = false;
  bool _failed = false;

  Future<void> _save({bool? enabled, List<double>? values}) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      final settings = widget.player.engine.playbackAudioSettings;
      await widget.player.setPlaybackAudioSettings(settings.copyWith(
          catalog: settings.catalog
              .update(widget.effect.id, enabled: enabled, values: values)));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final chinese = Localizations.localeOf(context).languageCode == 'zh';
    final effect = widget.effect;
    final engine = widget.player.engine;
    final percent = NumberFormat.percentPattern(l10n.localeName);
    return StreamBuilder<PlaybackAudioSettings>(
      stream: engine.playbackAudioSettingsStream,
      initialData: engine.playbackAudioSettings,
      builder: (context, snapshot) => StreamBuilder<bool>(
        stream: engine.audioEffectsAvailableStream,
        initialData: engine.audioEffectsAvailable,
        builder: (context, _) {
          final rack = snapshot.requireData.catalog;
          final slot = rack[effect.id];
          final available = engine.catalogEffectsAvailable;
          final full = !slot.enabled &&
              rack.active.length >= CatalogEffectRack.maxEnabled;
          final parameters = effect.parameters;
          final values = slot.values.length == parameters.length
              ? slot.values
              : [for (final param in parameters) param.initial];
          return AudioEffectsScaffold(
            title: effect.displayName(chinese),
            actions: [
              IconButton(
                tooltip: l10n.audioEffectResetParameters,
                icon: const Icon(Icons.restart_alt_rounded),
                onPressed: _saving || slot.values.isEmpty
                    ? null
                    : () => _save(values: const []),
              )
            ],
            body: Builder(
                builder: (context) => ListView(
                      padding: settingsPagePadding(context),
                      children: [
                        SettingSectionHeader(
                            label:
                                '${effect.library.label} / ${effect.categoryLabel(chinese)}'),
                        SettingCard(children: [
                          SettingToggleTile(
                            key: const ValueKey('audio-effect-enable'),
                            icon: Icons.graphic_eq_rounded,
                            title: l10n.audioEffectEnable,
                            value: slot.enabled,
                            optimistic: false,
                            onChanged: _saving ||
                                    (!slot.enabled && (!available || full))
                                ? null
                                : (value) => _save(enabled: value),
                          ),
                          if (!available)
                            SettingInfoText(
                                text: engine.audioEffectsAvailable
                                    ? l10n.audioEffectCatalogUnavailable
                                    : l10n.audioEffectsUnavailable),
                          if (full)
                            SettingInfoText(text: l10n.audioEffectRackFull),
                        ]),
                        if (effect.summary.isNotEmpty)
                          SettingInfoText(text: effect.summary),
                        if (_failed)
                          Semantics(
                              liveRegion: true,
                              child: SettingInfoText(
                                  text: l10n.audioApplyFailed,
                                  color: Theme.of(context).colorScheme.error)),
                        if (parameters.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          SettingSectionHeader(
                              label: l10n.audioEffectParameters),
                          SettingCard(children: [
                            for (var i = 0; i < parameters.length; i++) ...[
                              if (i != 0) const SettingDivider(),
                              SettingSliderTile(
                                key: ValueKey('effect-parameter-$i'),
                                title: parameters[i].label,
                                value: values[i],
                                min: 0,
                                max: 1,
                                divisions: 100,
                                format: percent.format,
                                onChanged: _saving
                                    ? null
                                    : (value) {
                                        final edited = values.toList()
                                          ..[i] = value;
                                        _save(values: edited);
                                      },
                              ),
                            ],
                          ]),
                        ],
                      ],
                    )),
          );
        },
      ),
    );
  }
}

class _GeneralAudioSettings extends StatelessWidget {
  final BloomeeMusicPlayer player;
  const _GeneralAudioSettings({required this.player});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AudioEffectsScaffold(
      title: l10n.audioGeneralSettings,
      body: Builder(
          builder: (context) =>
              ListView(padding: settingsPagePadding(context), children: [
                SettingSectionHeader(label: l10n.playerSettingPlaybackHeader),
                SettingCard(children: [
                  SettingNavTile(
                    icon: Icons.equalizer_rounded,
                    title: l10n.playerSettingEqualizer,
                    subtitle: l10n.playerSettingEqualizerSubtitle,
                    onTap: () => Navigator.of(context).push<void>(
                      DirectBackRoute(builder: (_) => const EqualizerView()),
                    ),
                  ),
                  const SettingDivider(),
                  _CrossfadeSlider(player: player),
                ]),
                const SizedBox(height: 16),
                PlaybackAudioSettingsSection(player: player),
              ])),
    );
  }
}
