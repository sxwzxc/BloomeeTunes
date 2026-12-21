#!/usr/bin/env bash
set -euo pipefail

if [[ ${MSYSTEM:-} != UCRT64 || $# -ne 1 ]]; then
  echo "Usage (MSYS2 UCRT64): bash $0 BUILD_DIRECTORY" >&2
  exit 2
fi

here=$(cd -- "$(dirname -- "$0")" && pwd)
dsp=$(cd -- "$here/../bloomee_dsp" && pwd)
mkdir -p -- "$1"
stage=$(cd -- "$1" && pwd)
rust_target=x86_64-pc-windows-gnu
rust_output="$stage/rust/$rust_target/release"
source_dir=$(bash "$here/prepare-mpv.sh" "$stage")
steam_args=()
steam_dll=
if [[ -n ${BLOOMEE_STEAM_AUDIO_SDK_DIR:-} ]]; then
  steam_sdk=$(cygpath -au "$BLOOMEE_STEAM_AUDIO_SDK_DIR")
  steam_dll="$steam_sdk/lib/windows-x64/phonon.dll"
  test -f "$steam_dll"
  test -f "$steam_sdk/include/phonon.h"
  test -f "$steam_sdk/include/phonon_version.h"
  if [[ -f "$stage/mpv-build/build.ninja" ]] &&
    ! grep -Fq -- '-steam-audio1' "$source_dir/common/version.c"; then
    echo 'Use a fresh build directory when enabling Steam Audio.' >&2
    exit 2
  fi
  python3 "$(cygpath -m "$here/prepare_steam_audio.py")" \
    "$(cygpath -m "$source_dir")" "$(cygpath -m "$steam_sdk/include")"
  steam_args+=("-Dbloomee-steam-audio-library=$(cygpath -m "$steam_dll")")
elif grep -Fq -- '-steam-audio1' "$source_dir/common/version.c"; then
  echo 'Set BLOOMEE_STEAM_AUDIO_SDK_DIR or use a separate build directory.' >&2
  exit 2
fi

cargo build --manifest-path "$(cygpath -m "$dsp/Cargo.toml")" --locked --release \
  --target "$rust_target" --target-dir "$(cygpath -m "$stage/rust")"

if [[ ! -f "$stage/mpv-build/build.ninja" ]]; then
  meson setup "$stage/mpv-build" "$source_dir" --buildtype=release \
    -Dlibmpv=true -Dcplayer=false -Dbuild-date=false -Dmanpage-build=disabled \
    -Dlua=disabled -Dgl=disabled -Dvulkan=disabled -Dwasapi=enabled \
    "-Dbloomee-dsp-library=$(cygpath -m "$rust_output/libbloomee_dsp.dll.a")" \
    "${steam_args[@]}"
elif [[ -n "$steam_dll" ]]; then
  meson configure "$stage/mpv-build" "${steam_args[@]}"
fi
meson compile -C "$stage/mpv-build"

runtime="$stage/runtime"
mkdir -p -- "$runtime"
declare -A copied=()
system32=$(cygpath -au "${SystemRoot:-C:/Windows}/System32")
stage_dll() {
  local path=$1 name dep
  name=$(basename -- "$path")
  [[ ! ${copied[${name,,}]+present} ]] || return 0
  copied[${name,,}]=1
  cp -- "$path" "$runtime/$name"
  while IFS= read -r dep; do
    if [[ -n "$steam_dll" && ${dep,,} == phonon.dll ]]; then
      stage_dll "$steam_dll"
    elif [[ -f "$rust_output/$dep" ]]; then
      stage_dll "$rust_output/$dep"
    elif [[ -f "/ucrt64/bin/$dep" ]]; then
      stage_dll "/ucrt64/bin/$dep"
    elif [[ ${dep,,} != api-ms-win-* && ${dep,,} != ext-ms-win-* && ! -f "$system32/$dep" ]]; then
      printf 'Unresolved Windows dependency: %s requires %s\n' "$name" "$dep" >&2
      return 1
    fi
  done < <(objdump -p "$path" | awk '/DLL Name:/ { print $3 }')
}

stage_dll "$stage/mpv-build/libmpv-2.dll"
if [[ -n "$steam_dll" ]]; then
  stage_dll "$steam_dll"
  cp -- "$steam_sdk/THIRDPARTY.md" "$runtime/steam-audio-THIRDPARTY.md"
fi
cp -- "$source_dir/LICENSE.GPL" "$runtime/mpv-LICENSE.GPL"
cp -- "$dsp/THIRD_PARTY.md" "$runtime/bloomee-dsp-THIRD_PARTY.md"
cp -- "$dsp/native/catalog/vendor/"{AIRWINDOWS,DAISYSP}-LICENSE.txt "$runtime/"
{
  cat "$source_dir/MPV_VERSION"
  rustc -V
  pacman -Q | grep '^mingw-w64-ucrt-x86_64-'
} > "$runtime/build-versions.txt"
(cd -- "$runtime" && sha256sum -- *.dll > SHA256SUMS)
printf 'Windows x64 runtime: %s\n' "$(cygpath -m "$runtime")"
