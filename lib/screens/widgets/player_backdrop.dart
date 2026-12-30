import 'dart:io';

import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/mini_player/mini_player_cubit.dart';
import 'package:Bloomee/blocs/settings_cubit/cubit/settings_cubit.dart';
import 'package:Bloomee/core/models/player_theme.dart';
import 'package:Bloomee/core/theme/player_colors.dart';
import 'package:Bloomee/services/desktop_window.dart';
import 'package:Bloomee/services/player/player_wallpaper.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'player_flow.dart';
import 'package:Bloomee/utils/performance_probe.dart';

class PlayerBackdrop extends StatelessWidget {
  const PlayerBackdrop(
      {super.key,
      this.preview,
      this.wallpaperError,
      this.bloomAtCover = false,
      this.child});

  final bool bloomAtCover;

  final PlayerTheme? preview;
  final String? wallpaperError;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    PerformanceProbe.build(PerfEvent.playerBackdropBuild);
    final theme = preview ??
        context.select<SettingsCubit, PlayerTheme>((c) => c.state.playerTheme);
    final colors = PlayerColors.resolve(context, theme.tone);
    final playing = preview != null ||
        context.select(
            (MiniPlayerCubit c) => c.state.isPlaying && !c.state.isCompleted);
    final player = context.read<BloomeePlayerCubit>().bloomeePlayer;
    final wallpaper = theme.source == PlayerBackgroundSource.wallpaper;
    final inset = MediaQuery.paddingOf(context).top;
    return StreamBuilder<MediaItem?>(
      stream: player.mediaItem,
      initialData: player.mediaItem.valueOrNull,
      builder: (context, snapshot) {
        final item = snapshot.data;
        final art = player.currentTrackInfo.thumbnail;
        final matchSleeve = theme.activeMode == PlayerFlowMode.bloom &&
            item?.id == player.currentTrackInfo.id;
        final extras = item?.extras;
        String? url(String key) {
          final value = extras?[key];
          return value is String && value.isNotEmpty ? value : null;
        }

        return PlayerFlow(
          theme: theme,
          playing: playing,
          bloomAtCover: bloomAtCover,
          frames: preview == null && theme.activeMode == PlayerFlowMode.obsidian
              ? context.read<BloomeePlayerCubit>().visualizerFrames
              : null,
          imageUrl: item == null
              ? art.urlHigh ?? art.url
              : (matchSleeve ? art.urlHigh : null) ??
                  item.artUri?.toString() ??
                  url('thumbnailUrlHigh') ??
                  url('thumbnailUrl') ??
                  '',
          fallbackUrl: item == null
              ? art.urlLow ?? art.url
              : url('thumbnailUrlLow') ?? url('thumbnailUrl'),
          overlays: [
            if (wallpaper && theme.wallpaperId != 0)
              _Wallpaper(
                  key: ValueKey(theme.wallpaperId),
                  id: theme.wallpaperId,
                  colors: colors,
                  errorLabel: wallpaperError),
            if (preview == null &&
                colors.light &&
                DesktopWindow.isCustomFrame &&
                inset > 0)
              Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: inset,
                  child: const ColoredBox(color: Color(0x990B0D24))),
          ],
          child: child,
        );
      },
    );
  }
}

class _Wallpaper extends StatefulWidget {
  const _Wallpaper(
      {super.key, required this.id, required this.colors, this.errorLabel});
  final int id;
  final PlayerColors colors;
  final String? errorLabel;

  @override
  State<_Wallpaper> createState() => _WallpaperState();
}

class _WallpaperState extends State<_Wallpaper> {
  late final Future<File> _file = PlayerWallpaper.file(widget.id);

  Widget _error() => widget.errorLabel == null
      ? const SizedBox.shrink()
      : Center(
          child: Icon(Icons.broken_image_outlined,
              color: widget.colors.ink,
              semanticLabel: widget.errorLabel,
              size: 32));

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File>(
      future: _file,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _error();
        if (!snapshot.hasData) return const SizedBox.shrink();
        return Image.file(
          snapshot.requireData,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          frameBuilder: (_, child, frame, __) => frame == null
              ? const SizedBox.shrink()
              : Stack(fit: StackFit.expand, children: [
                  child,
                  ColoredBox(color: widget.colors.wallpaperScrim)
                ]),
          errorBuilder: (_, __, ___) => _error(),
        );
      },
    );
  }
}
