#!/usr/bin/env bash
set -euo pipefail

here=$(cd -- "$(dirname -- "$0")" && pwd)
mkdir -p -- "${1:?Usage: build-apple.sh BUILD_DIRECTORY (ios|macos)}"
out=$(cd -- "$1" && pwd)
platform=${2:?Missing Apple platform}
case "$platform" in
  ios) arches=(arm64); key=ios-arm64 ;;
  macos) arches=(arm64 amd64); key=macos-universal ;;
  *) echo "Unsupported Apple platform: $platform" >&2; exit 2 ;;
esac

git clone --depth 1 --branch v0.6.0 https://github.com/media-kit/libmpv-darwin-build.git "$out/upstream"
recipe="$out/upstream"
test "$(git -C "$recipe" rev-parse HEAD)" = 4286f5557bdccc0747030e3c376ce5cd160a96a0
mkdir -p "$recipe/bloomee/bloomee_mpv" "$recipe/bloomee/bloomee_dsp/include" "$recipe/bloomee/archives"
cp "$here/inject_legacy_filter.py" "$here/af_bloomee_dsp.c" "$here/inject_spectrum.py" \
  "$here/bloomee_spectrum.c" "$here/bloomee_spectrum.h" "$recipe/bloomee/bloomee_mpv/"
cp "$here/../bloomee_dsp/include/bloomee_dsp.h" "$recipe/bloomee/bloomee_dsp/include/"
steam=0
if [[ "$platform" == ios && -n ${BLOOMEE_STEAM_AUDIO_SDK_DIR:-} ]]; then
  steam_sdk=$(cd -- "$BLOOMEE_STEAM_AUDIO_SDK_DIR" && pwd)
  cp "$here/af_bloomee_steam_audio.c" "$recipe/bloomee/bloomee_mpv/"
  mkdir -p "$recipe/bloomee/steam-audio/include"
  cp "$steam_sdk/include/phonon.h" "$steam_sdk/include/phonon_version.h" \
    "$recipe/bloomee/steam-audio/include/"
  bash "$here/build-ios-steam-audio.sh" "$steam_sdk" "$out/steam-audio" \
    "$recipe/bloomee/steam-audio/libphonon.a"
  steam=1
fi
for arch in "${arches[@]}"; do
  case "$platform-$arch" in
    ios-arm64) target=aarch64-apple-ios ;;
    macos-arm64) target=aarch64-apple-darwin ;;
    macos-amd64) target=x86_64-apple-darwin ;;
  esac
  RUSTFLAGS='-C panic=abort' cargo rustc --locked --release --lib --crate-type staticlib \
    --target "$target" --manifest-path "$here/../bloomee_dsp/Cargo.toml" --target-dir "$out/rust"
  cp "$out/rust/$target/release/libbloomee_dsp.a" "$recipe/bloomee/archives/$platform-$arch.a"
done

python3 - "$recipe" "$(command -v python3)" "$(command -v cmake)" "$platform" "$steam" <<'PY'
import re
import subprocess
import sys
from pathlib import Path
recipe, interpreter, cmake, platform, steam = Path(sys.argv[1]), *sys.argv[2:]
build = recipe / 'scripts/mpv/build.sh'
text = build.read_text()
anchor = 'DISABLE_ALL_OPTIONS=('  # after both upstream source patches
assert text.count(anchor) == 1
command = (f'"{interpreter}" "${{PROJECT_DIR}}/bloomee/bloomee_mpv/inject_legacy_filter.py" '
           'meson "${SRC_DIR}" "${PROJECT_DIR}/bloomee/archives/${OS}-${ARCH}.a"')
if platform == 'ios':
    command += ' --shared-ios-audio-session'
if steam == '1':
    command += (' --steam-include "${PROJECT_DIR}/bloomee/steam-audio/include"'
                ' --steam-library "${PROJECT_DIR}/bloomee/steam-audio/libphonon.a"')
build.write_text(text.replace(anchor, command + '\n\n' + anchor))

ffmpeg = recipe / 'scripts/ffmpeg/meson.build'
text = ffmpeg.read_text(encoding='utf-8')
anchor = "    '--enable-filter=equalizer',\n"
assert text.count(anchor) == 2
text = text.replace(anchor, anchor + "    '--enable-filter=volume',\n")
if platform == 'ios':
    # The SDK can add Swift overlays even when FFmpeg binds no symbols from them.
    anchor = "c_link_args = get_option('c_link_args')\n"
    assert text.count(anchor) == 1
    linker_args = "c_link_args += ['-Wl,-dead_strip_dylibs']\n"
    text = text.replace(anchor, anchor + linker_args)
ffmpeg.write_text(text, encoding='utf-8')

if platform == 'ios':
    # Upstream's unanchored version rewrite treats the 509 in libmbedx509.5
    # as a version component. Preserve it and shorten only the dylib suffix.
    dylibs = recipe / 'scripts/libs-arch/build.sh'
    text = dylibs.read_text(encoding='utf-8')
    start = '# libfoo.100.99.88.dylib -> libfoo.100.dylib\n'
    stop = '# rename libmpv file'
    assert text.count(start) == text.count(stop) == 1
    prefix, rest = text.split(start, 1)
    old, suffix = rest.split(stop, 1)
    assert old.startswith('find ${OUTPUT_DIR} ')
    normalize = r'''for dylib in "$OUTPUT_DIR"/*.dylib; do
    [ -f "$dylib" ] && [ ! -L "$dylib" ] || continue
    name=${dylib##*/}
    normalized=$(printf '%s\n' "$name" | sed -E 's/(\.[0-9]+)(\.[0-9]+)+\.dylib$/\1.dylib/')
    [ "$name" = "$normalized" ] || mv -- "$dylib" "$OUTPUT_DIR/$normalized"
done

'''
    dylibs.write_text(prefix + start + normalize + stop + suffix, encoding='utf-8')

    # DEPS is the directory of dylibs being converted to app frameworks.
    # Do not turn an SDK install name into a reference to a nonexistent framework.
    frameworks = recipe / 'scripts/frameworks/ios/build-ios.sh'
    text = frameworks.read_text(encoding='utf-8')
    anchor = '        while read DEP; do\n'
    assert text.count(anchor) == 1
    guard = '            [ -f "${DEPS}/${DEP##*/}" ] || continue\n'
    frameworks.write_text(text.replace(anchor, anchor + guard), encoding='utf-8')

# Meson's CMake importer now emits only versioned dylibs. FFmpeg's configure
# links by -lmbedtls/-lmbedx509/-lmbedcrypto and needs the unversioned aliases.
tls = recipe / 'scripts/mbedtls/build.sh'
text = tls.read_text()
anchor = '## install pkgconfig file'
assert text.count(anchor) == 1
aliases = '''for library in mbedtls mbedx509 mbedcrypto; do
    link="dist/lib/lib${library}.dylib"
    [ ! -e "$link" ] || continue
    set -- dist/lib/lib"${library}".*.dylib
    [ "$#" -eq 1 ] && [ -f "$1" ]
    ln -s "$(basename "$1")" "$link"
done
'''
tls.write_text(text.replace(anchor, aliases + anchor))

make = recipe / 'Makefile'
text = make.read_text()
anchor = 'PATH=${SANDBOX_PATH} \\\n'
assert anchor in text
text = text.replace(anchor, 'PATH="${SANDBOX_PATH}:$$PATH" \\\n'
                    + '\t\tHOME="$$HOME" \\\n'
                    + '\t\tDEVELOPER_DIR="${DEVELOPER_DIR}" \\\n')
make.write_text(text)

# Meson does not search PATH for host binaries in a cross build. Also select
# the actual SDK from DEVELOPER_DIR, not upstream's assumed Xcode.app.
sdk = 'iphoneos' if platform == 'ios' else 'macosx'
sysroot = subprocess.check_output(['xcrun', '--sdk', sdk, '--show-sdk-path'], text=True).strip()
for cross in (recipe / 'cross-files').glob(f'{platform}-*.ini'):
    text = cross.read_text()
    assert text.count('[binaries]\n') == 1
    text = text.replace('[binaries]\n', f'[binaries]\ncmake = {cmake!r}\n', 1)
    text = re.sub(r'/Applications/Xcode\.app/[^\']+\.sdk(?=\')', sysroot, text)
    if steam == '1':
        # Valve's device archive was built for iOS 11, not the recipe's iOS 9.
        text = text.replace('-miphoneos-version-min=9.0', '-miphoneos-version-min=11.0')
    cross.write_text(text)
PY

# Upstream's pkg-config 0.29.2 includes a GLib that fails to compile on
# Xcode 27. Keep its expected tool path but use the runner's pkgconf binary.
case "$(uname -m)" in
  arm64) host=arm64 ;;
  x86_64) host=amd64 ;;
  *) exit 2 ;;
esac
pkgconfig="build/intermediate/pkg-config_macos-$host"
mkdir -p "$recipe/$pkgconfig/bin"
ln -s "$(command -v pkgconf)" "$recipe/$pkgconfig/bin/pkg-config"
ln -s pkg-config "$recipe/$pkgconfig/bin/pkgconfig"
(
  cd "$recipe"
  make build/intermediate/links
  if ! make -j2 -o "$pkgconfig" "build/intermediate/frameworks_${key}-audio-default"; then
    find build/tmp -path '*ffmpeg*/ffbuild/config.log' -type f -exec tail -n 75 '{}' \;
    exit 1
  fi
)
shopt -s nullglob
frameworks=("$recipe/build/intermediate/frameworks_${key}-audio-default"/*.framework)
(( ${#frameworks[@]} ))
mkdir -p "$out/runtime"
for framework in "${frameworks[@]}"; do
  name=$(basename "$framework" .framework)
  xcodebuild -create-xcframework -framework "$framework" -output "$out/runtime/$name.xcframework"
done
if [[ "$platform" == ios ]]; then
  verify_args=(ios-runtime "$out/runtime")
  if (( steam )); then verify_args+=(--require-steam-audio); fi
  python3 "$here/verify_runtime.py" "${verify_args[@]}"
else
  mpv=("$out/runtime/Mpv.xcframework"/*/Mpv.framework/Mpv)
  (( ${#mpv[@]} == 1 ))
  python3 "$here/verify_runtime.py" library "${mpv[0]}"
fi
