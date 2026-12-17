#!/usr/bin/env bash
set -euo pipefail

here=$(cd -- "$(dirname -- "$0")" && pwd)
mkdir -p -- "${1:?Usage: build-linux.sh BUILD_DIRECTORY}"
out=$(cd -- "$1" && pwd)
archive="$out/mpv-v0.36.0.tar.gz"
curl -fsSL --retry 3 -o "$archive" https://codeload.github.com/mpv-player/mpv/tar.gz/refs/tags/v0.36.0
printf '%s  %s\n' 29abc44f8ebee013bb2f9fe14d80b30db19b534c679056e4851ceadf5a5e8bf6 "$archive" | sha256sum -c
tar -xf "$archive" -C "$out"
cargo build --locked --release --lib \
  --manifest-path "$here/../bloomee_dsp/Cargo.toml" --target-dir "$out/rust"
source="$out/mpv-0.36.0"
python3 "$here/inject_legacy_filter.py" meson "$source" "$out/rust/release/libbloomee_dsp.a"
meson setup "$out/build" "$source" --buildtype=release --auto-features=disabled \
  -Dcplayer=false -Dlibmpv=true -Dlua=disabled -Dalsa=enabled -Dpulse=enabled \
  -Dbuild-date=false -Dgl=disabled -Dstdatomic=enabled
meson compile -C "$out/build"
mkdir -p -- "$out/runtime"
cp -L -- "$out/build/libmpv.so.2" "$out/runtime/libmpv.so.2"
cp -- "$out/rust/release/libbloomee_dsp.so" "$out/runtime/libbloomee_dsp.so"
cp -- "$source/LICENSE.GPL" "$out/runtime/mpv-LICENSE.GPL"
(cd "$out/runtime" && sha256sum libmpv.so.2 > SHA256SUMS)
