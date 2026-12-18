import 'dart:convert';

import 'package:flutter/services.dart';

enum EffectLibrary {
  daisysp('DaisySP'),
  airwindows('Airwindows');

  final String label;
  const EffectLibrary(this.label);
}

typedef EffectParameter = ({String label, double initial});

class CatalogEffect {
  final String id;
  final String name;
  final String? chineseName;
  final EffectLibrary library;
  final String category;
  final String summary;
  final List<EffectParameter> parameters;

  CatalogEffect(
      {required this.id,
      required this.name,
      this.chineseName,
      required this.library,
      required this.category,
      required this.summary,
      required this.parameters});

  String displayName(bool chinese) => chinese ? chineseName ?? name : name;

  String categoryLabel(bool chinese) =>
      chinese ? _chineseCategories[category] ?? category : category;

  late final _searchIndex = [
    id,
    name,
    chineseName ?? '',
    summary,
    category,
    library.label,
    categoryLabel(true),
    ...parameters.map((param) => param.label),
  ].map(normalize).join('\n');

  bool matches(String query) =>
      _searchIndex.contains(normalize(query)) ||
      query
          .trim()
          .split(_spaces)
          .every((word) => _searchIndex.contains(normalize(word)));

  static final _spaces = RegExp(r'\s+');
  static final _separators = RegExp(r'[\s_-]+');

  static String normalize(String text) =>
      text.trim().toLowerCase().replaceAll(_separators, '');

  static const asset = 'assets/audio/effect_catalog.json';
  static Future<List<CatalogEffect>>? _catalog;
  static Future<List<CatalogEffect>> load() => _catalog ??= _load();

  static Future<List<CatalogEffect>> _load() async {
    try {
      final data = jsonDecode(await rootBundle.loadString(asset)) as List;
      return List.unmodifiable(data.map((raw) {
        final entry = raw as Map<String, dynamic>;
        final id = entry['id'] as String;
        return CatalogEffect(
          id: id,
          name: entry['name'] as String,
          chineseName: entry['nameZh'] as String?,
          library: EffectLibrary.values.byName(id.split('.').first),
          category: entry['category'] as String,
          summary: entry['summary'] as String,
          parameters:
              List.unmodifiable((entry['parameters'] as List).map((raw) {
            final param = raw as Map<String, dynamic>;
            return (
              label: param['label'] as String,
              initial: (param['default'] as num).toDouble()
            );
          })),
        );
      }));
    } catch (_) {
      _catalog = null;
      rethrow;
    }
  }
}

const _chineseCategories = {
  'Ambience': '\u5ef6\u8fdf\u4e0e\u6c1b\u56f4',
  'Amp Sims': '\u653e\u5927\u5668\u6a21\u62df',
  'Bass': '\u4f4e\u97f3',
  'Biquads': '\u4e8c\u9636\u6ee4\u6ce2',
  'Brightness': '\u9ad8\u9891',
  'Clipping': '\u524a\u6ce2',
  'Consoles': '\u8c03\u97f3\u53f0',
  'Distortion': '\u5931\u771f',
  'Dithers': '\u6296\u52a8\u91cf\u5316',
  'Dynamics': '\u52a8\u6001\u5904\u7406',
  'Effects': '\u7279\u6b8a\u97f3\u6548',
  'Filter': '\u6ee4\u6ce2\u4e0e\u5747\u8861',
  'Lo-Fi': '\u4f4e\u4fdd\u771f',
  'Modulation': '\u8c03\u5236',
  'Noise': '\u566a\u58f0',
  'Other': '\u5176\u4ed6',
  'Reverb': '\u6df7\u54cd',
  'Sampling': '\u91c7\u6837',
  'Saturation': '\u9971\u548c',
  'Stereo': '\u7acb\u4f53\u58f0',
  'Subtlety': '\u7ec6\u5fae\u97f3\u67d3',
  'Tape': '\u78c1\u5e26',
  'Tone Color': '\u97f3\u8272',
  'Utility': '\u5b9e\u7528\u5de5\u5177',
  'XYZ Filters': 'XYZ \u6ee4\u6ce2',
};
