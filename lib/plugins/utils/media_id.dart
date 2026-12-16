/// Media ID utilities — THE single source of truth for ID format operations.
///
/// Every linkable object from a plugin has a composite ID:
///   `"{pluginId}::{localId}"`
///
/// Stamped in Rust before crossing FFI. Parsed here in Dart.
/// No other file in the codebase should construct or destructure this format.
library media_id;

import 'dart:convert' show utf8;
import 'package:crypto/crypto.dart' show sha256;

/// The separator between pluginId and localId in a media ID.
const String kMediaIdSeparator = '::';

/// Result of parsing a composite media ID.
class MediaIdParts {
  /// The plugin that owns this object.
  final String pluginId;

  /// The plugin-local identifier.
  final String localId;

  const MediaIdParts({required this.pluginId, required this.localId});

  @override
  String toString() => '$pluginId$kMediaIdSeparator$localId';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaIdParts &&
          pluginId == other.pluginId &&
          localId == other.localId;

  @override
  int get hashCode => pluginId.hashCode ^ localId.hashCode;
}

/// Try to parse a composite media ID.
///
/// Returns `null` if [id] does not contain the separator `::`.
/// This is the "safe" variant — use [parseMediaId] when you expect a valid ID.
MediaIdParts? tryParseMediaId(String id) {
  final idx = id.indexOf(kMediaIdSeparator);
  if (idx == -1) return null;
  return MediaIdParts(
    pluginId: id.substring(0, idx),
    localId: id.substring(idx + kMediaIdSeparator.length),
  );
}

/// Parse a composite media ID, throwing [FormatException] if invalid.
///
/// Use this when you are certain the ID should be stamped (e.g., from DB
/// where we only store stamped IDs). For user-facing flows where failure
/// is possible, prefer [tryParseMediaId].
MediaIdParts parseMediaId(String id) {
  final parts = tryParseMediaId(id);
  if (parts == null) {
    throw FormatException(
      'Malformed media ID — expected "pluginId${kMediaIdSeparator}localId", '
      'got: "$id"',
    );
  }
  return parts;
}

/// Build a composite media ID from its parts.
///
/// This should only be called by infrastructure code (e.g., Rust bridge
/// stamping). Normal app code should never need to construct IDs manually.
String buildMediaId(String pluginId, String localId) =>
    '$pluginId$kMediaIdSeparator$localId';

/// Extract the plugin ID from a composite media ID.
///
/// Returns `null` if the ID is not properly formatted.
String? pluginIdOf(String id) => tryParseMediaId(id)?.pluginId;

/// Extract the local ID from a composite media ID.
///
/// Returns `null` if the ID is not properly formatted.
String? localIdOf(String id) => tryParseMediaId(id)?.localId;

/// Check whether an ID is a properly stamped composite media ID.
bool isStampedId(String id) => id.contains(kMediaIdSeparator);

// ── Local music ─────────────────────────────────────────────────────────────

/// The pseudo-plugin ID used for locally scanned audio files.
const String kLocalPluginId = 'local';

/// Returns `true` if [id] belongs to a locally scanned track.
bool isLocalMediaId(String id) => pluginIdOf(id) == kLocalPluginId;

/// Build a deterministic media ID for a local file.
///
/// Uses SHA-256 of the absolute path so IDs are safe, stable, and unique.
String buildLocalMediaId(String absoluteFilePath) {
  final hash = sha256.convert(utf8.encode(absoluteFilePath)).toString();
  return buildMediaId(kLocalPluginId, hash);
}

/// Build a deterministic media ID for an Android MediaStore audio asset.
///
/// Uses the stable MediaStore row ID (not the file path, which may be a
/// temporary cache path on Android 10).
String buildMobileLocalMediaId(String assetId) =>
    buildMediaId(kLocalPluginId, assetId);

enum IosMusicKind { managed, folder, system }

/// Persisted in TrackDB.mediaId; no sandbox path or bookmark is serialized.
class IosMusicReference {
  static const scheme = 'bloomee-ios';
  final IosMusicKind kind;
  final List<String> path;

  const IosMusicReference(this.kind, this.path);

  Uri get uri => Uri(scheme: scheme, host: kind.name, pathSegments: path);
  String get mediaId => buildMediaId(kLocalPluginId, uri.toString());
  String get source => kind == IosMusicKind.folder ? path.first : kind.name;
  bool get isExternal => kind != IosMusicKind.managed;

  static IosMusicReference? fromMediaId(String id) {
    final parts = tryParseMediaId(id);
    if (parts?.pluginId != kLocalPluginId) return null;
    final uri = Uri.tryParse(parts!.localId);
    if (uri?.scheme != scheme) return null;
    final path = uri!.pathSegments;
    if (uri.hasQuery ||
        uri.hasFragment ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        path.any((part) =>
            part.isEmpty ||
            part == '.' ||
            part == '..' ||
            part.contains('/') ||
            part.contains('\u0000'))) {
      return null;
    }
    return switch (uri.host) {
      'managed'
          when path.length == 2 &&
              RegExp(r'^[0-9a-f]{64}$').hasMatch(path.first) =>
        IosMusicReference(IosMusicKind.managed, path),
      'folder' when path.length >= 2 =>
        IosMusicReference(IosMusicKind.folder, path),
      'system' when path.length == 1 && RegExp(r'^\d+$').hasMatch(path.first) =>
        IosMusicReference(IosMusicKind.system, path),
      _ => null,
    };
  }
}
