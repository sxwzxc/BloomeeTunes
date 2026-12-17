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

cargo build --manifest-path "$(cygpath -m "$dsp/Cargo.toml")" --locked --release \
  --target "$rust_target" --target-dir "$(cygpath -m "$stage/rust")"

if [[ ! -f "$stage/mpv-build/build.ninja" ]]; then
  meson setup "$stage/mpv-build" "$source_dir" --buildtype=release \
    -Dlibmpv=true -Dcplayer=false -Dbuild-date=false -Dmanpage-build=disabled \
    -Dlua=disabled -Dgl=disabled -Dvulkan=disabled -Dwasapi=enabled \
    "-Dbloomee-dsp-library=$(cygpath -m "$rust_output/libbloomee_dsp.dll.a")"
fi
meson compile -C "$stage/mpv-build"

runtime="$stage/runtime"
mkdir -p -- "$runtime"
declare -A copied=()
stage_dll() {
  local path=$1 name dep
  name=$(basename -- "$path")
  [[ ! ${copied[${name,,}]+present} ]] || return 0
  copied[${name,,}]=1
  cp -- "$path" "$runtime/$name"
  while IFS= read -r dep; do
    if [[ -f "$rust_output/$dep" ]]; then
      stage_dll "$rust_output/$dep"
    elif [[ -f "/ucrt64/bin/$dep" ]]; then
      stage_dll "/ucrt64/bin/$dep"
    fi
  done < <(objdump -p "$path" | awk '/DLL Name:/ { print $3 }')
}

stage_dll "$stage/mpv-build/libmpv-2.dll"
cp -- "$source_dir/LICENSE.GPL" "$runtime/mpv-LICENSE.GPL"
cp -- "$dsp/THIRD_PARTY.md" "$runtime/bloomee-dsp-THIRD_PARTY.md"
{
  cat "$source_dir/MPV_VERSION"
  rustc -V
  pacman -Q | grep '^mingw-w64-ucrt-x86_64-'
} > "$runtime/build-versions.txt"
(cd -- "$runtime" && sha256sum -- *.dll > SHA256SUMS)
printf 'Windows x64 runtime: %s\n' "$(cygpath -m "$runtime")"
