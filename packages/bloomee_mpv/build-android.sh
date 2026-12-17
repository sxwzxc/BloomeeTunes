#!/usr/bin/env bash
set -euo pipefail

here=$(cd -- "$(dirname -- "$0")" && pwd)
mkdir -p -- "${1:?Usage: build-android.sh BUILD_DIRECTORY ABI}"
out=$(cd -- "$1" && pwd)
abi=${2:?Missing ABI}
case "$abi" in
  arm64-v8a) arch=arm64; target=aarch64-linux-android; clang="$target"; md5=6f4af754ae94da8cbb24655fd66c07ed ;;
  armeabi-v7a) arch=armv7l; target=armv7-linux-androideabi; clang=armv7a-linux-androideabi; md5=d8d1ba181d3d6ecb341e1e8d87506e17 ;;
  x86_64) arch=x86_64; target=x86_64-linux-android; clang="$target"; md5=43ed7b0e6bdaa1a6ed2c1eee01f5e44a ;;
  *) echo "Unsupported APK ABI: $abi" >&2; exit 2 ;;
esac
sdk=${ANDROID_HOME:?Set ANDROID_HOME}
ndk="$sdk/ndk/27.1.12297006/toolchains/llvm/prebuilt/linux-x86_64/bin"
test -x "$ndk/${clang}21-clang"

upstream=https://github.com/media-kit/libmpv-android-audio-build
git clone --depth 1 --branch v1.1.8 "$upstream.git" "$out/upstream"
test "$(git -C "$out/upstream" rev-parse HEAD)" = 87744be8b337c50ed54961249b7a97c5e8cc37c9
recipe="$out/upstream/buildscripts"
mkdir -p "$recipe/sdk"
ln -s "$sdk" "$recipe/sdk/android-sdk-linux"
(
  cd "$recipe"
  bash include/download-deps.sh
  bash patch.sh
)

RUSTFLAGS='-C panic=abort' cargo rustc --locked --release --lib --crate-type staticlib \
  --target "$target" --manifest-path "$here/../bloomee_dsp/Cargo.toml" --target-dir "$out/rust"
python3 "$here/inject_legacy_filter.py" waf "$recipe/deps/mpv" \
  "$out/rust/$target/release/libbloomee_dsp.a"
(cd "$recipe" && bash build.sh --arch "$arch")
library="$recipe/prefix/$abi/lib/libmpv.so"
"$ndk/llvm-strip" --strip-all "$library"
"$ndk/llvm-readelf" -d "$library" | grep -F 'Library soname: [libmpv.so]'
python3 "$here/verify_runtime.py" library "$library"

jar="default-$abi.jar"
curl -fsSL --retry 3 -o "$out/$jar" "$upstream/releases/download/v1.1.8/$jar"
# The stock archive is used for its helper JNI libraries, not its libmpv.
printf '%s  %s\n' "$md5" "$out/$jar" | md5sum -c
mkdir -p "$out/runtime"
python3 "$here/verify_runtime.py" replace-jar "$out/$jar" "$library" "$abi" "$out/runtime/$jar"
