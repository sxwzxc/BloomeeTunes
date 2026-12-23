import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/routes/direct_back_route.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/l10n/stem_inference_labels.dart';
import 'package:Bloomee/screens/screen/player_views/stem_benchmark_view.dart';
import 'package:Bloomee/services/stems/stem_inference.dart';
import 'package:Bloomee/services/stems/stem_service.dart';
import 'package:flutter/material.dart';

import 'setting_shared_widgets.dart';

class StemExpertSettings extends StatefulWidget {
  final StemService service;
  final bool Function() isPlaying;

  const StemExpertSettings(
      {super.key, required this.service, required this.isPlaying});

  @override
  State<StemExpertSettings> createState() => _StemExpertSettingsState();
}

class _StemExpertSettingsState extends State<StemExpertSettings> {
  late var _initial = _load();
  StemInferenceSettings? _updated;
  bool _saving = false;
  bool _saveFailed = false;

  Future<({StemInferenceSettings settings, List<StemInferenceMode> modes})>
      _load() async => (
            settings: await widget.service.inferenceSettings(),
            modes: await widget.service.inferenceModes(),
          );

  Future<void> _save(StemInferenceSettings value) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      await widget.service.setInferenceSettings(value);
      if (mounted) setState(() => _updated = value);
    } catch (_) {
      if (mounted) setState(() => _saveFailed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: AppBar(
        backgroundColor: AppTheme.colorsOf(context).surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 64,
        leading: Padding(
          padding: EdgeInsets.only(left: 12),
          child: BackButton(color: AppTheme.colorsOf(context).onSurface),
        ),
        title: Text(l10n.stemExpertSettings,
            style: Default_Theme.secondoryTextStyleMedium.copyWith(
                color: AppTheme.colorsOf(context).onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: 0),
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
          top: false,
          child: FutureBuilder(
            future: _initial,
            builder: (context, snapshot) {
              final data = snapshot.data;
              return ListView(
                physics: const BouncingScrollPhysics(),
                padding: settingsPagePadding(context),
                children: [
                  SettingSectionHeader(label: l10n.stemInferenceEngine),
                  if (data == null)
                    if (snapshot.hasError)
                      Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton.icon(
                            onPressed: () => setState(() => _initial = _load()),
                            icon: const Icon(Icons.refresh_rounded),
                            label: Text(l10n.stemInferenceLoadFailed),
                          ))
                    else
                      const LinearProgressIndicator()
                  else
                    _engineControls(
                        l10n, _updated ?? data.settings, data.modes),
                  if (_saveFailed)
                    Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(l10n.stemInferenceSaveFailed,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error)),
                        )),
                  if (data != null && widget.service.supportsBenchmark) ...[
                    const SizedBox(height: 20),
                    SettingCard(children: [
                      SettingNavTile(
                        icon: Icons.speed_rounded,
                        title: l10n.stemBenchmarkTitle,
                        subtitle: l10n.stemBenchmarkReport,
                        onTap: () => Navigator.push<void>(
                          context,
                          DirectBackRoute(
                            builder: (_) => StemBenchmarkView(
                                service: widget.service,
                                isPlaying: widget.isPlaying),
                          ),
                        ),
                      ),
                    ]),
                  ],
                ],
              );
            },
          )),
    );
  }

  Widget _engineControls(AppLocalizations l10n, StemInferenceSettings settings,
      List<StemInferenceMode> modes) {
    final items = [
      for (final mode in modes)
        SettingDropdownItem(value: mode, label: stemInferenceLabel(l10n, mode))
    ];

    return SettingCard(children: [
      SettingDropdownTile<StemInferenceMode>(
        key: const ValueKey('stem-inference-primary'),
        icon: Icons.memory_rounded,
        title: l10n.stemInferencePrimary,
        value: settings.primary,
        items: items,
        onChanged: _saving
            ? null
            : (mode) {
                if (mode == null) return;
                _save((
                  primary: mode,
                  fallback: mode == settings.fallback
                      ? settings.primary
                      : settings.fallback
                ));
              },
      ),
      const SettingDivider(),
      SettingDropdownTile<StemInferenceMode>(
        key: const ValueKey('stem-inference-fallback'),
        icon: Icons.swap_horiz_rounded,
        title: l10n.stemInferenceFallback,
        value: settings.fallback,
        items: items,
        onChanged: _saving
            ? null
            : (mode) {
                if (mode == null) return;
                _save((
                  primary: mode == settings.primary
                      ? settings.fallback
                      : settings.primary,
                  fallback: mode
                ));
              },
      ),
    ]);
  }
}
