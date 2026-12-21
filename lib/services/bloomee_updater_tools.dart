import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'package:Bloomee/core/constants/setting_keys.dart';
import 'package:Bloomee/core/utils/app_distribution.dart';
import 'package:Bloomee/services/db/db_provider.dart';
import 'package:Bloomee/services/db/dao/settings_dao.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

const _configuredRepository = String.fromEnvironment('BLOOMEE_RELEASE_REPOSITORY');
const _previewChannel = String.fromEnvironment('BLOOMEE_RELEASE_CHANNEL') == 'preview';
const _upstreamRepository = 'HemantKArya/BloomeeTunes';

String? get _releaseRepository {
  if (_configuredRepository.isEmpty) return Platform.isWindows ? null : _upstreamRepository;
  return RegExp(r'^[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+$').hasMatch(_configuredRepository) &&
      !_configuredRepository.endsWith('/.') && !_configuredRepository.endsWith('/..')
      ? _configuredRepository : null;
}

bool isUpdateAvailable(
    String currentVer, String currentBuild, String newVer, String newBuild,
    {bool checkBuild = true}) {
  // Normalize versions and builds and compare component-wise.
  List<int> parseVersion(String v) {
    v = v.replaceFirst(RegExp(r'^v'), '');
    final parts = v.split('.');
    return parts.map((p) {
      final m = RegExp(r'^(\d+)').firstMatch(p);
      return m != null ? int.parse(m.group(1)!) : 0;
    }).toList();
  }

  List<int> currentParts = parseVersion(currentVer);
  List<int> newParts = parseVersion(newVer);

  final maxLen = currentParts.length > newParts.length
      ? currentParts.length
      : newParts.length;
  for (int i = 0; i < maxLen; i++) {
    final cur = i < currentParts.length ? currentParts[i] : 0;
    final neu = i < newParts.length ? newParts[i] : 0;
    if (neu > cur) return true;
    if (neu < cur) return false;
  }

  if (checkBuild && !Platform.isLinux) {
    int parseBuild(String b) {
      try {
        final parsed = int.parse(b);
        return Platform.isAndroid && parsed > 1000 ? parsed % 1000 : parsed;
      } catch (_) {
        final m = RegExp(r'(\d+)').firstMatch(b);
        return m != null ? int.parse(m.group(1)!) : 0;
      }
    }

    final curBuild = parseBuild(currentBuild);
    final newBuildNum = parseBuild(newBuild);
    if (newBuildNum > curBuild) return true;
    if (newBuildNum < curBuild) return false;
  }

  return false;
}

Future<Map<String, dynamic>> sourceforgeUpdate(
    {Duration timeout = const Duration(seconds: 6)}) async {
  if (Platform.isWindows) throw StateError('Windows updates require a configured release repository');
  String platform = Platform.operatingSystem;
  if (platform != 'linux' && platform != 'android' && platform != 'win') {
    // normalize unknowns to win for SourceForge naming
    platform = 'win';
  }
  const url = 'https://sourceforge.net/projects/bloomee/best_release.json';
  final userAgent = {
    'win':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/129.0.0.0 Safari/537.36',
    'linux':
        'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/65.0.3868.146 Safari/537.36 OPR/54.0.4087.46',
    'android':
        'Mozilla/5.0 (Linux; Android 13;) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/112.0.0.0 Mobile Safari/537.36',
  };

  // Use a single known-working header set (desktop UA + accept + referer).
  final headers = {
    'user-agent': userAgent['win']!,
    'accept': 'application/json, text/javascript, */*; q=0.01',
    'referer': 'https://sourceforge.net',
  };
  PackageInfo packageInfo = await PackageInfo.fromPlatform();
  try {
    final response =
        await http.get(Uri.parse(url), headers: headers).timeout(timeout);
    log("SourceForge response status code: ${response.statusCode}",
        name: 'UpdaterTools');
    if (response.statusCode == 403) {
      try {
        final snippet = response.body.length > 200
            ? response.body.substring(0, 200)
            : response.body;
        log('SourceForge 403 response snippet: $snippet', name: 'UpdaterTools');
      } catch (_) {}
      throw Exception('SourceForge returned 403');
    }

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      // Prefer platform-specific release entry when available
      String platformKey = 'windows';
      if (Platform.isLinux) {
        platformKey = 'linux';
      } else if (Platform.isMacOS) {
        platformKey = 'mac';
      } else if (Platform.isAndroid) {
        platformKey = 'android';
      }

      Map? entry = (data['platform_releases'] is Map)
          ? (data['platform_releases'] as Map)[platformKey]
          : null;
      entry ??= data['release'];

      // extract url/filename from the chosen entry first, fall back to release
      final releaseUrl = (entry != null && entry['url'] != null)
          ? entry['url'] as String
          : (data['release']?['url'] ?? '');
      String filename = (entry != null && entry['filename'] != null)
          ? entry['filename'] as String
          : (data['release']?['filename'] ?? '');

      // decode percent-encoding and normalize
      try {
        filename = Uri.decodeFull(filename);
      } catch (_) {}
      String decodedUrl = releaseUrl;
      try {
        decodedUrl = Uri.decodeFull(releaseUrl);
      } catch (_) {}

      // try to find version/build in filename, then url
      final versionRegex = RegExp(r'v(\d+(?:\.\d+)*)');
      final buildRegex = RegExp(r'\+(\d+)');

      Match? versionMatch = versionRegex.firstMatch(filename);
      versionMatch ??= versionRegex.firstMatch(decodedUrl);
      Match? buildMatch = buildRegex.firstMatch(filename);
      buildMatch ??= buildRegex.firstMatch(decodedUrl);

      final version = versionMatch?.group(1) ?? '';
      final build = buildMatch?.group(1) ?? '';

      if (version.isEmpty || _httpsUrl(releaseUrl) == null) {
        throw const FormatException('SourceForge release is missing version or download');
      }
      return {
        'source': 'sourceforge',
        'newVer': version,
        'newBuild': build,
        'download_url': releaseUrl,
        'currVer': packageInfo.version,
        'currBuild': (int.tryParse(packageInfo.buildNumber) ?? 0) > 1000
            ? ((int.tryParse(packageInfo.buildNumber) ?? 0) % 1000).toString()
            : packageInfo.buildNumber,
        'results': isUpdateAvailable(
          packageInfo.version,
          packageInfo.buildNumber,
          version.isNotEmpty ? version : '0.0.0',
          build.isNotEmpty ? build : '0',
          checkBuild: platform == 'linux' ? false : true,
        ),
      };
    } else {
      throw Exception('SourceForge returned ${response.statusCode}');
    }
  } catch (e, st) {
    log('SourceForge update check failed: $e\n$st', name: 'UpdaterTools');
    rethrow;
  }
}

Future<Map<String, dynamic>> githubUpdate(
    {Duration timeout = const Duration(seconds: 6)}) async {
  final repository = _releaseRepository;
  if (repository == null || AppDistribution.updatesManagedExternally) {
    throw StateError('No GitHub release repository is available');
  }
  final releasesPage = Uri.https('github.com', '/$repository/releases');
  final url = Uri.https('api.github.com', '/repos/$repository/releases', {'per_page': '50'});
  PackageInfo packageInfo = await PackageInfo.fromPlatform();
  final response = await http.get(url, headers: {'accept': 'application/vnd.github+json'}).timeout(timeout);
  if (response.statusCode != 200) throw StateError('GitHub returned ${response.statusCode}');
  final data = jsonDecode(response.body);
  if (data is! List) throw const FormatException('Unexpected GitHub releases response');
  final tagPattern = RegExp(r'^v?(\d+(?:\.\d+){1,3})(?:\+(\d+))?$');
  ({String version, String build, Uri download, String? notes, bool preview})? latest;
  for (final release in data.whereType<Map<String, dynamic>>()) {
    if (release['draft'] != false || release['prerelease'] is! bool ||
        (!_previewChannel && release['prerelease'] == true)) continue;
    final tag = tagPattern.firstMatch(release['tag_name']?.toString() ?? '');
    if (tag == null) continue;
    final version = tag[1]!;
    final asset = _httpsUrl(extractUpUrl(release));
    if (Platform.isWindows && asset == null) continue;
    final build = tag[2] ?? (asset == null ? null
        : RegExp(r'\+(\d+)\.[a-z]+$', caseSensitive: false).firstMatch(asset.pathSegments.lastOrNull ?? '')?[1]) ?? '';
    if (latest == null || isUpdateAvailable(latest.version, latest.build, version, build)) {
      latest = (version: version, build: build,
          download: asset ?? _githubReleaseUrl(release['html_url'], repository) ?? releasesPage,
          notes: release['body'] is String ? release['body'] as String : null,
          preview: release['prerelease'] == true);
    }
  }
  if (latest == null) throw StateError('No compatible build on the configured release channel');
  return {
    'source': 'github', 'newVer': latest.version, 'newBuild': latest.build,
    'download_url': latest.download.toString(), 'releases_url': releasesPage.toString(),
    'currVer': packageInfo.version, 'currBuild': packageInfo.buildNumber,
    'release_notes': latest.notes,
    'prerelease': latest.preview,
    'results': isUpdateAvailable(packageInfo.version, packageInfo.buildNumber,
        latest.version, latest.build, checkBuild: latest.build.isNotEmpty),
  };
}

Future<Map<String, dynamic>>? _sessionCheck;
Future<Map<String, dynamic>>? _runningCheck;

/// The update check, run once per session and shared by every caller (the
/// startup dialog, the inbox, the "Check for updates" page). [force] asks
/// again, e.g. when the user opens that page.
Future<Map<String, dynamic>> getAppUpdates({bool force = false}) {
  if (_runningCheck case final running?) return running;
  if (!force && _sessionCheck != null) return _sessionCheck!;
  return _sessionCheck = _runningCheck = _checkForUpdates().whenComplete(() => _runningCheck = null);
}

/// Tries GitHub first, then SourceForge; returns a consistent map.
Future<Map<String, dynamic>> _checkForUpdates() async {
  // Try GitHub first, then SourceForge, produce an `updates` map and attach changelogs.
  Map<String, dynamic> updates;
  if (AppDistribution.updatesManagedExternally) {
    return _unavailable('store');
  } else if (Platform.isWindows && _releaseRepository == null) {
    return _unavailable('unconfigured');
  } else {
    try {
      updates = await githubUpdate();
    } catch (e) {
      if (Platform.isWindows || _configuredRepository.isNotEmpty) {
        log('Configured release check failed: $e', name: 'UpdaterTools');
        return _unavailable('none');
      }
      log('GitHub check failed, trying SourceForge: $e', name: 'UpdaterTools');
      try {
        updates = await sourceforgeUpdate();
      } catch (e2) {
        log('SourceForge check failed: $e2', name: 'UpdaterTools');
        // Final fallback: return structured failure map with current info
        try {
          final packageInfo = await PackageInfo.fromPlatform();
          updates = {
            'results': false,
            'error': 'Failed to check remote releases',
            'currVer': packageInfo.version,
            'currBuild': packageInfo.buildNumber,
            'source': 'none',
          };
        } catch (e3) {
          updates = {
            'results': false,
            'error':
                'Failed to check remote releases and failed to read local package info',
            'source': 'none',
          };
        }
      }
    }
  }

  try {
    // Contains the latest changelog read by the user. [eg. v2.11.6+171] (can be null)
    final readChangelogs = await SettingsDAO(DBProvider.db)
        .getSettingStr(SettingKeys.readChangelogs);
    final currVer = "v${updates['currVer']}";
    final newVer = "v${updates['newVer']}";

    log('Current version: $currVer, New version: $newVer, Read changelogs: $readChangelogs',
        name: 'UpdaterTools');

    if (updates['results'] != true && currVer == newVer &&
        (readChangelogs == null || readChangelogs != currVer)) {
      final changelogText = Platform.isWindows || _configuredRepository.isNotEmpty
          ? updates['release_notes'] : await fetchChangelog();
      updates['changelogs'] = changelogText;
    } else {
      updates['changelogs'] = null;
    }
  } catch (e, st) {
    log('Attaching changelog failed: $e\n$st', name: 'UpdaterTools');
    updates['changelogs'] = null;
  }

  // log('Update check completed: $updates', name: 'UpdaterTools');

  return updates;
}

Future<Map<String, dynamic>> _unavailable(String source) async {
  PackageInfo? package;
  try {
    package = await PackageInfo.fromPlatform();
  } catch (_) {}
  return {
    'source': source, 'results': false,
    if (package != null) 'currVer': package.version,
    if (package != null) 'currBuild': package.buildNumber,
  };
}

/// Fetch the project's CHANGELOG.md from the hosted GitHub Pages site.
/// Returns the changelog text on success, or null on any failure.
Future<String?> fetchChangelog(
    {Duration timeout = const Duration(seconds: 6)}) async {
  if (Platform.isWindows || AppDistribution.updatesManagedExternally) return null;
  const changelogUrl =
      'https://hemantkarya.github.io/BloomeeTunes/CHANGELOG.md';
  try {
    final response = await http.get(Uri.parse(changelogUrl)).timeout(timeout);
    if (response.statusCode == 200) {
      return response.body;
    } else {
      log('Changelog fetch returned status ${response.statusCode}',
          name: 'UpdaterTools');
      return null;
    }
  } catch (e, st) {
    log('Failed to fetch changelog: $e\n$st', name: 'UpdaterTools');
    return null;
  }
}

String? extractUpUrl(Map<String, dynamic> data) {
  final repository = _releaseRepository;
  final assets = data['assets'];
  if (repository == null || assets is! List) return null;
  for (final asset in assets.whereType<Map>()) {
    final url = _githubReleaseUrl(asset['browser_download_url'], repository);
    if (url == null || !url.pathSegments.contains('download')) continue;
    final filename = url.pathSegments.last.toLowerCase();
    if ((Platform.isWindows && filename.contains('windows') && filename.endsWith('.zip')) ||
        (Platform.isAndroid && filename.contains('android') && filename.endsWith('.apk'))) {
      return url.toString();
    }
  }
  return null;
}

Uri? _httpsUrl(Object? value) {
  if (value is! String) return null;
  final url = Uri.tryParse(value);
  return url != null && url.scheme == 'https' && url.host.isNotEmpty &&
      url.userInfo.isEmpty && !url.hasPort ? url : null;
}

Uri? _githubReleaseUrl(Object? value, String repository) {
  final url = _httpsUrl(value);
  return url != null && url.host == 'github.com' &&
      url.path.toLowerCase().startsWith('/${repository.toLowerCase()}/releases/') ? url : null;
}
