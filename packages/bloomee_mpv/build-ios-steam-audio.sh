#!/usr/bin/env bash
set -euo pipefail

sdk=$(cd -- "${1:?Usage: build-ios-steam-audio.sh STEAM_SDK BUILD_DIRECTORY OUTPUT_ARCHIVE}" && pwd)
mkdir -p -- "${2:?Missing build directory}"
out=$(cd -- "$2" && pwd)
output=${3:?Missing output archive}
vendor="$sdk/lib/ios/libphonon.a"
xcrun --sdk iphoneos lipo -verify_arch arm64 "$vendor"

# The device SDK archive references, but does not contain, these dependencies.
# Use the same revisions as Valve's v4.8.1 core/build/dependencies.json.
fetch_source() {
  local repo=$1 revision=$2 digest=$3 package="$out/${1##*/}.tar.gz"
  if [[ ! -f "$package" ]]; then
    curl --fail --location --retry 3 --output "$package.download" \
      "https://codeload.github.com/$repo/tar.gz/$revision" || return 1
    mv -- "$package.download" "$package" || return 1
  fi
  printf '%s  %s\n' "$digest" "$package" | shasum -a 256 --check >&2 || return 1
  tar -xzf "$package" -C "$out" || return 1
  printf '%s\n' "$out/${repo##*/}-$revision"
}

pffft=$(fetch_source marton78/pffft e0bf595c98ded55cc457a371c1b29c8cab552628 \
  d80286fbbe128fcad14140d7c77e27d063c2388a898c130f7c2d63c25b55cdcd)
mysofa=$(fetch_source hoene/libmysofa dd315a8ec1fee7193d40e4a59b12c5590a4a918c \
  39362f7caa3e2e3cf89d24d1c1396eff1b4edc01223e6e967f2232db8fb38fa6)
sysroot=$(xcrun --sdk iphoneos --show-sdk-path)
common=(
  -G Ninja -DCMAKE_SYSTEM_NAME=iOS "-DCMAKE_OSX_SYSROOT=$sysroot"
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5
  -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_POSITION_INDEPENDENT_CODE=ON
)
cmake -S "$pffft" -B "$out/pffft-build" "${common[@]}" \
  -DPFFFT_USE_TYPE_DOUBLE=OFF -DPFFFT_USE_FFTPACK=OFF -DPFFFT_USE_BENCH_GREEN=OFF \
  -DPFFFT_USE_BENCH_KISS=OFF -DPFFFT_USE_BENCH_POCKET=OFF
cmake --build "$out/pffft-build" --target PFFFT
cmake -S "$mysofa" -B "$out/mysofa-build" "${common[@]}" \
  -DBUILD_TESTS=OFF -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON \
  -DCMAKE_C_FLAGS=-fPIC "-DZLIB_INCLUDE_DIR=$sysroot/usr/include" \
  "-DZLIB_LIBRARY=$sysroot/usr/lib/libz.tbd"
cmake --build "$out/mysofa-build" --target mysofa-static
xcrun --sdk iphoneos libtool -static -o "$output" "$vendor" \
  "$out/pffft-build/libpffft.a" "$out/mysofa-build/src/libmysofa.a"

# Exercise the final linkage on the device SDK before building all of mpv.
xcrun --sdk iphoneos clang -isysroot "$sysroot" -arch arm64 -miphoneos-version-min=11.0 \
  -dynamiclib -I "$sdk/include" -o "$out/SteamAudioLinkCheck.dylib" \
  -x c - -x none "$output" -lc++ -lz <<'C'
#include "phonon.h"

IPLerror bloomee_hrtf_link_check(IPLContext context, IPLAudioSettings *audio,
                                IPLHRTFSettings *settings, IPLHRTF *hrtf) {
    return iplHRTFCreate(context, audio, settings, hrtf);
}

IPLAudioEffectState bloomee_binaural_link_check(IPLBinauralEffect effect,
                                               IPLBinauralEffectParams *params,
                                               IPLAudioBuffer *in, IPLAudioBuffer *out) {
    return iplBinauralEffectApply(effect, params, in, out);
}

IPLAudioEffectState bloomee_motion_link_check(IPLAmbisonicsBinauralEffect effect,
                                             IPLAmbisonicsBinauralEffectParams *params,
                                             IPLAudioBuffer *in, IPLAudioBuffer *out) {
    return iplAmbisonicsBinauralEffectApply(effect, params, in, out);
}
C
