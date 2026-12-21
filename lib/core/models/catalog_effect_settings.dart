import 'package:equatable/equatable.dart';

class CatalogEffectSetting extends Equatable {
  final String id;
  final bool enabled;
  final List<double> values;

  const CatalogEffectSetting._(this.id, this.enabled, this.values);

  @override
  List<Object> get props => [id, enabled, values];
}

/// The active order and saved knob settings share one persisted value.
class CatalogEffectRack extends Equatable {
  static const maxEnabled = 8;
  static const _maxStored = 1024;
  static const _maxParameters = 64;
  static final _idPattern = RegExp(r'^(airwindows|daisysp)\.[a-z0-9]+$');
  static const empty = CatalogEffectRack._([]);

  final List<CatalogEffectSetting> _slots;
  const CatalogEffectRack._(this._slots);

  Iterable<CatalogEffectSetting> get active =>
      _slots.where((slot) => slot.enabled);

  CatalogEffectSetting operator [](String id) =>
      _slots.where((slot) => slot.id == id).firstOrNull ??
      CatalogEffectSetting._(id, false, const []);

  CatalogEffectRack update(String id, {bool? enabled, List<double>? values}) {
    if (id.length > 64 || !_idPattern.hasMatch(id)) return this;
    final old = this[id];
    final on = enabled ?? old.enabled;
    if (on && !old.enabled && active.length >= maxEnabled) return this;
    if (values != null && !_validValues(values)) return this;
    final slot = CatalogEffectSetting._(
        id, on, values == null ? old.values : List.unmodifiable(values));
    final next = _slots.toList();
    final index = next.indexWhere((entry) => entry.id == id);
    if (!on && slot.values.isEmpty) {
      if (index != -1) next.removeAt(index);
    } else if (on && !old.enabled) {
      // A newly enabled effect joins the end of the processing chain.
      if (index != -1) next.removeAt(index);
      if (next.length < _maxStored) next.add(slot);
    } else if (index != -1) {
      next[index] = slot;
    } else if (next.length < _maxStored) {
      next.add(slot);
    }
    return CatalogEffectRack._(List.unmodifiable(next));
  }

  /// Absent entries use their catalog defaults and are off.
  CatalogEffectRack resetLibrary(String libraryId) {
    final prefix = '$libraryId.';
    final remaining =
        _slots.where((slot) => !slot.id.startsWith(prefix)).toList();
    if (remaining.length == _slots.length) return this;
    return CatalogEffectRack._(List.unmodifiable(remaining));
  }

  CatalogEffectRack move(String id, int offset) {
    if (offset != -1 && offset != 1) return this;
    final indices = [
      for (var i = 0; i < _slots.length; i++)
        if (_slots[i].enabled) i,
    ];
    final index = indices.indexWhere((i) => _slots[i].id == id);
    final destination = index + offset;
    if (index < 0 || destination < 0 || destination >= indices.length) {
      return this;
    }
    final next = _slots.toList();
    next[indices[index]] = _slots[indices[destination]];
    next[indices[destination]] = _slots[indices[index]];
    return CatalogEffectRack._(List.unmodifiable(next));
  }

  static bool _validValues(List<double> values) =>
      values.length <= _maxParameters &&
      values.every((value) => value.isFinite && value >= 0 && value <= 1);

  static CatalogEffectRack fromJson(Object? json) {
    if (json is! List) return empty;
    var result = empty;
    final seen = <String>{};
    for (final entry in json.take(_maxStored)) {
      if (entry is! Map || entry['id'] is! String || entry['values'] is! List) {
        continue;
      }
      final id = entry['id'] as String;
      final values = entry['values'] as List;
      if (values.length > _maxParameters ||
          values.any((value) => value is! num)) {
        continue;
      }
      final params =
          values.cast<num>().map((value) => value.toDouble()).toList();
      if (!_validValues(params) || !seen.add(id)) continue;
      result = result.update(id,
          enabled:
              entry['enabled'] == true && result.active.length < maxEnabled,
          values: params);
    }
    return result;
  }

  List<Map<String, Object>> toJson() => [
        for (final slot in _slots)
          {'id': slot.id, 'enabled': slot.enabled, 'values': slot.values},
      ];

  String toNative() => active
      .map((slot) =>
          '${slot.id}=${slot.values.map((value) => value.toStringAsFixed(7)).join('/')}')
      .join(';');

  @override
  List<Object> get props => [_slots];
}
