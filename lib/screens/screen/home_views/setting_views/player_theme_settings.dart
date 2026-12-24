import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/screens/widgets/obsidian_glass.dart';
import 'package:Bloomee/screens/widgets/player_backdrop.dart';
import 'package:Bloomee/screens/widgets/player_flow.dart';
import 'package:Bloomee/screens/widgets/visualizer/music_visualizer.dart';
import 'package:Bloomee/services/player/player_wallpaper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'setting_shared_widgets.dart';
import 'setting_slider_tile.dart';

class PlayerThemeSettings extends StatefulWidget {
  const PlayerThemeSettings({super.key});

  @override
  State<PlayerThemeSettings> createState() => _PlayerThemeSettingsState();
}

class _PlayerThemeSettingsState extends State<PlayerThemeSettings> {
  late final _settings = context.read<SettingsCubit>();
  late PlayerTheme _theme = _settings.state.playerTheme;
  bool _picking = false;

  void _error(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save(PlayerTheme next) async {
    final previous = _theme;
    setState(() => _theme = next);
    try {
      await _settings.setPlayerTheme(next);
    } catch (_) {
      if (mounted && _theme == next) {
        setState(() => _theme = _settings.state.playerTheme);
        _error(AppLocalizations.of(context)!.playerThemeSaveError);
      }
      if (previous.wallpaperId != next.wallpaperId) {
        await PlayerWallpaper.remove(next.wallpaperId);
      }
      return;
    }
    if (previous.wallpaperId != next.wallpaperId) {
      await PlayerWallpaper.remove(previous.wallpaperId);
    }
  }

  Future<void> _pickWallpaper() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final id = await PlayerWallpaper.pick();
      if (id == null) return;
      if (!mounted) {
        await PlayerWallpaper.remove(id);
        return;
      }
      await _save(_theme.copyWith(
          source: PlayerBackgroundSource.wallpaper, wallpaperId: id));
    } catch (_) {
      if (mounted) _error(AppLocalizations.of(context)!.playerThemeError);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _chooseSource(PlayerBackgroundSource value) {
    if (value == PlayerBackgroundSource.wallpaper && _theme.wallpaperId == 0) {
      _pickWallpaper();
    } else {
      _save(_theme.copyWith(source: value));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final ready = context.select((SettingsCubit c) => c.state.settingsReady);
    final padding = settingsPagePadding(context);
    return Scaffold(
      backgroundColor: AppTheme.colorsOf(context).surface,
      appBar: AppBar(
        backgroundColor: AppTheme.colorsOf(context).surface,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 64,
        leading: const BackButton(),
        title: Text(l.playerThemeTitle,
            style: AppTheme.secondoryTextStyleMedium.copyWith(
                color: AppTheme.colorsOf(context).onSurface,
                fontSize: 22,
                letterSpacing: -.5)),
        actions: [
          IconButton(
            tooltip: l.hapticsResetDefaults,
            onPressed: !ready || _picking
                ? null
                : () => _save(PlayerTheme.defaults
                    .copyWith(wallpaperId: _theme.wallpaperId)),
            icon: const Icon(Icons.restart_alt_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: !ready
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              top: false,
              child: AbsorbPointer(
                  absorbing: _picking,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: padding,
                        child: _Preview(theme: _theme),
                      ),
                      if (_picking) const LinearProgressIndicator(),
                      Expanded(
                          child: ListView(
                        padding: padding.copyWith(top: 4),
                        children: _controls(
                            l, MediaQuery.disableAnimationsOf(context)),
                      )),
                    ],
                  ))),
    );
  }

  List<Widget> _controls(AppLocalizations l, bool reduced) {
    final wallpaper = _theme.source == PlayerBackgroundSource.wallpaper;
    final hasWallpaper = _theme.wallpaperId != 0;
    return [
      if (!wallpaper) ...[
        SettingSectionHeader(label: l.playerThemeFlowMode),
        _Choices<PlayerFlowMode>(
          selected: _theme.flowMode,
          choices: {
            PlayerFlowMode.classic: l.playerThemeFlowClassic,
            PlayerFlowMode.aurora: l.playerThemeFlowAurora,
            PlayerFlowMode.obsidian: l.playerThemeFlowObsidian,
            PlayerFlowMode.bloom: l.playerThemeFlowBloom,
          },
          onChanged: (mode) => _save(_theme.copyWith(flowMode: mode)),
        ),
        const SizedBox(height: 20),
      ],
      SettingSectionHeader(label: l.playerThemeTone),
      _Choices<PlayerTone>(
        selected: _theme.tone,
        choices: {
          PlayerTone.system: l.playerThemeFollowApp,
          PlayerTone.light: l.playerThemeLight,
          PlayerTone.dark: l.playerThemeDark,
        },
        onChanged: (tone) => _save(_theme.copyWith(tone: tone)),
      ),
      const SizedBox(height: 20),
      SettingCard(children: [
        SettingToggleTile(
          icon: Icons.blur_on_rounded,
          title: l.playerThemeMiniPlayerGlass,
          value: _theme.miniPlayerLiquidGlass,
          optimistic: false,
          onChanged: (on) => _save(_theme.copyWith(miniPlayerLiquidGlass: on)),
        ),
        SettingToggleTile(
          icon: Icons.record_voice_over_outlined,
          title: l.lyricsShowPronunciation,
          value: _theme.lyricsShowPronunciation,
          optimistic: false,
          onChanged: (on) =>
              _save(_theme.copyWith(lyricsShowPronunciation: on)),
        ),
      ]),
      const SizedBox(height: 20),
      SettingSectionHeader(label: l.playerThemeSource),
      _Choices<PlayerBackgroundSource>(
        selected: _theme.source,
        choices: {
          PlayerBackgroundSource.artwork: l.visualizerArtwork,
          PlayerBackgroundSource.preset: l.playerThemePreset,
          PlayerBackgroundSource.custom: l.playerThemeCustom,
          PlayerBackgroundSource.wallpaper: l.playerThemeWallpaper,
        },
        onChanged: _chooseSource,
      ),
      if (_theme.source == PlayerBackgroundSource.artwork)
        SettingInfoText(
            text: l.playerThemeArtworkHint,
            color: AppTheme.colorsOf(context).onSurfaceVariant),
      if (_theme.source == PlayerBackgroundSource.custom) ...[
        const SizedBox(height: 12),
        _ColorEditor(
            colors: _theme.colors,
            onPreview: (colors) =>
                setState(() => _theme = _theme.copyWith(colors: colors)),
            onSave: () => _save(_theme)),
      ],
      if (wallpaper) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            icon: const Icon(Icons.wallpaper_rounded),
            label:
                Text(hasWallpaper ? l.playerThemeReplace : l.playerThemePick),
            onPressed: _picking ? null : _pickWallpaper,
          ),
          if (hasWallpaper)
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(Icons.remove_circle_outline_rounded),
              label: Text(l.playerThemeRemove),
              onPressed: _picking
                  ? null
                  : () => _save(_theme.copyWith(
                      source: PlayerBackgroundSource.artwork, wallpaperId: 0)),
            ),
        ]),
      ] else ...[
        const SizedBox(height: 12),
        SettingCard(children: [
          SettingToggleTile(
            icon: Icons.waves_rounded,
            title: l.playerThemeMotion,
            subtitle:
                reduced ? l.visualizerReducedMotion : l.playerThemeMotionHint,
            value: _theme.animated && !reduced,
            optimistic: false,
            onChanged:
                reduced ? null : (on) => _save(_theme.copyWith(animated: on)),
          ),
          if (_theme.animated && !reduced) ...[
            const SettingDivider(),
            SettingSliderTile(
              title: l.visualizerSpeed,
              value: _theme.speed.toDouble(),
              min: 50,
              max: 200,
              divisions: 6,
              format: (speed) => '${speed.round()}%',
              onChanged: (speed) =>
                  _save(_theme.copyWith(speed: speed.round())),
            ),
          ],
        ]),
      ],
      const SizedBox(height: 32),
    ];
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.theme});
  final PlayerTheme theme;

  @override
  Widget build(BuildContext context) {
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final colors = PlayerColors.resolve(context, theme.tone);
    final l = AppLocalizations.of(context)!;
    final height = (MediaQuery.sizeOf(context).height * .20).clamp(48.0, 160.0);
    final largeText = MediaQuery.textScalerOf(context).scale(20) > 28;
    final compact = height < 122 || largeText;
    final glass = theme.activeMode == PlayerFlowMode.obsidian;
    final side = (height * .56).clamp(24.0, 92.0);
    final content = StreamBuilder(
      stream: player.mediaItem,
      initialData: player.mediaItem.valueOrNull,
      builder: (context, snapshot) {
        final item = snapshot.data;
        final empty = item == null || item.id == 'Null';
        final title = empty ? l.playerThemeSummary : item.title;
        final artist = empty ? null : item.artist;
        final row = Row(children: [
          SizedBox.square(
            dimension: side,
            child:
                Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
              if (theme.activeMode == PlayerFlowMode.bloom) const PlayerBloom(),
              ClipRRect(
                borderRadius: BorderRadius.circular(side * .12),
                child: empty
                    ? Icon(Icons.album_rounded,
                        color: colors.ink, size: side * .75)
                    : const ExcludeSemantics(
                        child: PlayerCover(fit: BoxFit.cover)),
              ),
            ]),
          ),
          const SizedBox(width: 16),
          Expanded(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                  child: Text(title,
                      maxLines: compact || !empty ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.secondoryTextStyleMedium
                          .copyWith(color: colors.ink, fontSize: 18))),
              if (!compact && artist != null && artist.isNotEmpty)
                Text(artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.secondoryTextStyle
                        .copyWith(color: colors.secondary, fontSize: 14)),
            ],
          )),
        ]);
        if (!glass) return row;
        return ObsidianGlass(
            compact: true,
            child: Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: 12, vertical: compact ? 4 : 12),
                child: row));
      },
    );
    return SizedBox(
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: PlayerColorScope(
          colors: colors,
          child: PlayerBackdrop(
            preview: theme,
            wallpaperError: l.playerThemeError,
            bloomAtCover: true,
            child: theme.source == PlayerBackgroundSource.wallpaper
                ? null
                : Padding(
                    padding: EdgeInsets.symmetric(horizontal: glass ? 12 : 24),
                    child: Align(
                        alignment:
                            glass ? const Alignment(0, .42) : Alignment.center,
                        child: content)),
          ),
        ),
      ),
    );
  }
}

class _Choices<T> extends StatelessWidget {
  const _Choices(
      {required this.selected, required this.choices, required this.onChanged});
  final T selected;
  final Map<T, String> choices;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final count = choices.length;
      final columns = box.maxWidth / scale >= (count == 4 ? 544 : 304)
          ? count
          : box.maxWidth / scale >= 250 && count == 4
              ? 2
              : 1;
      return Wrap(spacing: 8, runSpacing: 8, children: [
        for (final choice in choices.entries)
          SizedBox(
              width: (box.maxWidth - (columns - 1) * 8) / columns,
              child: Semantics(
                selected: choice.key == selected,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    minimumSize: const Size(48, 48),
                    backgroundColor: choice.key == selected
                        ? AppTheme.colorsOf(context)
                            .primary
                            .withValues(alpha: .16)
                        : AppTheme.colorsOf(context)
                            .onSurface
                            .withValues(alpha: .05),
                    foregroundColor:
                        AppTheme.colorsOf(context).onSurfaceVariant,
                    side: choice.key == selected
                        ? BorderSide(color: AppTheme.colorsOf(context).primary)
                        : null,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () => onChanged(choice.key),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (choice.key == selected) ...[
                      Icon(Icons.check_rounded,
                          color: AppTheme.colorsOf(context).primary, size: 17),
                      const SizedBox(width: 4),
                    ],
                    Flexible(
                        child: Text(choice.value,
                            textAlign: TextAlign.center,
                            style: choice.key == selected
                                ? AppTheme.secondoryTextStyleMedium
                                : AppTheme.secondoryTextStyle)),
                  ]),
                ),
              )),
      ]);
    });
  }
}

class _ColorEditor extends StatefulWidget {
  const _ColorEditor(
      {required this.colors, required this.onPreview, required this.onSave});
  final List<int> colors;
  final ValueChanged<List<int>> onPreview;
  final VoidCallback onSave;

  @override
  State<_ColorEditor> createState() => _ColorEditorState();
}

class _ColorEditorState extends State<_ColorEditor> {
  int _index = 0;
  HSLColor? _draft;

  @override
  void didUpdateWidget(_ColorEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_draft != null &&
        (_draft!.toColor().toARGB32() & 0xffffff) != widget.colors[_index]) {
      _draft = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    Color rgb(int i) => Color(0xFF000000 | widget.colors[i]);
    final hsl = _draft ?? HSLColor.fromColor(rgb(_index));
    Widget channel(
        String label, double value, int max, HSLColor Function(double) update) {
      final suffix = max == 360 ? '°' : '%';
      return Row(children: [
        Expanded(
            flex: 2,
            child: Text(label,
                style: AppTheme.secondoryTextStyle.copyWith(
                    color: AppTheme.colorsOf(context).onSurfaceVariant,
                    fontSize: 13))),
        Expanded(
            flex: 5,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackShape: _ChannelTrack([
                  for (var i = 0; i <= 12; i++) update(max * i / 12).toColor()
                ]),
                trackHeight: 6,
                thumbColor: AppTheme.colorsOf(context).onSurface,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                tickMarkShape: SliderTickMarkShape.noTickMark,
              ),
              child: Slider(
                value: value,
                max: max.toDouble(),
                divisions: max,
                semanticFormatterCallback: (v) => '$label ${v.round()}$suffix',
                label: '${value.round()}$suffix',
                onChanged: (v) {
                  _draft = update(v);
                  widget.onPreview([...widget.colors]..[_index] =
                      _draft!.toColor().toARGB32() & 0xffffff);
                },
                onChangeEnd: (_) => widget.onSave(),
              ),
            )),
      ]);
    }

    return SettingCard(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(children: [
          Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (var i = 0; i < widget.colors.length; i++)
                  Semantics(
                      selected: i == _index,
                      child: IconButton(
                        tooltip: '${l.playerThemeColor} ${i + 1}',
                        style: IconButton.styleFrom(
                            minimumSize: const Size.square(48)),
                        onPressed: () => setState(() {
                          _index = i;
                          _draft = null;
                        }),
                        icon: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: rgb(i),
                                border: Border.all(
                                    color: AppTheme.colorsOf(context)
                                        .onSurfaceVariant)),
                            child: _index == i
                                ? Icon(Icons.check_rounded,
                                    color: rgb(i).computeLuminance() > .18
                                        ? Colors.black
                                        : Colors.white,
                                    size: 21)
                                : null),
                      )),
                Text(
                    '#${widget.colors[_index].toRadixString(16).padLeft(6, '0').toUpperCase()}',
                    style: AppTheme.secondoryTextStyleMedium.copyWith(
                        color: AppTheme.colorsOf(context).onSurfaceVariant)),
              ]),
          channel(l.playerThemeHue, hsl.hue, 360, hsl.withHue),
          channel(l.playerThemeSaturation, hsl.saturation * 100, 100,
              (v) => hsl.withSaturation(v / 100)),
          channel(l.playerThemeLightness, hsl.lightness * 100, 100,
              (v) => hsl.withLightness(v / 100)),
        ]),
      ),
    ]);
  }
}

class _ChannelTrack extends RoundedRectSliderTrackShape {
  const _ChannelTrack(this.colors);
  final List<Color> colors;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    double additionalActiveTrackHeight = 2,
  }) {
    final rect = getPreferredRect(
        parentBox: parentBox,
        offset: offset,
        sliderTheme: sliderTheme,
        isEnabled: isEnabled,
        isDiscrete: isDiscrete);
    final gradient = LinearGradient(
        colors: colors,
        begin: AlignmentDirectional.centerStart,
        end: AlignmentDirectional.centerEnd);
    context.canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        Paint()
          ..shader = gradient.createShader(rect, textDirection: textDirection));
  }
}
