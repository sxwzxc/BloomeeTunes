import 'dart:async';
import 'dart:io';

import 'package:Bloomee/blocs/lyrics/lyrics_cubit.dart';
import 'package:Bloomee/blocs/media_player/bloomee_player_cubit.dart';
import 'package:Bloomee/blocs/visualizer/visualizer_cubit.dart';
import 'package:Bloomee/core/models/visualizer_frame.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/desktop_surfaces.dart';
import 'package:Bloomee/utils/lyrics_timing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'visualizer/visualizer_motion.dart';
import 'visualizer/visualizer_painter.dart';

class DesktopSurfaceHost extends StatefulWidget {
  const DesktopSurfaceHost({super.key, required this.child});
  final Widget child;

  @override
  State<DesktopSurfaceHost> createState() => _DesktopSurfaceHostState();
}

class _DesktopSurfaceHostState extends State<DesktopSurfaceHost> {
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _motion = VisualizerMotion();
  final _clock = Stopwatch();
  StreamSubscription<VisualizerFrame>? _spectrum;
  StreamSubscription<Duration>? _position;
  Timer? _stage;
  Timer? _schedule;
  VisualizerFrame? _latest;
  List<Object>? _sent;
  bool _sending = false;
  bool _sendAgain = false;
  bool _spectrumBusy = false;
  bool get _windows => !kIsWeb && Platform.isWindows;

  @override
  void initState() {
    super.initState();
    if (!_windows) return;
    DesktopSurfaces.visible.addListener(_listen);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(DesktopSurfaces.attach(SettingsDAO(DBProvider.db)));
    });
  }

  void _listen() {
    final windows = DesktopSurfaces.visible.value;
    final player = context.read<BloomeePlayerCubit>();
    if (windows.isNotEmpty && _subscriptions.isEmpty) {
      _subscriptions.addAll([
        player.bloomeePlayer.mediaItem.listen((_) => _scheduleContent()),
        player.playingStream.listen((_) => _scheduleContent()),
        context.read<LyricsCubit>().stream.listen((_) => _scheduleContent()),
        context.read<VisualizerCubit>().stream.listen((_) {
          _scheduleContent();
          _ensureStageTick();
        }),
      ]);
    } else if (windows.isEmpty) {
      for (final subscription in _subscriptions) unawaited(subscription.cancel());
      _subscriptions.clear();
    }
    if (windows.any((name) => name != 'mini')) {
      _position ??= player.positionStream.listen((_) => _scheduleContent());
    } else {
      unawaited(_position?.cancel());
      _position = null;
    }
    if (windows.contains('stage') && _spectrum == null) {
      _spectrum = player.visualizerFrames.listen((frame) {
        _latest = frame;
        if (frame.state == SignalState.live || _motion.moving) _ensureStageTick();
      });
      _ensureStageTick();
    } else if (!windows.contains('stage')) {
      unawaited(_spectrum?.cancel());
      _spectrum = null;
      _stage?.cancel();
      _stage = null;
      _latest = null;
      _motion.clear();
      _clock.stop();
    }
    _sent = null;
    _scheduleContent();
  }

  void _ensureStageTick() {
    if (_spectrum == null || _stage != null) return;
    _clock..reset()..start();
    _stage = Timer.periodic(const Duration(milliseconds: 50), (_) => _drawStage());
  }

  void _scheduleContent() {
    if (DesktopSurfaces.visible.value.isEmpty) {
      _schedule?.cancel();
      _schedule = null;
      return;
    }
    _schedule ??= Timer(const Duration(milliseconds: 40), () {
      _schedule = null;
      if (mounted) unawaited(_sendContent());
    });
  }

  Future<void> _drawStage() async {
    if (!mounted || _stage == null) return;
    final elapsed = (_clock.elapsedMicroseconds / 1000000).clamp(0.0, .2);
    _clock.reset();
    final visualizer = context.read<VisualizerCubit>().state;
    final profile = visualizer.forDisplay(VisualSurface.stage);
    _motion.intensity = visualizer.intensity;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final frame = _latest;
    _latest = null;
    _motion.advance(elapsed, profile);
    if (frame != null) _motion.accept(frame, profile, reduced: reduced);
    if (_spectrumBusy) return;
    _spectrumBusy = true;
    if (!_motion.moving && _latest == null) {
      _stage?.cancel();
      _stage = null;
      _clock.stop();
    }
    try {
      final color = VisualInks.forPalette(profile.params.palette, null).mid.toARGB32() & 0xffffff;
      await DesktopSurfaces.spectrum([
        for (var i = 0; i < VisualizerFrame.bands; i++)
          _motion.bars[i * profile.params.bands ~/ VisualizerFrame.bands],
      ], color);
    } catch (error) {
      debugPrint('Could not update desktop visualizer: $error');
    } finally {
      _spectrumBusy = false;
    }
  }

  Future<void> _sendContent() async {
    if (DesktopSurfaces.visible.value.isEmpty) return;
    if (_sending) {
      _sendAgain = true;
      return;
    }
    final labels = AppLocalizations.of(context)!;
    final player = context.read<BloomeePlayerCubit>();
    final item = player.bloomeePlayer.mediaItem.valueOrNull;
    final lyrics = context.read<LyricsCubit>().state;
    final profile = context.read<VisualizerCubit>().state[VisualSurface.stage];
    var active = '';
    var next = '';
    if (lyrics is LyricsLoaded && lyrics.track.id == item?.id) {
      final lines = lyrics.lyrics.parsedLyrics?.lyrics ?? const [];
      if (lines.isNotEmpty) {
        final position = player.position + Duration(milliseconds: lyrics.lyrics.offset ?? 0);
        final index = lyricIndexAt(lines, position);
        if (index >= 0) active = lines[index].text;
        if (index + 1 < lines.length) next = lines[index + 1].text;
      } else {
        active = lyrics.lyrics.lyricsPlain.trim();
      }
    }
    String bounded(String value) => String.fromCharCodes(value.runes.take(500));
    final fields = <Object>[
      bounded(item?.title ?? labels.trayNothingPlaying), bounded(item?.artist ?? ''),
      bounded(active), bounded(next), player.playing,
      labels.trayPrevious, labels.trayPlay, labels.trayPause, labels.trayNext,
      profile.showLyrics ? bounded(active) : '',
    ];
    if (listEquals(_sent, fields)) return;
    _sending = true;
    try {
      await DesktopSurfaces.content(fields);
      _sent = fields;
    } catch (error) {
      debugPrint('Could not update desktop surface: $error');
    } finally {
      _sending = false;
      if (mounted && _sendAgain) {
        _sendAgain = false;
        _scheduleContent();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_windows) _scheduleContent();
  }

  @override
  void dispose() {
    if (_windows) DesktopSurfaces.visible.removeListener(_listen);
    for (final subscription in _subscriptions) unawaited(subscription.cancel());
    unawaited(_spectrum?.cancel());
    unawaited(_position?.cancel());
    _stage?.cancel();
    _schedule?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
