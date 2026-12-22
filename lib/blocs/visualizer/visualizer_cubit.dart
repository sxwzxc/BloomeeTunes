import 'dart:async';
import 'dart:developer';

import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/models/visualizer_settings.dart';
import 'package:Bloomee/repository/bloomee/settings_repository.dart';
import 'package:bloc/bloc.dart';

class VisualizerCubit extends Cubit<VisualizerSettings> {
  VisualizerCubit(this._settings) : super(VisualizerSettings.defaults) {
    _ready = _load();
  }

  final SettingsRepository? _settings;
  late final Future<void> _ready;
  final _edited = <VisualSurface>{};
  bool _paletteEdited = false;
  bool _intensityEdited = false;
  Timer? _timer;
  Future<void> _write = Future.value();

  Future<void> _load() async {
    if (_settings == null) return;
    try {
      final raw = await _settings.getSettingStr(SettingKeys.visualizer);
      if (isClosed) return;
      var restored = VisualizerSettings.fromJson(raw);
      for (final surface in _edited) {
        restored = restored.update(surface, state[surface]);
      }
      if (_intensityEdited) restored = restored.withIntensity(state.intensity);
      if (_paletteEdited) {
        restored = restored.withCosmicPalette(state.cosmicPalette);
      }
      emit(restored);
    } catch (error) {
      log('Could not load visualizer preferences',
          error: error, name: 'VisualizerCubit');
    }
  }

  void update(VisualSurface surface, VisualizerProfile profile) {
    _edited.add(surface);
    _save(state.update(surface, profile));
  }

  void setIntensity(int value) {
    _intensityEdited = true;
    _save(state.withIntensity(value));
  }

  void setCosmicPalette(VisualPalette? value) {
    _paletteEdited = true;
    _save(state.withCosmicPalette(value));
  }

  void _save(VisualizerSettings next) {
    emit(next);
    if (_settings == null) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 180), flush);
  }

  Future<void> flush() {
    if (_timer == null) return _write;
    _timer?.cancel();
    _timer = null;
    return _write = _write.then((_) async {
      await _ready;
      final snapshot = state;
      try {
        await _settings?.putSettingStr(
            SettingKeys.visualizer, snapshot.toJson());
      } catch (error) {
        log('Could not save visualizer preferences',
            error: error, name: 'VisualizerCubit');
        if (!isClosed && state == snapshot) emit(snapshot.failed());
      }
    });
  }

  Future<void> reload() async {
    await flush();
    if (isClosed) return;
    _edited.clear();
    _intensityEdited = _paletteEdited = false;
    await _load();
  }

  @override
  Future<void> close() async {
    if (_settings != null) await flush();
    return super.close();
  }
}
