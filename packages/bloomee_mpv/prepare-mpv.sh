#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: bash $0 BUILD_DIRECTORY" >&2
  exit 2
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
mkdir -p -- "$1"
stage=$(cd -- "$1" && pwd)
version=0.42.0
source_archive="$stage/mpv-v$version.tar.gz"
source_dir="$stage/mpv-$version"

if [[ ! -f "$source_archive" ]]; then
  curl --fail --location --retry 2 --output "$source_archive.download" \
    "https://codeload.github.com/mpv-player/mpv/tar.gz/refs/tags/v$version"
  mv -- "$source_archive.download" "$source_archive"
fi
checksum=(sha256sum)
# macOS may resolve sha256sum to a system implementation rather than GNU coreutils.
if [[ $(uname -s) == Darwin ]] || ! command -v sha256sum >/dev/null 2>&1; then
  checksum=(shasum -a 256)
fi
printf '%s  %s\n' bcfebbfa2b65a6d88dc97ea18117831072373e38b5785a2afb874ed4df5070dd "$source_archive" | \
  "${checksum[@]}" -c >&2
if [[ ! -d "$source_dir" ]]; then
  tar -xf "$source_archive" -C "$stage"
fi
if [[ ! -d "$source_dir/.git" ]]; then
  git -C "$source_dir" init -q
fi

patch="$here/mpv-v$version.patch"
# Existing build directories can already contain the same patch with the old marker.
case "$(cat "$source_dir/MPV_VERSION")" in
  "$version-bloomee-dsp4"|"$version-bloomee-dsp4-viper2"|"$version-bloomee-dsp4-viper3")
    printf '%s\n' "$version-bloomee-dsp4-viper3-catalog1" > "$source_dir/MPV_VERSION" ;;
esac
if ! git -C "$source_dir" apply --reverse --check "$patch" 2>/dev/null; then
  git -C "$source_dir" apply "$patch"
fi
cp -- "$here/af_bloomee_dsp.c" "$here/../bloomee_dsp/include/bloomee_dsp.h" \
  "$source_dir/audio/filter/"
if command -v cygpath >/dev/null; then
  python3 -I "$(cygpath -m "$here/inject_spectrum.py")" "$(cygpath -m "$source_dir")"
else
  python3 -I "$here/inject_spectrum.py" "$source_dir"
fi
printf '%s\n' "$source_dir"
