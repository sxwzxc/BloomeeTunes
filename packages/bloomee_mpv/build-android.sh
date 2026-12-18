#!/usr/bin/env bash
set -euo pipefail

here=$(cd -- "$(dirname -- "$0")" && pwd)
mkdir -p -- "${1:?Usage: build-android.sh BUILD_DIRECTORY ABI}"
out=$(cd -- "$1" && pwd)
abi=${2:?Missing ABI}
case "$abi" in
  arm64-v8a) arch=arm64; target=aarch64-linux-android; clang="$target"; hash=0481a64b5e246774da22573d7a4e67f9fb3d89a68630864d8819d3ff3a08bb09 ;;
  armeabi-v7a) arch=armv7l; target=armv7-linux-androideabi; clang=armv7a-linux-androideabi; hash=1bba852f5b7f0098c54ab8c3a945866d2b730b9e146b472a6ffaa80fc0dceae9 ;;
  x86_64) arch=x86_64; target=x86_64-linux-android; clang="$target"; hash=ddffa0465e2dbb42d52937dae08516dbe07c534d489e9ea995f36a02d31a7106 ;;
  *) echo "Unsupported APK ABI: $abi" >&2; exit 2 ;;
esac
sdk=${ANDROID_HOME:?Set ANDROID_HOME}
ndk="$sdk/ndk/27.1.12297006/toolchains/llvm/prebuilt/linux-x86_64/bin"
test -x "$ndk/${clang}21-clang"

steam_args=()
verify_args=()
jar_args=()
if [[ -n ${BLOOMEE_STEAM_AUDIO_SDK_DIR:-} ]]; then
  steam_sdk=$(cd -- "$BLOOMEE_STEAM_AUDIO_SDK_DIR" && pwd)
  case "$abi" in
    arm64-v8a) steam_arch=android-armv8 ;;
    armeabi-v7a) steam_arch=android-armv7 ;;
    x86_64) steam_arch=android-x64 ;;
  esac
  vendor="$steam_sdk/lib/$steam_arch/libphonon.so"
  "$ndk/llvm-readelf" -d "$vendor" | grep -F 'Library soname: [libphonon.so]'
  mkdir -p "$out/steam-audio"
  phonon="$out/steam-audio/libphonon.so"
  "$ndk/llvm-strip" --strip-unneeded -o "$phonon" "$vendor"
  steam_args=(--steam-include "$steam_sdk/include" --steam-library "$phonon")
  verify_args=(--require-steam-audio)
  jar_args=(--steam-library "$phonon")
fi

upstream=https://github.com/media-kit/libmpv-android-audio-build
git clone --depth 1 --branch v1.1.8 "$upstream.git" "$out/upstream"
test "$(git -C "$out/upstream" rev-parse HEAD)" = 87744be8b337c50ed54961249b7a97c5e8cc37c9
recipe="$out/upstream/buildscripts"
# The upstream allowlist lacks the input gain filter used before EQ and DSP.
ffmpeg_recipe="$recipe/scripts/ffmpeg.sh"
sed -i 's/--enable-filter=equalizer /--enable-filter=equalizer,volume /' "$ffmpeg_recipe"
test "$(grep -Fc -- '--enable-filter=equalizer,volume ' "$ffmpeg_recipe")" = 1
mkdir -p "$recipe/sdk"
ln -s "$sdk" "$recipe/sdk/android-sdk-linux"
(
  cd "$recipe"
  bash include/download-deps.sh
  for patch in "$recipe"/patches/{ffmpeg,mpv}/*.patch; do
    dependency=$(basename "$(dirname "$patch")")
    git -C "$recipe/deps/$dependency" apply "$patch"
  done
)

cxx="$ndk/${clang}21-clang++"
static_cxx=$("$cxx" -print-file-name=libc++_static.a)
cxx_abi=$("$cxx" -print-file-name=libc++abi.a)
test -f "$static_cxx"
test -f "$cxx_abi"
CC="$ndk/${clang}21-clang" CXX="$cxx" AR="$ndk/llvm-ar" RUSTFLAGS='-C panic=abort' \
  cargo rustc --locked --release --lib --crate-type staticlib \
  --target "$target" --manifest-path "$here/../bloomee_dsp/Cargo.toml" --target-dir "$out/rust"
python3 "$here/inject_legacy_filter.py" waf "$recipe/deps/mpv" \
  "$out/rust/$target/release/libbloomee_dsp.a" --android-cxx "$static_cxx" "$cxx_abi" "${steam_args[@]}"
(cd "$recipe" && bash build.sh --arch "$arch")
library="$recipe/prefix/$abi/lib/libmpv.so"
"$ndk/llvm-strip" --strip-all "$library"
"$ndk/llvm-readelf" -d "$library" | grep -F 'Library soname: [libmpv.so]'
if (( ${#steam_args[@]} )); then
  "$ndk/llvm-readelf" -d "$library" | grep -F 'Shared library: [libphonon.so]'
fi
python3 "$here/verify_runtime.py" library "$library" "${verify_args[@]}"

jar="default-$abi.jar"
curl -fsSL --retry 3 -o "$out/$jar" "$upstream/releases/download/v1.1.8/$jar"
# The stock archive is used for its helper JNI libraries, not its libmpv.
printf '%s  %s\n' "$hash" "$out/$jar" | sha256sum -c
mkdir -p "$out/runtime"
python3 "$here/verify_runtime.py" replace-jar "$out/$jar" "$library" "$abi" \
  "$out/runtime/$jar" "${jar_args[@]}"
