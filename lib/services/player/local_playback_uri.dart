import 'dart:io';

import 'package:Bloomee/plugins/utils/media_id.dart';

bool isLocalPlaybackUri(Uri uri, {bool? ios}) {
  // Playlist/shortcut files are not audio and may point to network streams.
  const playlists = {
    '.m3u', '.m3u8', '.cue', '.pls', '.asx', '.xspf', '.strm', '.url', '.lnk'
  };
  final name = uri.pathSegments.lastOrNull?.toLowerCase() ?? '';
  if (playlists.any(name.endsWith)) return false;
  if (uri.isScheme('file')) {
    return uri.host.isEmpty &&
        uri.path.startsWith('/') &&
        !uri.path.startsWith('//') &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }
  if (Platform.isAndroid && uri.isScheme('content')) return uri.host.isNotEmpty;
  return (ios ?? Platform.isIOS) &&
      uri.isScheme(IosMusicReference.scheme) &&
      uri.host.isNotEmpty;
}
