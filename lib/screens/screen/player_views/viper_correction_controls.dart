import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:Bloomee/core/models/viper_audio_settings.dart';
import 'package:Bloomee/core/models/viper_correction.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_shared_widgets.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/setting_slider_tile.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class ViperCorrectionControls extends StatefulWidget {
  const ViperCorrectionControls(
      {super.key, required this.settings, this.onChanged});

  final ViperAudioSettings settings;
  final ValueChanged<ViperAudioSettings>? onChanged;

  @override
  State<ViperCorrectionControls> createState() =>
      _ViperCorrectionControlsState();
}

class _ViperCorrectionControlsState extends State<ViperCorrectionControls> {
  bool _picking = false;

  Future<void> _import({required bool ddc}) async {
    setState(() => _picking = true);
    try {
      final result = await FilePicker.platform.pickFiles(withReadStream: true);
      if (!mounted || result == null || result.files.isEmpty) return;
      final item = result.files.single;
      if (item.size > maxViperProfileBytes) throw const FormatException();
      final chunks = item.readStream ??
          (item.path == null ? null : File(item.path!).openRead());
      if (chunks == null) throw const FormatException();
      final data = BytesBuilder(copy: false);
      await for (final chunk in chunks) {
        if (data.length + chunk.length > maxViperProfileBytes) {
          throw const FormatException();
        }
        data.add(chunk);
      }
      if (!mounted) return;
      final text = utf8.decode(data.takeBytes());
      final settings = widget.settings;
      widget.onChanged?.call(ddc
          ? settings.withDdc(ViperDdcProfile.parse(item.name, text))
          : settings.withParametricEq(ViperParametricEq.parse(text)));
    } on Exception {
      if (mounted) {
        final s = AppLocalizations.of(context)!;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(s.viperProfileImportFailed),
        ));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppLocalizations.of(context)!;
    final material = MaterialLocalizations.of(context);
    final settings = widget.settings;
    final eq = settings.parametricEq;
    final ddc = settings.ddc;
    final onChanged = _picking ? null : widget.onChanged;
    final number = NumberFormat('0.##', s.localeName);

    void setEq(ViperParametricEq next) =>
        onChanged?.call(settings.withParametricEq(next));
    void setBand(int i, ViperEqBand band) {
      final next = [...eq.bands];
      next[i] = band;
      setEq(eq.copyWith(bands: next));
    }

    String shape(ViperEqShape value) => switch (value) {
          ViperEqShape.peak => s.viperPeakFilter,
          ViperEqShape.lowShelf => s.viperLowShelf,
          ViperEqShape.highShelf => s.viperHighShelf,
          ViperEqShape.lowPass => s.viperLowPass,
          ViperEqShape.highPass => s.viperHighPass,
        };
    String channel(ViperEqChannel value) => switch (value) {
          ViperEqChannel.stereo => s.viperStereo,
          ViperEqChannel.left => s.viperLeft,
          ViperEqChannel.right => s.viperRight,
        };

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SettingSectionHeader(label: s.viperCorrectionGroup),
      SettingCard(children: [
        Material(
            type: MaterialType.transparency,
            child: Column(children: [
              SettingToggleTile(
                key: const Key('audio-viper-ddc'),
                icon: Icons.headphones_outlined,
                title: s.viperDdc,
                subtitle: ddc?.name,
                value: settings.ddcEnabled,
                optimistic: false,
                onChanged: ddc == null || onChanged == null
                    ? null
                    : (enabled) =>
                        onChanged(settings.withDdc(ddc, enabled: enabled)),
              ),
              ListTile(
                leading: const Icon(Icons.file_open_outlined),
                title: Text(s.viperImportDdc),
                enabled: onChanged != null,
                onTap: onChanged == null ? null : () => _import(ddc: true),
                trailing: ddc == null
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: material.deleteButtonTooltip,
                        onPressed: onChanged == null
                            ? null
                            : () => onChanged(settings.withDdc(null)),
                      ),
              ),
              const SettingDivider(),
              SettingToggleTile(
                key: const Key('audio-viper-parametricEq'),
                icon: Icons.equalizer_rounded,
                title: s.viperParametricEq,
                value: eq.enabled,
                optimistic: false,
                onChanged: onChanged == null
                    ? null
                    : (enabled) => setEq(eq.copyWith(enabled: enabled)),
              ),
              ListTile(
                leading: const Icon(Icons.file_open_outlined),
                title: Text(s.viperImportEq),
                enabled: onChanged != null,
                onTap: onChanged == null ? null : () => _import(ddc: false),
              ),
              if (eq.enabled) ...[
                SettingSliderTile(
                  title: s.viperPreamp,
                  value: eq.preamp.toDouble(),
                  min: -600,
                  max: 240,
                  divisions: 420,
                  format: (x) => '${number.format(x / 10)} dB',
                  onChanged: onChanged == null
                      ? null
                      : (x) => setEq(eq.copyWith(preamp: x.round())),
                ),
                for (final (i, band) in eq.bands.indexed)
                  ExpansionTile(
                    key: ValueKey('audio-viper-peq-band-$i'),
                    title: Text(
                        '${s.viperBand} ${number.format(i + 1)}: ${number.format(band.hz)} Hz'),
                    subtitle: Text(
                        '${shape(band.shape)} \u00b7 ${channel(band.channel)}'),
                    children: [
                      SettingDropdownTile<ViperEqShape>(
                        icon: Icons.tune_rounded,
                        title: s.viperFilter,
                        value: band.shape,
                        items: [
                          for (final entry in ViperEqShape.values)
                            SettingDropdownItem(
                                value: entry, label: shape(entry))
                        ],
                        onChanged: onChanged == null
                            ? null
                            : (v) {
                                if (v != null) {
                                  setBand(i, band.copyWith(shape: v));
                                }
                              },
                      ),
                      SettingDropdownTile<ViperEqChannel>(
                        icon: Icons.surround_sound_rounded,
                        title: s.viperChannels,
                        value: band.channel,
                        items: [
                          for (final entry in ViperEqChannel.values)
                            SettingDropdownItem(
                                value: entry, label: channel(entry))
                        ],
                        onChanged: onChanged == null
                            ? null
                            : (v) {
                                if (v != null) {
                                  setBand(i, band.copyWith(channel: v));
                                }
                              },
                      ),
                      SettingSliderTile(
                        title: s.viperFrequency,
                        value: math.log(band.hz),
                        min: math.log(10),
                        max: math.log(24000),
                        divisions: 240,
                        format: (x) =>
                            '${number.format(math.exp(x).round())} Hz',
                        onChanged: onChanged == null
                            ? null
                            : (x) => setBand(
                                i, band.copyWith(hz: math.exp(x).round())),
                      ),
                      if (band.adjustableGain)
                        SettingSliderTile(
                          title: s.viperGain,
                          value: band.gain.toDouble(),
                          min: -300,
                          max: 300,
                          divisions: 300,
                          format: (x) => '${number.format(x / 10)} dB',
                          onChanged: onChanged == null
                              ? null
                              : (x) =>
                                  setBand(i, band.copyWith(gain: x.round())),
                        ),
                      SettingSliderTile(
                        title: 'Q',
                        value: math.log(band.q),
                        min: math.log(10),
                        max: math.log(3000),
                        divisions: 160,
                        format: (x) => number.format(math.exp(x).round() / 100),
                        onChanged: onChanged == null
                            ? null
                            : (x) => setBand(
                                i, band.copyWith(q: math.exp(x).round())),
                      ),
                      Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: material.deleteButtonTooltip,
                            onPressed: onChanged == null
                                ? null
                                : () {
                                    final next = [...eq.bands]..removeAt(i);
                                    setEq(eq.copyWith(bands: next));
                                  },
                          )),
                    ],
                  ),
                ListTile(
                  leading: const Icon(Icons.add_rounded),
                  title: Text(s.viperAddBand),
                  enabled: onChanged != null &&
                      eq.bands.length < ViperParametricEq.maxBands,
                  onTap: onChanged == null ||
                          eq.bands.length >= ViperParametricEq.maxBands
                      ? null
                      : () => setEq(eq
                          .copyWith(bands: [...eq.bands, const ViperEqBand()])),
                ),
              ],
            ])),
      ]),
    ]);
  }
}
