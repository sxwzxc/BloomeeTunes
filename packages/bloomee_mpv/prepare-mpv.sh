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
  "$version-bloomee-dsp4-viper3-catalog1")
    : ;;
esac
if ! grep -Fq "extern const struct mp_user_filter_entry af_bloomee_dsp;" "$source_dir/filters/user_filters.c" ||
  ! grep -Fq "bloomee-dsp-library" "$source_dir/meson.options" ||
  ! grep -Fq "audio/filter/af_bloomee_dsp.c" "$source_dir/meson.build"; then
  git -C "$source_dir" apply "$patch"
fi
cp -- "$here/af_bloomee_dsp.c" "$here/../bloomee_dsp/include/bloomee_dsp.h" \
  "$source_dir/audio/filter/"
python_script="$here/inject_spectrum.py"
python_source="$source_dir"
# GitHub's MSYS2 shell usually inherits Windows Python, while a local MSYS2
# install may resolve python3 to POSIX Python. Pass the path format that the
# selected interpreter understands.
if command -v cygpath >/dev/null 2>&1 &&
  python3 -c 'import os; raise SystemExit(0 if os.name == "nt" else 1)' >/dev/null 2>&1; then
  python_script=$(cygpath -m "$python_script")
  python_source=$(cygpath -m "$python_source")
fi
python3 -I "$python_script" "$python_source"
printf '%s\n' "$source_dir"
