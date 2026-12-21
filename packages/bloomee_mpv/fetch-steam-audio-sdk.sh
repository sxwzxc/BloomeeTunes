#!/usr/bin/env bash
set -euo pipefail

mkdir -p -- "${1:?Usage: fetch-steam-audio-sdk.sh SDK_DIRECTORY}"
out=$(cd -- "$1" && pwd)
version=4.8.1
archive="$out/steamaudio_$version.zip"
if [[ ! -f "$archive" ]]; then
  curl --fail --location --retry 3 --output "$archive.download" \
    "https://github.com/ValveSoftware/steam-audio/releases/download/v$version/steamaudio_$version.zip"
  mv -- "$archive.download" "$archive"
fi
checksum=(sha256sum)
# macOS may resolve sha256sum to a system implementation rather than GNU coreutils.
if [[ $(uname -s) == Darwin ]] || ! command -v sha256sum >/dev/null 2>&1; then
  checksum=(shasum -a 256)
fi
printf '%s  %s\n' 4a0aa5ec1176f38f0b0993a37c2259d9e86f27e22d5e24f83ec4c3cb9a1d5449 "$archive" | \
  "${checksum[@]}" -c >&2
if [[ ${2:-mobile} == windows ]]; then
  unzip -qo "$archive" -d "$out" \
    steamaudio/include/phonon.h steamaudio/include/phonon_version.h \
    steamaudio/lib/windows-x64/phonon.dll steamaudio/THIRDPARTY.md
else
  unzip -qo "$archive" -d "$out" \
  steamaudio/include/phonon.h steamaudio/include/phonon_version.h \
  steamaudio/lib/android-armv7/libphonon.so steamaudio/lib/android-armv8/libphonon.so \
  steamaudio/lib/android-x64/libphonon.so steamaudio/lib/ios/libphonon.a \
  steamaudio/THIRDPARTY.md
fi
printf '%s\n' "$out/steamaudio"
