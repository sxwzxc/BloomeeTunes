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
cp "$here/inject_legacy_filter.py" "$here/af_bloomee_dsp.c" "$recipe/bloomee/bloomee_mpv/"
cp "$here/../bloomee_dsp/include/bloomee_dsp.h" "$recipe/bloomee/bloomee_dsp/include/"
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

python3 - "$recipe" "$(command -v python3)" <<'PY'
import sys
from pathlib import Path
recipe, interpreter = Path(sys.argv[1]), sys.argv[2]
build = recipe / 'scripts/mpv/build.sh'
text = build.read_text()
anchor = 'DISABLE_ALL_OPTIONS=('  # after both upstream source patches
assert text.count(anchor) == 1
command = (f'"{interpreter}" "${{PROJECT_DIR}}/bloomee/bloomee_mpv/inject_legacy_filter.py" '
           'meson "${SRC_DIR}" "${PROJECT_DIR}/bloomee/archives/${OS}-${ARCH}.a"')
build.write_text(text.replace(anchor, command + '\n\n' + anchor))
make = recipe / 'Makefile'
text = make.read_text()
anchor = 'PATH=${SANDBOX_PATH} \\\n'
assert anchor in text
text = text.replace(anchor, anchor + '\t\tDEVELOPER_DIR="${DEVELOPER_DIR}" \\\n')
make.write_text(text)
PY

# Use macOS 10.15+ for both frameworks. The deployment floor already follows
# the Runner target; mpv output remains AudioUnit/CoreAudio, not system DSP.
(cd "$recipe" && make -j2 "build/intermediate/frameworks_${key}-audio-default")
shopt -s nullglob
frameworks=("$recipe/build/intermediate/frameworks_${key}-audio-default"/*.framework)
(( ${#frameworks[@]} ))
mkdir -p "$out/runtime"
for framework in "${frameworks[@]}"; do
  name=$(basename "$framework" .framework)
  xcodebuild -create-xcframework -framework "$framework" -output "$out/runtime/$name.xcframework"
done
mpv=("$out/runtime/Mpv.xcframework"/*/Mpv.framework/Mpv)
(( ${#mpv[@]} == 1 ))
python3 "$here/verify_runtime.py" library "${mpv[0]}"
