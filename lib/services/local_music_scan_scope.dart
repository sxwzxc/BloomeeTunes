import 'package:path/path.dart' as p;

/// A folder rule applies to that folder and its descendants, not to siblings
/// which happen to share its name prefix.
class LocalMusicScanScope {
  LocalMusicScanScope({
    required Iterable<String> included,
    required Iterable<String> excluded,
    p.Context? paths,
  })  : _paths = paths ?? p.context,
        included = included.toList(growable: false),
        excluded = excluded.toList(growable: false);

  final p.Context _paths;
  final List<String> included;
  final List<String> excluded;

  bool get hasRules => included.isNotEmpty || excluded.isNotEmpty;

  bool _contains(String folder, String path) =>
      _paths.equals(folder, path) || _paths.isWithin(folder, path);

  bool isExcluded(String path) =>
      excluded.any((folder) => _contains(folder, path));

  bool includesFile(String path) =>
      !isExcluded(path) &&
      (included.isEmpty || included.any((folder) => _contains(folder, path)));
}
